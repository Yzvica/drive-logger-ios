import AVFoundation
import Compression
import CoreLocation
import Foundation

/// 記録中、車窓から見える山・名所を「右前方 2時の方向に 常念岳、25キロ先」のように声と画面で知らせる。
/// - スポットは OpenStreetMap(Overpass API)から、標高は国土地理院の標高タイル(dem_png)から取り、端末に保管する。
///   一度取った場所は通信なしで使える(取るのはネットにつながっているときだけ)
/// - 計算は ScenicCore(15秒ごと、止まっている間はしない)
/// - 見えたものは走行フォルダの scenic.jsonl に残す(あとで地図・動画の説明文に使う)
/// 状態の読み書きはメインスレッドで行う
final class ScenicGuide: ObservableObject {
    static let shared = ScenicGuide()

    struct Item: Identifiable, Equatable {
        var id: String
        var title: String
        var side: String
        var clock: Int
        var window: String
        var distance: String
        var kind: String
    }

    /// 今見えているもの(点数の高い順に4つまで)
    @Published private(set) var items: [Item] = []
    @Published private(set) var active = false
    /// データを取っている・取れないときの一言
    @Published private(set) var status: String?

    private var mode = "car"
    private var folder: URL?
    private var timer: Timer?
    private var last: CLLocation?
    private var prev: CLLocation?
    private var busy = false
    private var announcer = ScenicCore.Announcer()
    private var generation = 0
    private let work = DispatchQueue(label: "scenic", qos: .utility)
    private let store = ScenicStore()

    private init() {}

    func start(folder: URL, mode: TravelMode) {
        stop()
        guard AppSettings.shared.scenicGuide, mode != .plane else { return }
        generation += 1
        self.folder = folder
        self.mode = mode.rawValue
        announcer = ScenicCore.Announcer()
        active = true
        status = nil
        let t = Timer(timeInterval: 15, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        generation += 1
        active = false
        items = []
        status = nil
        last = nil
        prev = nil
        latest = nil
        busy = false
        folder = nil
    }

    /// 精度の良い位置が来るたびに呼ぶ(メインスレッド)
    func note(_ loc: CLLocation) {
        guard active else { return }
        // 向きを位置の動きからも出せるよう、100m ごとの目印を2つ覚えておく(prev → last)
        if let l = last {
            if loc.distance(from: l) > 100 { prev = l; last = loc }
        } else { last = loc }
        latest = loc
    }

    private var latest: CLLocation?

    private func tick() {
        guard active, !busy, let loc = latest, Date().timeIntervalSince(loc.timestamp) < 30 else { return }
        // 止まっている(時速5km 未満)と向きが分からないので、動いているときだけ
        // 遅いと向きがぶれるので、時速15km 以上のときだけ。向きは 100m ごとの目印の動きから(なければ GPS の course)
        let heading: Double?
        if loc.speed >= 0 && loc.speed < 4 { heading = nil }
        else if let p = prev, loc.distance(from: p) > 80 {
            heading = ScenicCore.bearing(p.coordinate.latitude, p.coordinate.longitude, loc.coordinate.latitude, loc.coordinate.longitude)
        } else if loc.course >= 0 { heading = loc.course }
        else { heading = nil }
        busy = true
        let gen = generation
        let mode = self.mode
        let lat = loc.coordinate.latitude, lon = loc.coordinate.longitude
        let buildings = AppSettings.shared.scenicBuildings
        let store = self.store
        work.async {
            // 周りのデータがそろっていなければ取りに行く(取り終えるまでは、あるぶんで計算する)
            let note = store.prepare(lat: lat, lon: lon, buildings: buildings)
            var hits: [ScenicCore.Hit] = []
            let dark = ScenicCore.sunAltitude(t: loc.timestamp.timeIntervalSince1970, lat: lat, lon: lon) < ScenicCore.daylightSunAlt
            if let h = heading, !dark {
                let spots = store.spots(near: lat, lon: lon, buildings: buildings)
                hits = ScenicCore.visibleSpots(store.sample, spots: spots, lat: lat, lon: lon, heading: h, mode: mode)
            }
            DispatchQueue.main.async {
                self.apply(hits: hits, note: dark ? "暗いので案内を休んでいます(日の出のころから再開)" : note,
                           moving: heading != nil && !dark, at: loc, generation: gen)
                if dark { self.items = [] }
            }
        }
    }

    private func apply(hits: [ScenicCore.Hit], note: String?, moving: Bool, at loc: CLLocation, generation gen: Int) {
        guard gen == generation else { return }
        busy = false
        status = note
        guard moving else { return }
        items = hits.prefix(4).map {
            Item(id: $0.spot.id, title: ScenicCore.title($0.spot), side: $0.dir.side, clock: $0.dir.clock,
                 window: $0.dir.window, distance: ScenicCore.distanceText($0.d).replacingOccurrences(of: "キロ", with: "km")
                    .replacingOccurrences(of: "メートル", with: "m"), kind: $0.spot.kind)
        }
        let say = announcer.update(t: loc.timestamp.timeIntervalSince1970, hits: hits)
        if AppSettings.shared.scenicVoice, !AppSettings.shared.soundOff, mayTalkAloud {
            for h in say { Navigator.shared.sayScenic(ScenicCore.speech(h)) }
        }
        record(hits: hits, said: Set(say.map { $0.spot.id }), at: loc)
    }

    /// 車と同乗はそのまま話す。電車・その他は、イヤホン・Bluetooth・車につないでいるときだけ(車内でスピーカーから声が出ないように)
    private var mayTalkAloud: Bool {
        if mode == "car" || mode == "ride" { return true }
        let private_: Set<AVAudioSession.Port> = [.headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .carAudio, .airPlay]
        return AVAudioSession.sharedInstance().currentRoute.outputs.contains { private_.contains($0.portType) }
    }

    /// 見えたものを走行フォルダの scenic.jsonl に1行ずつ残す(見えている間は15秒ごと)
    private func record(hits: [ScenicCore.Hit], said: Set<String>, at loc: CLLocation) {
        guard let folder, !hits.isEmpty else { return }
        let t = loc.timestamp.timeIntervalSince1970
        var lines = ""
        for h in hits.prefix(8) {
            var o: [String: Any] = [
                "t": (t * 10).rounded() / 10, "lat": loc.coordinate.latitude, "lon": loc.coordinate.longitude,
                "id": h.spot.id, "name": h.spot.name, "kind": h.spot.kind, "side": h.dir.side, "clock": h.dir.clock,
                "window": h.dir.window, "km": (h.d / 100).rounded() / 10, "visible_m": Int(h.visibleM.rounded()),
                // スポットの位置(動画のスキンが、今の位置と向きから方向・距離を毎フレーム計算し直すため)
                "slat": (h.spot.lat * 1e6).rounded() / 1e6, "slon": (h.spot.lon * 1e6).rounded() / 1e6,
            ]
            if let e = h.spot.ele { o["ele"] = e }
            if let w = h.spot.wiki { o["wiki"] = w }
            if said.contains(h.spot.id) { o["said"] = true }
            if let d = try? JSONSerialization.data(withJSONObject: o), let s = String(data: d, encoding: .utf8) { lines += s + "\n" }
        }
        let file = folder.appendingPathComponent("scenic.jsonl")
        work.async {
            if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil) }
            guard let h = try? FileHandle(forWritingTo: file) else { return }
            h.seekToEndOfFile()
            h.write(Data(lines.utf8))
            try? h.close()
        }
    }
}

/// スポットと標高タイルの保管(端末の Caches/scenic)。scenic キューと計算スレッドから使うので鍵をかける
final class ScenicStore {
    private let lock = NSLock()
    /// 標高タイル(m を Int16 で。-32768 = 不明)。nil は海・データなし
    private var tiles: [String: [Int16]?] = [:]
    private var spotCells: [String: [ScenicCore.Spot]] = [:]
    private var failed: [String: Date] = [:]
    private let dir: URL
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 30
        c.timeoutIntervalForResource = 120
        c.waitsForConnectivity = false
        c.httpAdditionalHeaders = ["User-Agent": "DriveLogger-scenic/1.0"]
        return URLSession(configuration: c)
    }()

    /// 遠く(〜150km)は z10(約120m)、近く(8km 以内)は z12(約30m)
    static let farZ = 10, nearZ = 12
    static let farKm = 150.0, nearKm = 8.0

    init() {
        dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("scenic", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir.appendingPathComponent("dem"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: dir.appendingPathComponent("spots"), withIntermediateDirectories: true)
    }

    // MARK: - 標高

    static func tileXY(_ lat: Double, _ lon: Double, _ z: Int) -> (Double, Double) {
        let n = pow(2.0, Double(z))
        let x = (lon + 180) / 360 * n
        let r = lat * .pi / 180
        let y = (1 - log(tan(r) + 1 / cos(r)) / .pi) / 2 * n
        return (x, y)
    }

    private func value(_ z: Int, _ lat: Double, _ lon: Double) -> Double?? {
        let (fx, fy) = Self.tileXY(lat, lon, z)
        let tx = Int(fx), ty = Int(fy)
        guard let entry = tiles["\(z)/\(tx)/\(ty)"] else { return .none }
        guard let t = entry else { return .some(0) }
        let px = min(255, Int((fx - Double(tx)) * 256)), py = min(255, Int((fy - Double(ty)) * 256))
        let v = t[py * 256 + px]
        return .some(v == Int16.min ? 0 : Double(v))
    }

    /// 標高(m)。読んでいなければ nil
    func sample(_ lat: Double, _ lon: Double) -> Double? {
        lock.lock(); defer { lock.unlock() }
        if case .some(let v) = value(Self.nearZ, lat, lon) { return v }
        if case .some(let v) = value(Self.farZ, lat, lon) { return v }
        return nil
    }

    /// 足りないタイルとスポットを取る(scenic キューで。1回に取る量は控えめにして、15秒ごとに続ける)。
    /// 戻り値は画面に出す一言(そろっていれば nil)
    func prepare(lat: Double, lon: Double, buildings: Bool) -> String? {
        var missing: [(Int, Int, Int)] = []
        func want(_ z: Int, km: Double) {
            let dLat = km / 111, dLon = km / (111 * cos(lat * .pi / 180))
            let (x0, y0) = Self.tileXY(lat + dLat, lon - dLon, z)
            let (x1, y1) = Self.tileXY(lat - dLat, lon + dLon, z)
            for x in Int(x0)...Int(x1) { for y in Int(y0)...Int(y1) { missing.append((z, x, y)) } }
        }
        want(Self.nearZ, km: Self.nearKm)
        want(Self.farZ, km: Self.farKm)
        lock.lock()
        missing = missing.filter { tiles["\($0.0)/\($0.1)/\($0.2)"] == nil }
        // 遠くなったタイルは手放す(メモリを食うので)
        let (cx, cy) = Self.tileXY(lat, lon, Self.farZ)
        tiles = tiles.filter { key, _ in
            let p = key.split(separator: "/").compactMap { Int($0) }
            guard p.count == 3 else { return false }
            let s = pow(2.0, Double(p[0] - Self.farZ))
            return abs(Double(p[1]) / s - cx) < 8 && abs(Double(p[2]) / s - cy) < 8
        }
        lock.unlock()
        // 近い順に。1回に 40 枚まで(保管してあるものは数に入れない)
        missing.sort { a, b in
            func dd(_ t: (Int, Int, Int)) -> Double {
                let (x, y) = Self.tileXY(lat, lon, t.0)
                return hypot(Double(t.1) + 0.5 - x, Double(t.2) + 0.5 - y) / pow(2.0, Double(t.0))
            }
            return dd(a) < dd(b)
        }
        var fetched = 0, offline = false
        for (z, x, y) in missing {
            let key = "\(z)/\(x)/\(y)"
            let file = dir.appendingPathComponent("dem/\(z)-\(x)-\(y).bin")
            if let d = try? Data(contentsOf: file) {
                store(key, d.isEmpty ? nil : d.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) })
                continue
            }
            if offline || fetched >= 40 { continue }
            if let f = failed[key], Date().timeIntervalSince(f) < 300 { continue }
            fetched += 1
            switch Self.fetch(URL(string: "https://cyberjapandata.gsi.go.jp/xyz/dem_png/\(z)/\(x)/\(y).png")!) {
            case .notFound:
                try? Data().write(to: file)
                store(key, nil)
            case .ok(let png):
                if let v = ScenicPNG.decodeDEM(png) {
                    try? v.withUnsafeBufferPointer { Data(buffer: $0) }.write(to: file)
                    store(key, v)
                } else { failed[key] = Date() }
            case .failed:
                failed[key] = Date()
                offline = true
            }
        }
        let spotNote = prepareSpots(lat: lat, lon: lon, buildings: buildings)
        lock.lock()
        let left = missing.filter { tiles["\($0.0)/\($0.1)/\($0.2)"] == nil }.count
        lock.unlock()
        if offline && left > 0 { return "標高データの一部が未取得(ネットにつながると取ります)" }
        if left > 0 { return "標高データを取得中(残り\(left)枚)" }
        return spotNote
    }

    private func store(_ key: String, _ v: [Int16]?) {
        lock.lock(); tiles[key] = .some(v); lock.unlock()
    }

    // MARK: - スポット

    /// 山は 1度のマス、建物などは 0.2度のマスで取って保管する(90日たったら取り直す)
    private static let peakCell = 1.0, nearCell = 0.2

    private static func cells(lat: Double, lon: Double, km: Double, size: Double) -> [(Int, Int)] {
        let dLat = km / 111, dLon = km / (111 * cos(lat * .pi / 180))
        var out: [(Int, Int)] = []
        for i in Int(floor((lat - dLat) / size))...Int(floor((lat + dLat) / size)) {
            for j in Int(floor((lon - dLon) / size))...Int(floor((lon + dLon) / size)) { out.append((i, j)) }
        }
        return out
    }

    func spots(near lat: Double, lon: Double, buildings: Bool) -> [ScenicCore.Spot] {
        var keys = Self.cells(lat: lat, lon: lon, km: Self.farKm, size: Self.peakCell).map { "p_\($0.0)_\($0.1)" }
        if buildings { keys += Self.cells(lat: lat, lon: lon, km: 16, size: Self.nearCell).map { "b_\($0.0)_\($0.1)" } }
        lock.lock()
        let all = keys.flatMap { spotCells[$0] ?? [] }
        lock.unlock()
        // マスの境目で同じものが二重に入らないよう id でまとめ、同じ山の峰を1つにする
        var seen = Set<String>()
        return ScenicCore.mergePeaks(all.filter { seen.insert($0.id).inserted })
    }

    private func prepareSpots(lat: Double, lon: Double, buildings: Bool) -> String? {
        var jobs = Self.cells(lat: lat, lon: lon, km: Self.farKm, size: Self.peakCell).map { ("p", $0.0, $0.1, Self.peakCell) }
        if buildings { jobs += Self.cells(lat: lat, lon: lon, km: 16, size: Self.nearCell).map { ("b", $0.0, $0.1, Self.nearCell) } }
        var asked = 0, left = 0
        for (k, i, j, size) in jobs {
            let key = "\(k)_\(i)_\(j)"
            lock.lock(); let have = spotCells[key] != nil; lock.unlock()
            if have { continue }
            let file = dir.appendingPathComponent("spots/\(key).json")
            if let attr = try? FileManager.default.attributesOfItem(atPath: file.path),
               let m = attr[.modificationDate] as? Date, Date().timeIntervalSince(m) < 90 * 86400,
               let d = try? Data(contentsOf: file), let v = try? JSONDecoder().decode([ScenicCore.Spot].self, from: d) {
                lock.lock(); spotCells[key] = v; lock.unlock()
                continue
            }
            // Overpass には続けて聞きすぎない(1回に2マスまで)
            if asked >= 2 { left += 1; continue }
            if let f = failed[key], Date().timeIntervalSince(f) < 300 { left += 1; continue }
            asked += 1
            let bbox = "\(Double(i) * size),\(Double(j) * size),\(Double(i + 1) * size),\(Double(j + 1) * size)"
            let q = k == "p" ? ScenicOverpass.peakQuery(bbox) : ScenicOverpass.nearQuery(bbox)
            var req = URLRequest(url: URL(string: "https://overpass-api.de/api/interpreter")!)
            req.httpMethod = "POST"
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            req.httpBody = ("data=" + (q.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")).data(using: .utf8)
            if case .ok(let d) = Self.fetch(req), let v = ScenicOverpass.parse(d) {
                try? JSONEncoder().encode(v).write(to: file)
                lock.lock(); spotCells[key] = v; lock.unlock()
            } else {
                failed[key] = Date()
                left += 1
            }
        }
        return left > 0 ? "スポットを取得中" : nil
    }

    // MARK: - 通信(scenic キューで待つ)

    enum Fetched { case ok(Data), notFound, failed }

    static func fetch(_ url: URL) -> Fetched { fetch(URLRequest(url: url)) }

    static func fetch(_ req: URLRequest) -> Fetched {
        let sem = DispatchSemaphore(value: 0)
        var out = Fetched.failed
        session.dataTask(with: req) { data, resp, _ in
            if let http = resp as? HTTPURLResponse {
                if http.statusCode == 404 { out = .notFound }
                else if http.statusCode == 200, let data { out = .ok(data) }
            }
            sem.signal()
        }.resume()
        sem.wait()
        return out
    }
}

/// Overpass の問い合わせと結果の読み取り(地図リポジトリの scripts/scenic_check.mjs と同じ絞り込み)
enum ScenicOverpass {
    static func peakQuery(_ b: String) -> String {
        """
        [out:json][timeout:60];
        (node["natural"~"^(peak|volcano)$"]["name"]["ele"](\(b));
         nwr["man_made"="tower"]["name"]["height"](\(b)););
        out center tags;
        """
    }

    static func nearQuery(_ b: String) -> String {
        """
        [out:json][timeout:60];
        (nwr["historic"="castle"]["name"](\(b));
         nwr["amenity"="place_of_worship"]["name"]["wikipedia"](\(b));
         nwr["building"="pagoda"](\(b));
         nwr["tower:type"="pagoda"](\(b));
         nwr["waterway"="dam"]["name"]["wikipedia"](\(b));
         nwr["waterway"="waterfall"]["name"]["wikipedia"](\(b));
         nwr["natural"="water"]["name"]["wikipedia"](\(b));
         nwr["tourism"="viewpoint"]["name"]["wikipedia"](\(b)););
        out center tags;
        """
    }

    static func kind(_ t: [String: String]) -> String? {
        if t["natural"] == "volcano" { return "volcano" }
        if t["natural"] == "peak" { return "peak" }
        if t["historic"] == "castle" { return "castle" }
        if t["building"] == "pagoda" || t["tower:type"] == "pagoda" { return "pagoda" }
        if t["amenity"] == "place_of_worship" { return t["religion"] == "shinto" ? "shrine" : t["religion"] == "buddhist" ? "temple" : nil }
        if t["man_made"] == "tower" { return "tower" }
        if t["waterway"] == "dam" { return "dam" }
        if t["waterway"] == "waterfall" { return "waterfall" }
        if t["natural"] == "water" { return "lake" }
        if t["tourism"] == "viewpoint" { return "viewpoint" }
        return nil
    }

    static func parse(_ data: Data) -> [ScenicCore.Spot]? {
        guard let js = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let els = js["elements"] as? [[String: Any]] else { return nil }
        var out: [ScenicCore.Spot] = []
        for e in els {
            let t = e["tags"] as? [String: String] ?? [:]
            guard let k = kind(t), let name = t["name:ja"] ?? t["name"] else { continue }
            let center = e["center"] as? [String: Any]
            guard let lat = (e["lat"] ?? center?["lat"]) as? Double, let lon = (e["lon"] ?? center?["lon"]) as? Double else { continue }
            let ele = t["ele"].flatMap { Double($0.replacingOccurrences(of: " m", with: "")) }
            let height = t["height"].flatMap { Double($0.replacingOccurrences(of: " m", with: "")) }
            let wiki = t["wikipedia"]
            if ScenicCore.isPeak(k) {
                guard let e = ele else { continue }
                // 有名な山に絞る: Wikipedia があるか、1500m 以上で Wikidata があるか、2500m 以上
                if !(wiki != nil || (e >= 1500 && t["wikidata"] != nil) || e >= 2500) { continue }
            }
            if k == "castle", t["building"] == nil, t["ruins"] == "yes" || t["castle_type"] == "fortress" || name.hasSuffix("跡") { continue }
            if k == "tower", (height ?? 0) < 60 { continue }
            if k == "dam", wiki == nil { continue }
            let type = (e["type"] as? String)?.prefix(1) ?? "x"
            let id = "\(type)\(e["id"] as? Int ?? 0)"
            out.append(ScenicCore.Spot(id: id, name: name, kind: k, lat: lat, lon: lon, ele: ele, height: height, wiki: wiki))
        }
        return out
    }
}

/// 国土地理院の標高タイル(dem_png、RGB 8bit)を読む。値 = (R×65536 + G×256 + B) × 0.01 m、2^23 は不明
enum ScenicPNG {
    static func decodeDEM(_ data: Data) -> [Int16]? {
        let b = [UInt8](data)
        guard b.count > 8 else { return nil }
        var pos = 8, w = 0, h = 0, colorType = 0, depth = 0
        var idat: [UInt8] = []
        while pos + 8 <= b.count {
            let len = Int(b[pos]) << 24 | Int(b[pos + 1]) << 16 | Int(b[pos + 2]) << 8 | Int(b[pos + 3])
            let type = String(bytes: b[(pos + 4)..<(pos + 8)], encoding: .ascii) ?? ""
            let s = pos + 8
            guard s + len <= b.count else { return nil }
            if type == "IHDR" {
                w = Int(b[s]) << 24 | Int(b[s + 1]) << 16 | Int(b[s + 2]) << 8 | Int(b[s + 3])
                h = Int(b[s + 4]) << 24 | Int(b[s + 5]) << 16 | Int(b[s + 6]) << 8 | Int(b[s + 7])
                depth = Int(b[s + 8]); colorType = Int(b[s + 9])
            } else if type == "IDAT" {
                idat.append(contentsOf: b[s..<(s + len)])
            }
            pos = s + len + 4
        }
        guard w == 256, h == 256, depth == 8, colorType == 2 || colorType == 6, idat.count > 2 else { return nil }
        let bpp = colorType == 6 ? 4 : 3
        let stride = w * bpp
        let rawSize = h * (stride + 1)
        // zlib の頭2バイトを除いた deflate を展開する
        var raw = [UInt8](repeating: 0, count: rawSize)
        let n = idat.withUnsafeBufferPointer { src in
            raw.withUnsafeMutableBufferPointer { dst in
                compression_decode_buffer(dst.baseAddress!, rawSize, src.baseAddress! + 2, src.count - 2, nil, COMPRESSION_ZLIB)
            }
        }
        guard n == rawSize else { return nil }
        var px = [UInt8](repeating: 0, count: h * stride)
        for y in 0..<h {
            let f = raw[y * (stride + 1)]
            let src = y * (stride + 1) + 1
            let row = y * stride
            for x in 0..<stride {
                let a = x >= bpp ? Int(px[row + x - bpp]) : 0
                let up = y > 0 ? Int(px[row - stride + x]) : 0
                let c = x >= bpp && y > 0 ? Int(px[row - stride + x - bpp]) : 0
                var v = Int(raw[src + x])
                switch f {
                case 1: v += a
                case 2: v += up
                case 3: v += (a + up) >> 1
                case 4:
                    let p = a + up - c
                    let pa = abs(p - a), pb = abs(p - up), pc = abs(p - c)
                    v += pa <= pb && pa <= pc ? a : pb <= pc ? up : c
                default: break
                }
                px[row + x] = UInt8(truncatingIfNeeded: v)
            }
        }
        var out = [Int16](repeating: Int16.min, count: w * h)
        for i in 0..<(w * h) {
            let v = Int(px[i * bpp]) << 16 | Int(px[i * bpp + 1]) << 8 | Int(px[i * bpp + 2])
            if v == 1 << 23 { continue }
            let m = v < 1 << 23 ? Double(v) * 0.01 : Double(v - (1 << 24)) * 0.01
            out[i] = Int16(max(-32000, min(32000, m.rounded())))
        }
        return out
    }
}
