import Foundation

struct Marker: Codable, Hashable {
    /// "mark"(目印)か "sync"(動画と合わせる合図)
    var kind: String
    var time: Date
    var lat: Double?
    var lon: Double?
}

/// 1回の走行の情報(meta.json)
struct SessionMeta: Codable, Identifiable, Hashable {
    var id: String
    var start: Date
    var end: Date?
    var device: String
    var systemVersion: String
    var appVersion: String
    var motionHz: Int
    /// 端末の起動からの秒(センサーの時刻)と UNIX 時刻の差。センサー時刻 + これ = UNIX 時刻
    var uptimeToUnix: Double
    var points: Int = 0
    var distanceM: Double = 0
    var maxSpeedMS: Double = 0
    var markers: [Marker] = []
    /// 地図サーバーへ GPX を送ったか
    var gpxSent: Bool = false
    /// 送り終えた生データのファイル名
    var rawSent: [String] = []
    /// 記録中にアプリが落ち、次の起動時に閉じた走行なら true
    var recovered: Bool?
    /// 移動手段。無ければ車(移動手段を選べるようになる前の版で記録したもの)
    var mode: TravelMode?
    /// GPS の高度の最高値(m)
    var maxAltitudeM: Double?
    /// 記録したあとに移動手段を直し、地図サーバーにまだ伝えていなければ true(次に送るときに POST /api/rawlog/mode で伝える)
    var modeChangePending: Bool?
    /// 記録を途中で分けたので、地図サーバーにある前の記録を消してから(DELETE /api/rawlog/session)最初から送り直すなら true
    var resetPending: Bool?
    /// 分けてできた記録なら、元の記録の走行ID(後半の記録に付ける)
    var splitFrom: String?
    /// 記録中にアプリが落ちて閉じた走行で、運転評価をまだ付けていなければ true(送る前に付ける)。付けようとしたら false
    var evalPending: Bool?
    /// 落ちて閉じた走行の track.gpx に、書き込めていなかった最後の数分を location.csv から足したか
    var gpxRepaired: Bool?

    var travelMode: TravelMode { mode ?? .car }

    var finished: Bool { end != nil }
    var durationS: Double { (end ?? Date()).timeIntervalSince(start) }
}

/// 端末に保存した走行ログ(Documents/logs/<走行ID>/)の一覧
final class LogStore: ObservableObject {
    static let shared = LogStore()
    static let rawFiles = ["location.csv", "motion.csv", "pressure.csv", "meta.json"]

    @Published private(set) var sessions: [SessionMeta] = []

    let root: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private init() { reload() }

    func dir(_ id: String) -> URL { root.appendingPathComponent(id, isDirectory: true) }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        // 同期の合図を動画と合わせるので、時刻はミリ秒まで残す(.iso8601 だと秒未満が切り捨てられる)
        e.dateEncodingStrategy = .custom { date, enc in
            var c = enc.singleValueContainer()
            try c.encode(Fmt.iso.string(from: date))
        }
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        // 秒未満のあるもの(新しい形)とないもの(前の版で書いたもの)の両方を読む
        let plain = ISO8601DateFormatter()
        d.dateDecodingStrategy = .custom { dec in
            let s = try dec.singleValueContainer().decode(String.self)
            if let t = Fmt.iso.date(from: s) ?? plain.date(from: s) { return t }
            throw DecodingError.dataCorrupted(.init(codingPath: dec.codingPath, debugDescription: "時刻を読めません: \(s)"))
        }
        return d
    }()

    func save(_ meta: SessionMeta) {
        let url = dir(meta.id).appendingPathComponent("meta.json")
        if let data = try? LogStore.encoder.encode(meta) { try? data.write(to: url, options: .atomic) }
        // 一覧は保存した1件だけ差し替える。記録中は30秒ごとに保存するので、そのたびに全部の meta.json を
        // 読み直すと、ログが増えるほどメインスレッドが重くなる
        DispatchQueue.main.async { self.replace(meta.id) }
    }

    /// 一覧の1件をファイルから読み直して差し替える(無ければ足す。別のスレッドの保存と順番が前後しても、ファイルの最新を使う)。
    /// メインスレッドで呼ぶ
    private func replace(_ id: String) {
        guard let meta = load(id) else { return }
        var list = sessions
        if let i = list.firstIndex(where: { $0.id == meta.id }) {
            if list[i] == meta { return }
            list[i] = meta
        } else {
            list.append(meta)
            list.sort { $0.start > $1.start }
        }
        sessions = list
    }

    func load(_ id: String) -> SessionMeta? {
        let url = dir(id).appendingPathComponent("meta.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? LogStore.decoder.decode(SessionMeta.self, from: data)
    }

    func reload() {
        let ids = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        sessions = ids.compactMap { load($0) }.sorted { $0.start > $1.start }
    }

    func delete(_ id: String) {
        evalCache[id] = nil
        try? FileManager.default.removeItem(at: dir(id))
        reload()
    }

    // MARK: - 記録中に落ちた走行の後始末

    /// 記録していないのに end が無い走行(記録中にアプリが落ちたもの)を閉じて、送信の対象にする。
    /// 書きかけの最後の行を切り捨て、各 CSV の最後の時刻を end にし、track.gpx に閉じタグを足す
    func recoverUnfinished(except recordingID: String?) {
        reload()
        for var meta in sessions where meta.end == nil && meta.id != recordingID {
            let folder = dir(meta.id)
            var last = meta.start.timeIntervalSince1970
            for name in ["location.csv", "motion.csv", "pressure.csv"] {
                let url = folder.appendingPathComponent(name)
                LogStore.trimPartialLine(url, keepingThrough: "\n")
                if let t = LogStore.lastUnixTime(url) { last = max(last, t) }
            }
            let gpx = folder.appendingPathComponent("track.gpx")
            if FileManager.default.fileExists(atPath: gpx.path), !LogStore.tail(gpx, bytes: 64).contains("</gpx>") {
                LogStore.trimPartialLine(gpx, keepingThrough: "</trkpt>\n", orHeader: "<trkseg>\n")
                if let h = try? FileHandle(forWritingTo: gpx) {
                    h.seekToEndOfFile()
                    h.write(Data("</trkseg></trk>\n</gpx>\n".utf8))
                    try? h.close()
                }
            }
            // GPX は書き込みをまとめているので、落ちると最後の数分が抜ける。location.csv(30秒ごとに書き出している)から足す
            LogStore.repairGPX(folder: folder)
            meta.gpxRepaired = true
            if let s = try? String(contentsOf: gpx, encoding: .utf8) {
                meta.points = s.components(separatedBy: "<trkpt ").count - 1
            }
            meta.end = Date(timeIntervalSince1970: last)
            meta.recovered = true
            // ふつうに止めたときと同じく、送る前に運転評価を付ける
            if meta.travelMode.hasDriveEval { meta.evalPending = true }
            NSLog("記録中に止まった走行を閉じました: \(meta.id)")
            save(meta)
        }
        // 前の版で閉じた走行は評価を付けずに送っていたので、付け直して評価だけ送り直す。
        // 端末に evaluation.json があっても(ログの詳細を開くと端末だけで計算される)、地図サーバーには届いていないので
        // ファイルの有無では決めない(1件につき1回だけ。付け直したら evalPending が false になる)
        for var meta in sessions where meta.recovered == true && meta.evalPending == nil && meta.finished
            && meta.travelMode.hasDriveEval {
            meta.evalPending = true
            save(meta)
        }
        // 前の版で閉じた走行は GPX の最後の数分が抜けたまま送っていたので、足して地図の記録を送り直す
        // (地図サーバーの前の記録を消してから全部送る。記録を分けたときと同じ流れ)
        reload()
        for var meta in sessions where meta.recovered == true && meta.gpxRepaired == nil && meta.finished {
            let added = LogStore.repairGPX(folder: dir(meta.id))
            meta.gpxRepaired = true
            if added > 0 {
                meta.points += added
                if meta.gpxSent || !meta.rawSent.isEmpty {
                    meta.gpxSent = false
                    meta.rawSent = []
                    meta.resetPending = true
                }
                NSLog("落ちた走行 \(meta.id) の GPX に \(added) 点を足しました")
            }
            save(meta)
        }
        reload()
    }

    /// 閉じた track.gpx の最後の点より後の位置を location.csv から足す(精度 50m 以内の点だけ。記録中と同じ基準)。足した点の数を返す
    @discardableResult
    static func repairGPX(folder: URL) -> Int {
        let gpxURL = folder.appendingPathComponent("track.gpx")
        guard var gpx = try? String(contentsOf: gpxURL, encoding: .utf8),
              let csv = try? String(contentsOf: folder.appendingPathComponent("location.csv"), encoding: .utf8) else { return 0 }
        // GPX の最後の時刻(無ければ全部足す)
        var lastT = -Double.infinity
        if let open = gpx.range(of: "<time>", options: .backwards),
           let close = gpx.range(of: "</time>", range: open.upperBound..<gpx.endIndex),
           let d = Fmt.iso.date(from: String(gpx[open.upperBound..<close.lowerBound])) ?? ISO8601DateFormatter().date(from: String(gpx[open.upperBound..<close.lowerBound])) {
            lastT = d.timeIntervalSince1970
        }
        // unix_s,lat,lon,alt_m,h_acc_m,v_acc_m,speed_ms,...
        var lines = ""
        var added = 0
        for row in csv.split(separator: "\n").dropFirst() {
            let c = row.split(separator: ",", omittingEmptySubsequences: false)
            guard c.count >= 7, let t = Double(c[0]), t > lastT + 0.0005,
                  let lat = Double(c[1]), let lon = Double(c[2]), let acc = Double(c[4]), acc >= 0, acc <= 50 else { continue }
            var s = "<trkpt lat=\"\(Fmt.n(lat, 7))\" lon=\"\(Fmt.n(lon, 7))\">"
            if !c[5].isEmpty, let ele = Double(c[3]) { s += "<ele>\(Fmt.n(ele, 1))</ele>" }
            s += "<time>\(Fmt.iso.string(from: Date(timeIntervalSince1970: t)))</time>"
            if let sp = Double(c[6]), sp >= 0 { s += "<extensions><speed>\(Fmt.n(sp, 2))</speed></extensions>" }
            s += "</trkpt>\n"
            lines += s
            added += 1
        }
        guard added > 0 else { return 0 }
        let closing = "</trkseg></trk>\n</gpx>\n"
        if let r = gpx.range(of: "</trkseg>", options: .backwards) { gpx.removeSubrange(r.lowerBound...) }
        gpx += lines + closing
        guard (try? gpx.write(to: gpxURL, atomically: true, encoding: .utf8)) != nil else { return 0 }
        return added
    }

    /// 落ちて閉じた走行の運転評価を付ける(Uploader が送る前に呼ぶ)。付けられたら evaluation.json と replay.csv を
    /// 送る対象に戻し(まだ無かったので送ったことになっていた)、最後に meta.json も送り直す。書き直した meta を返す
    func evaluatePending(_ id: String) async -> SessionMeta? {
        guard let before = load(id) else { return nil }
        let folder = dir(id)
        let handheld = before.travelMode.allowsHandheldEval
        let e: Evaluation? = await withCheckedContinuation { cont in
            LogStore.reEvalQueue.async { cont.resume(returning: LogStore.writeEvaluation(folder: folder, allowHandheld: handheld)) }
        }
        guard var meta = load(id) else { return nil }
        meta.evalPending = false
        if e != nil {
            let resend = ["evaluation.json", ReplayExport.fileName, "meta.json"]
            meta.rawSent.removeAll { resend.contains($0) }
        }
        save(meta)
        await MainActor.run {
            guard let e else { return }
            self.evalCache[id] = e
            self.evalMissing.remove(id)
            self.objectWillChange.send()
        }
        return meta
    }

    /// ファイルの最後の bytes バイト(文字列として)
    static func tail(_ url: URL, bytes: Int) -> String {
        guard let h = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? h.close() }
        let size = h.seekToEndOfFile()
        h.seek(toFileOffset: size > UInt64(bytes) ? size - UInt64(bytes) : 0)
        return String(decoding: h.readDataToEndOfFile(), as: UTF8.self)
    }

    /// 最後の marker より後ろ(書きかけの行)を切り捨てる。marker が末尾から 1MB 以内に無ければ
    /// orHeader の直後まで戻す(それも無ければ何もしない)
    static func trimPartialLine(_ url: URL, keepingThrough marker: String, orHeader header: String? = nil) {
        guard let h = try? FileHandle(forUpdating: url) else { return }
        defer { try? h.close() }
        let size = h.seekToEndOfFile()
        let window = min(size, 1024 * 1024)
        h.seek(toFileOffset: size - window)
        let data = h.readDataToEndOfFile()
        let m = Data(marker.utf8)
        var keep: UInt64?
        if let r = data.range(of: m, options: .backwards) {
            keep = size - window + UInt64(r.upperBound - data.startIndex)
        } else if let header, let r = data.range(of: Data(header.utf8), options: .backwards) {
            keep = size - window + UInt64(r.upperBound - data.startIndex)
        }
        if let keep, keep < size { h.truncateFile(atOffset: keep) }
    }

    /// CSV の最後の行の先頭の列(unix_s)
    static func lastUnixTime(_ url: URL) -> Double? {
        let lines = tail(url, bytes: 4096).split(separator: "\n")
        for line in lines.reversed() {
            if let t = Double(line.split(separator: ",", maxSplits: 1).first ?? "") { return t }
        }
        return nil
    }

    // MARK: - 運転評価(evaluation.json)

    /// 送る順番。evaluation.json は無ければ飛ばす(前の版の走行や、短すぎて評価できなかった走行)。
    /// unsent の判定には使わない(評価を足す前に送り終えた走行を、もう一度送らないため)
    /// rain_radar.jsonl・amedas.jsonl は記録中に取った雨雲レーダーとアメダス(RainFetcher・AmedasFetcher)。取れなかった走行には無い。
    /// replay.csv は地図の運転リプレイ用(評価と一緒に作る)
    /// scenic.jsonl は車窓スポット案内、navi.jsonl はナビの動きの記録(あとで案内を確かめるため)
    static let uploadFiles = ["location.csv", "motion.csv", "pressure.csv", "evaluation.json", ReplayExport.fileName,
                              RainRadar.fileName, Amedas.fileName, "scenic.jsonl", NaviLog.fileName, "meta.json"]

    private var evalCache: [String: Evaluation] = [:]
    /// evaluation.json が無かった走行(一覧を描くたびにファイルを探さないため)
    private var evalMissing: Set<String> = []
    /// 前の基準の評価を計算し直し始めた走行(失敗しても何度も始めないため)
    private var reEvalStarted: Set<String> = []
    /// 前の基準の評価の計算し直しは1件ずつ(一覧に古い記録が並んでも端末が重くならないように)
    private static let reEvalQueue = DispatchQueue(label: "reEvaluate", qos: .utility)

    /// 保存してある評価。無ければ nil
    func evaluation(_ id: String) -> Evaluation? {
        if let e = evalCache[id] { return e }
        if evalMissing.contains(id) { return nil }
        let url = dir(id).appendingPathComponent("evaluation.json")
        guard let data = try? Data(contentsOf: url),
              let e = try? JSONDecoder().decode(Evaluation.self, from: data) else {
            evalMissing.insert(id)
            return nil
        }
        evalCache[id] = e
        if e.version < Evaluation.currentVersion { reEvaluateOld(id) }
        return e
    }

    /// 前の基準で付けた評価を、端末に残っている生データから今の基準で計算し直す。
    /// 計算し終わるまでは前の点数を出しておき、終わったら差し替える。
    /// 地図サーバーは自分で付け直しているので送り直さない(まだ送っていなければ、いつも通り新しい方が送られる)
    private func reEvaluateOld(_ id: String) {
        guard !reEvalStarted.contains(id) else { return }
        reEvalStarted.insert(id)
        let folder = dir(id)
        let handheld = (sessions.first { $0.id == id } ?? load(id))?.travelMode.allowsHandheldEval ?? false
        LogStore.reEvalQueue.async {
            let e = LogStore.writeEvaluation(folder: folder, allowHandheld: handheld)
            DispatchQueue.main.async {
                guard let e else { return }  // 生データが無いなどで計算できなければ、前の点数のまま
                self.evalCache[id] = e
                self.objectWillChange.send()
            }
        }
    }

    /// 評価を計算して evaluation.json に書く(時間がかかるので、メインスレッドでは呼ばない)。
    /// allowHandheld = true(同乗)なら、固定されていない端末でも手持ちの方法で評価する
    @discardableResult
    static func writeEvaluation(folder: URL, allowHandheld: Bool = false) -> Evaluation? {
        do {
            let e = try DriveEval.evaluate(folder: folder, allowHandheld: allowHandheld)
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try enc.encode(e).write(to: folder.appendingPathComponent("evaluation.json"), options: .atomic)
            // 地図の運転リプレイ用の値も、評価と同じ車の向きで作っておく(作れなくても評価は使う)
            do {
                try ReplayExport.write(folder: folder, handheld: allowHandheld)
            } catch {
                NSLog("リプレイの値を作れませんでした(\(folder.lastPathComponent)): \(error.localizedDescription)")
            }
            return e
        } catch {
            NSLog("運転評価を計算できませんでした(\(folder.lastPathComponent)): \(error.localizedDescription)")
            return nil
        }
    }

    /// 裏で評価を計算し、終わったらメインスレッドで done を呼ぶ
    func evaluate(_ id: String, done: @escaping (Evaluation?) -> Void) {
        let folder = dir(id)
        let handheld = (sessions.first { $0.id == id } ?? load(id))?.travelMode.allowsHandheldEval ?? false
        DispatchQueue.global(qos: .userInitiated).async {
            let e = LogStore.writeEvaluation(folder: folder, allowHandheld: handheld)
            DispatchQueue.main.async {
                if let e {
                    self.evalCache[id] = e
                    self.evalMissing.remove(id)
                    self.objectWillChange.send()
                }
                done(e)
            }
        }
    }

    /// 送るべきもの(GPX と生データ)が残っている走行。車以外は GPX を送らない
    var unsent: [SessionMeta] {
        sessions.filter { $0.finished && !LogStore.allSent($0) }
    }

    static func allSent(_ meta: SessionMeta) -> Bool {
        (meta.gpxSent || !meta.travelMode.isCar) && rawFiles.allSatisfy(meta.rawSent.contains) && meta.modeChangePending != true
            && meta.resetPending != true
            && meta.evalPending != true
    }

    // MARK: - 記録を分ける

    /// 記録を at で2つに分ける(バスで移動したあと歩いた、など)。前半は同じ走行ID のまま modeA に、
    /// 後半は分けた時刻の走行ID(yyyyMMdd-HHmmss)で modeB にする。運転評価は計算し直す。
    /// 地図サーバーに送ってあれば、前の記録を消してから両方を送り直す。終わったらメインスレッドで done(後半の走行ID か エラー)
    func split(_ id: String, at: Date, modeA: TravelMode, modeB: TravelMode, done: @escaping (Result<String, Error>) -> Void) {
        guard var a = load(id), a.finished else { done(.failure(LogSplit.SplitError.tooShort)); return }
        // 後半の走行ID。同じ ID の記録がもうあれば 1秒ずつずらす
        var start = at
        var newID = Fmt.sessionID.string(from: start)
        while FileManager.default.fileExists(atPath: dir(newID).path) {
            start = start.addingTimeInterval(1)
            newID = Fmt.sessionID.string(from: start)
        }
        let from = dir(id), to = dir(newID)
        let t = at.timeIntervalSince1970
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let (sa, sb) = try LogSplit.split(from: from, to: to, at: t, fromName: id, toName: newID)
                var b = a
                b.id = newID
                b.start = at
                b.end = a.end
                b.markers = a.markers.filter { $0.time >= at }
                b.mode = modeB
                b.gpxSent = false
                b.rawSent = []
                b.modeChangePending = nil
                b.resetPending = nil
                b.splitFrom = id
                LogStore.apply(sb, to: &b)

                let sent = a.gpxSent || !a.rawSent.isEmpty
                a.end = at
                a.markers = a.markers.filter { $0.time < at }
                a.mode = modeA
                a.gpxSent = false
                a.rawSent = []
                a.modeChangePending = nil
                if sent { a.resetPending = true }
                LogStore.apply(sa, to: &a)

                // 後半を先に書く(途中で落ちても前半の meta.json が古いままなら、もう一度分け直せる)
                if let data = try? LogStore.encoder.encode(b) { try data.write(to: to.appendingPathComponent("meta.json"), options: .atomic) }
                if let data = try? LogStore.encoder.encode(a) { try data.write(to: from.appendingPathComponent("meta.json"), options: .atomic) }
                if modeA.hasDriveEval { LogStore.writeEvaluation(folder: from, allowHandheld: modeA.allowsHandheldEval) }
                if modeB.hasDriveEval { LogStore.writeEvaluation(folder: to, allowHandheld: modeB.allowsHandheldEval) }
                DispatchQueue.main.async {
                    for x in [id, newID] {
                        self.evalCache[x] = nil
                        self.evalMissing.remove(x)
                    }
                    self.reload()
                    done(.success(newID))
                }
            } catch {
                // 途中まで作った後半のフォルダは消す(前半のファイルは、すべて分け終えるまで置き換えない…ただし CSV を置き換え始めたあとの失敗は残る)
                if (try? FileManager.default.contentsOfDirectory(atPath: to.path))?.contains("meta.json") != true {
                    try? FileManager.default.removeItem(at: to)
                }
                DispatchQueue.main.async { done(.failure(error)) }
            }
        }
    }

    /// 作り直した軌跡のまとめを meta に入れる
    static func apply(_ s: LogSplit.TrackStats, to meta: inout SessionMeta) {
        meta.points = s.points
        meta.distanceM = s.distanceM
        meta.maxSpeedMS = s.maxSpeedMS
        meta.maxAltitudeM = s.maxAltitudeM
    }

    // MARK: - 移動手段を直す

    /// 記録したあとで移動手段を直す(電車を車で記録してしまったときなど)。
    /// 地図サーバーに何か送ってあれば、次に送るときにサーバー側も直す(フォルダの移動・国道の判定への出し入れはサーバーが行う)。
    /// 運転評価のある手段(車・同乗)にしたら評価を計算し直し、送り直す。終わったらメインスレッドで done を呼ぶ
    func changeMode(_ id: String, to mode: TravelMode, done: @escaping () -> Void) {
        guard var meta = load(id), meta.finished, meta.travelMode != mode else { done(); return }
        meta.mode = mode
        if meta.gpxSent || !meta.rawSent.isEmpty { meta.modeChangePending = true }
        // サーバーは手段に合わせて補い直す(車・同乗は道路、電車は線路、ほかは補わない)ので、前に受け取った位置は捨てる
        try? FileManager.default.removeItem(at: dir(id).appendingPathComponent(ReviewLoader.filledFile))
        let reEval = mode.hasDriveEval
        if reEval {
            // 車と同乗で評価の方法(手持ちを許すか)が違うので、前の評価は捨てる
            evalCache[id] = nil
            evalMissing.remove(id)
            try? FileManager.default.removeItem(at: dir(id).appendingPathComponent("evaluation.json"))
        }
        save(meta)
        guard reEval else { done(); return }
        evaluate(id) { _ in
            // 計算し直した評価も地図サーバーに送る
            if var m = self.load(id) {
                m.rawSent.removeAll { $0 == "evaluation.json" || $0 == ReplayExport.fileName }
                self.save(m)
            }
            done()
        }
    }

    /// 地図サーバーで直された移動手段に合わせる(地図のログタブで直したとき)。サーバー側は直し終えているので、送り直さない
    func applyServerMode(_ id: String, mode: TravelMode) {
        guard var meta = load(id), meta.travelMode != mode, meta.modeChangePending != true else { return }
        meta.mode = mode
        // 車にしたときはサーバーが国道の判定に入れている
        if mode.isCar { meta.gpxSent = true }
        try? FileManager.default.removeItem(at: dir(id).appendingPathComponent(ReviewLoader.filledFile))
        evalCache[id] = nil
        evalMissing.remove(id)
        save(meta)
    }
}
