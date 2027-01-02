import AVFoundation
import CoreLocation
import CryptoKit
import MapKit
import UIKit

/// ナビのコース(地図で作って MiniPC に保存した案内のデータ)を受け取って、この iPhone に保存する。
/// 走行中は MiniPC につながらなくても案内できるよう、家の Wi-Fi で受け取っておく
final class NaviStore: ObservableObject {
    static let shared = NaviStore()

    /// MiniPC のコースの一覧(/api/navi/courses)
    struct ServerCourse: Decodable, Identifiable {
        struct GuideMeta: Decodable {
            var length: Double
            var maneuvers: Int
            /// 所要時間(秒。地図で出発日時から見積もったもの)。古いコースには無い
            var total: Double?
        }
        struct Point: Decodable {
            var lon: Double
            var lat: Double
        }
        var name: String
        var mode: String?
        var savedAt: String?
        var guide: GuideMeta?
        /// 地図で置いた点(出発・経由地・到着)
        var points: [Point]?
        var id: String { name }
    }

    /// この iPhone に保存したコース
    @Published private(set) var saved: [NaviGuideData] = []
    @Published private(set) var server: [ServerCourse] = []
    @Published private(set) var loading = false
    @Published var message: String?

    private let dir: URL = {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("navi", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    private init() { loadLocal() }

    private func file(_ name: String) -> URL {
        let h = Insecure.SHA1.hash(data: Data(name.utf8)).map { String(format: "%02x", $0) }.joined()
        return dir.appendingPathComponent("\(h).json")
    }

    func loadLocal() {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        let list = files.filter { $0.pathExtension == "json" }.compactMap { url -> NaviGuideData? in
            guard let d = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(NaviGuideData.self, from: d)
        }
        saved = list.sorted { ($0.savedAt ?? "") > ($1.savedAt ?? "") }
    }

    func isSaved(_ c: ServerCourse) -> Bool {
        saved.contains { $0.name == c.name && $0.savedAt == c.savedAt }
    }

    /// MiniPC のコースの一覧を読む
    func refresh() {
        guard let base = AppSettings.shared.baseURL else {
            message = "設定で送り先(MiniPC)を入れてください"
            return
        }
        loading = true
        message = nil
        var req = URLRequest(url: base.appendingPathComponent("api/navi/courses"))
        req.timeoutInterval = 10
        URLSession.shared.dataTask(with: req) { data, res, err in
            let list = data.flatMap { try? JSONDecoder().decode([ServerCourse].self, from: $0) }
            DispatchQueue.main.async {
                self.loading = false
                if let list {
                    self.server = list
                    if list.isEmpty { self.message = "MiniPC にコースがありません。地図の「ナビ・コース」で保存してください" }
                } else {
                    self.message = "MiniPC につながりません(\(err?.localizedDescription ?? "HTTP \((res as? HTTPURLResponse)?.statusCode ?? 0)"))。家の Wi-Fi で試してください"
                }
            }
        }.resume()
    }

    /// コースの案内のデータを受け取って保存する
    func download(_ c: ServerCourse) {
        guard let base = AppSettings.shared.baseURL,
              var comps = URLComponents(url: base.appendingPathComponent("api/navi/guide"), resolvingAgainstBaseURL: false) else { return }
        comps.queryItems = [URLQueryItem(name: "name", value: c.name)]
        guard let url = comps.url else { return }
        loading = true
        message = nil
        var req = URLRequest(url: url)
        req.timeoutInterval = 30
        URLSession.shared.dataTask(with: req) { data, res, err in
            let code = (res as? HTTPURLResponse)?.statusCode ?? 0
            var guide = code == 200 ? data.flatMap { try? JSONDecoder().decode(NaviGuideData.self, from: $0) } : nil
            // 経由地(出発と到着を除いた点)を足す。画面に次の経由地までの距離を出すため
            if let pts = c.points, pts.count > 2 {
                guide?.via = pts.dropFirst().dropLast().map { [$0.lat, $0.lon] }
            }
            let out = guide.flatMap { try? JSONEncoder().encode($0) }
            DispatchQueue.main.async {
                self.loading = false
                guard let guide, let data = out, NaviLine(guide: guide) != nil else {
                    self.message = code == 404 ? "「\(c.name)」には案内のデータがありません。地図で道筋を出してから保存し直してください" : "受け取れませんでした(\(err?.localizedDescription ?? "HTTP \(code)"))"
                    return
                }
                do {
                    try data.write(to: self.file(guide.name), options: .atomic)
                    self.loadLocal()
                    self.message = "「\(guide.name)」を受け取りました"
                } catch {
                    self.message = "保存できませんでした: \(error.localizedDescription)"
                }
            }
        }.resume()
    }

    func delete(_ g: NaviGuideData) {
        try? FileManager.default.removeItem(at: file(g.name))
        loadLocal()
    }
}

/// 画面の上に出す次の案内
struct NaviBanner: Equatable {
    var icon = "location.north.line"
    var distance = ""
    var text = "現在地を探しています"
    var road = ""
    var remaining = ""
    /// 目的地までの時間と着く時刻(「2時間10分・14:35着」)
    var remainingTime = ""
    var current = ""
    /// 次の経由地までの距離と時間(「経由地 2/5 まで 12.3 km・25分(13:10着)」。経由地が無ければ空)
    var via = ""
    var offRoute = false
    var detour = false
    /// 次の案内の交差点の手前の車線(左から)。データが無い所は空
    var lanes: [NaviLaneMark] = []
    /// その次の案内(「その先」)。無ければ text が空
    var then = NaviThen()
    /// 次のカーブ(半径と目安の速さを出す)。600m(速いときは 30 秒ぶん)先までに無ければ nil
    var curve: NaviCurveMark?
}

/// 画面に出す次のカーブ
struct NaviCurveMark: Equatable {
    var icon: String
    /// 「右カーブ R45」
    var title: String
    /// 目安の速さ(km/h)
    var kmh: Int
    /// カーブの入口までの距離(「120 m」。カーブの中なら「いま」)
    var distance: String
    /// きつさ(0 = R60 より緩い、1 = R30〜60、2 = R30 以下)。色を変える
    var level: Int
    /// 近いのに目安より 5km/h 以上速い
    var fast: Bool
    /// すぐ後に続くカーブ(「続いて 左 R30」)。無ければ空
    var then: String
}

/// 車線1本の矢印と、この案内で使える車線か
struct NaviLaneMark: Equatable {
    var icon: String
    var ok: Bool
}

/// その次の案内
struct NaviThen: Equatable {
    var icon = ""
    var text = ""
    /// 次の案内からの距離(「120 m」)
    var gap = ""
}

/// コースの音声案内。位置を受け取って NaviEngine(NaviCore.swift)で案内を決め、読み上げる。
/// 声は再生用のオーディオで出すので、CarPlay につないでいれば車のスピーカーから出る(CarPlay の画面には出せない)。
/// コースから外れたときと「一般道」(データにない道)の区間は、Apple の経路(MKDirections)で案内する
final class Navigator: NSObject, ObservableObject, CLLocationManagerDelegate, AVSpeechSynthesizerDelegate {
    static let shared = Navigator()

    @Published private(set) var active = false
    @Published private(set) var name = ""
    /// コースの線(画面に描く)
    @Published private(set) var course: NaviLine?
    /// Apple の経路(コースに戻る道・一般道の区間)
    @Published private(set) var detourLine: NaviLine?
    /// これから進むコースの先 3km(地図で目立たせて、どちら向きに進むかわかるようにする)
    @Published private(set) var ahead: [GeoPoint] = []
    @Published private(set) var banner = NaviBanner()
    @Published private(set) var location: CLLocation?
    /// 現在地の住所(「愛知県豊田市足助町」など。Apple の住所検索で、300m 動くか 2 分ごとに取り直す)
    @Published private(set) var address = ""
    /// 声を出さない
    @Published var muted = false {
        didSet {
            log("mute", ["on": muted])
            if muted { queue.async { self.synth.stopSpeaking(at: .immediate) } }
        }
    }

    private enum DetourKind {
        /// コースから外れたので戻る
        case back
        /// 一般道の区間(コースの距離の範囲)
        case free(ClosedRange<Double>)
        /// 始めたときにコースから離れているので、スタート地点(コースの距離 m の所)まで行く
        case toStart(Double)
    }

    private let manager = CLLocationManager()
    /// 読み上げ(queue の中でだけ使う。止まったままになったら作り直す)
    private var synth = AVSpeechSynthesizer()
    /// 最後に読み上げが進んだ時刻(queue の中でだけ使う)
    private var speechMoved = Date.distantPast
    /// 最後に読み上げを頼んだ時刻(queue の中でだけ使う)
    private var speechAsked = Date.distantPast
    /// 走行フォルダの navi.jsonl への書き込み
    private let logQueue = DispatchQueue(label: "navi-log", qos: .utility)
    /// 読み上げとオーディオの切り替えはこの順番待ちで(メインスレッドを止めない)
    private let queue = DispatchQueue(label: "navi-speech", qos: .userInitiated)
    private var engine: NaviEngine?
    private var detour: NaviEngine?
    private var detourKind: DetourKind?
    /// Apple の経路で行く先(コースの距離 m)。残りの時間を「経路の残り + そこからのコースの時間」で出す
    private var detourTargetAt: Double?
    private var requesting = false
    /// 頼んでいる Apple の経路。返事が来ないままのことがあるので、40 秒で取りやめて頼み直す
    private var directions: MKDirections?
    private var lastRequest = Date.distantPast
    /// Apple の経路を頼んだ一般道の区間(始めの距離)
    private var freeRequested = Set<Int>()
    /// 目的地に着いた時刻
    private var arrivedAt: Date?
    /// 「目的地に着きました」を出しておく時間(秒)。過ぎたらナビを終える
    private static let arrivalShown = 60.0
    private var timer: Timer?
    private var spoke = false
    /// スタート地点までの道を探せなかったと言ったか(何度も言わない)
    private var toStartFailSaid = false
    /// コースに戻る道を探せなかったときの知らせ
    private var noRoute = NoRouteNotice()
    /// コースに戻る道の頼み直し(戻る先を先へずらす・同じ知らせを繰り返さない)
    private var back = BackPolicy()
    /// 戻る道を探せなかった(圏外など)。次に探せるかコースに戻るまで、画面にコースの方向を出す
    private var backFailed = false
    /// 経路を探せなかったと言った一般道の区間(始めの距離)
    private var freeFailSaid = Set<Int>()
    /// ahead を作ったときのコースの距離
    private var aheadFrom: Double?
    private let geocoder = CLGeocoder()
    private var geocodedAt: CLLocation?
    private var geocodedTime = Date.distantPast

    private override init() {
        super.init()
        manager.delegate = self
        manager.activityType = .automotiveNavigation
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = kCLDistanceFilterNone
        manager.pausesLocationUpdatesAutomatically = false
        synth.delegate = self
    }

    func start(_ guide: NaviGuideData) {
        guard let line = NaviLine(guide: guide) else { return }
        stop(silent: true)
        name = guide.name
        course = line
        engine = NaviEngine(line: line)
        detour = nil
        detourKind = nil
        detourLine = nil
        detourTargetAt = nil
        directions?.cancel()
        directions = nil
        requesting = false
        freeRequested = []
        arrivedAt = nil
        toStartFailSaid = false
        noRoute.reset()
        back.reset()
        backFailed = false
        freeFailSaid = []
        aheadFrom = nil
        ahead = []
        spoke = false
        address = ""
        geocodedAt = nil
        banner = NaviBanner(remaining: NaviSpeech.label(line.length), remainingTime: NaviSpeech.durationLabel(line.totalTime))
        active = true
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.startUpdatingLocation()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        Recorder.shared.updateIdleTimer()
        say(["「\(guide.name)」の案内を始めます"])
    }

    func stop(silent: Bool = false) {
        guard active else { return }
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        timer?.invalidate()
        timer = nil
        active = false
        engine = nil
        detour = nil
        detourKind = nil
        detourLine = nil
        detourTargetAt = nil
        course = nil
        ahead = []
        aheadFrom = nil
        Recorder.shared.updateIdleTimer()
        if !silent { say(["案内を終わります"]) }
    }

    // MARK: - 位置

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard active, let loc = locations.last, loc.horizontalAccuracy >= 0, loc.horizontalAccuracy <= 100, let engine else { return }
        // 始めたときに来る古い位置(前に止めた所など)は使わない
        guard loc.timestamp.timeIntervalSinceNow > -15 else { return }
        location = loc
        updateAddress(loc)
        defer {
            if !engine.offRoute {
                noRoute.reset()
                // 外れて戻る道の案内中でなければ(一般道の区間の経路は、コースに乗ったままでも頼み直す)
                if detour == nil { back.reset() }
                backFailed = false
            }
        }
        let p = GeoPoint(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude)
        let heading: Double? = loc.course >= 0 ? loc.course : nil
        let t = loc.timestamp.timeIntervalSince1970
        var says = engine.update(p, speed: loc.speed, heading: heading, hAcc: loc.horizontalAccuracy, time: t)
        if engine.arrived {
            // 着いたあとは道を探さない(着いた場所から走り出すと、終わったコースへ戻す案内が続いていた)
            says = says.filter { $0.contains("到着") }
            finishArrival()
        } else if let d = detour {
            let ds = d.update(p, speed: loc.speed, heading: heading, hAcc: loc.horizontalAccuracy, time: t)
            // Apple の経路で案内しているあいだは、コースの案内は「戻りました」「到着」だけ言う
            says = says.filter { $0.contains("戻りました") || $0.contains("到着") } + ds
            checkDetourEnd()
            // Apple の経路からも外れたら、頼み直す。経路を逆向きに走っている(止まっていたときに頼んだ経路が今の向きと逆、
            // 温泉などに寄って来た道を引き返した)ときも、今の向きで頼み直す(そのままだと右左が逆の案内になる)
            if detour != nil, let k = detourKind,
               (d.offDistance > 80 && Date().timeIntervalSince(lastRequest) > 30) || (d.wrongWay && Date().timeIntervalSince(lastRequest) > 15) {
                // 一般道の途中からコースごと外れたら、一般道の終わりに戻そうとし続けず、戻る先を先へずらす
                if case .free(let f) = k, engine.offRoute {
                    freeRequested.remove(Int(f.lowerBound))
                    requestDetour(.back)
                } else {
                    requestDetour(k)
                }
            }
        } else {
            planDetour()
        }
        if !spoke, engine.progress != nil {
            // コースに乗ったら、進む向きと最初の案内まで言う(Apple の経路の案内のあとでも言う)
            spoke = true
            says.insert(engine.startText(), at: 0)
        }
        say(says)
        updateBanner()
    }

    /// 住所を取り直す。初回・300m 以上動いて 20 秒たった・2 分たった、のどれかのとき(Apple の回数制限に当たらないよう間をあける)
    private func updateAddress(_ loc: CLLocation) {
        guard !geocoder.isGeocoding else { return }
        let since = Date().timeIntervalSince(geocodedTime)
        if let last = geocodedAt, !(since >= 120 || (since >= 20 && loc.distance(from: last) >= 300)) { return }
        geocodedAt = loc
        geocodedTime = Date()
        geocoder.reverseGeocodeLocation(loc, preferredLocale: Locale(identifier: "ja_JP")) { [weak self] marks, _ in
            guard let m = marks?.first else { return }
            var parts: [String] = []
            for p in [m.administrativeArea, m.locality, m.subLocality, m.thoroughfare] {
                if let p, !p.isEmpty, !parts.contains(p) { parts.append(p) }
            }
            let text = parts.joined()
            DispatchQueue.main.async {
                guard let self, self.active, !text.isEmpty else { return }
                self.address = text
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        NSLog("ナビの位置: \(error)")
    }

    /// 目的地に着いたあと。戻る道の案内をやめ、「着きました」をしばらく出してからナビを終える。終えたら true
    @discardableResult
    private func finishArrival() -> Bool {
        guard let at = arrivedAt else {
            arrivedAt = Date()
            log("arrive", [:])
            directions?.cancel()
            directions = nil
            requesting = false
            detour = nil
            detourKind = nil
            detourLine = nil
            detourTargetAt = nil
            return false
        }
        guard Date().timeIntervalSince(at) >= Navigator.arrivalShown else { return false }
        stop(silent: true)
        return true
    }

    private func tick() {
        guard active, let engine else { return }
        let t = Date().timeIntervalSince1970
        var says = engine.tick(time: t)
        if engine.arrived {
            if finishArrival() { return }
        } else if let d = detour {
            says = d.tick(time: t)
        }
        say(says)
        updateBanner()
    }

    // MARK: - Apple の経路(コースに戻る道・一般道)

    /// コースから外れた・一般道の区間が近いときに、Apple の経路を頼む
    private func planDetour() {
        if requesting, Date().timeIntervalSince(lastRequest) > 40 {
            log("timeout", [:])
            directions?.cancel()
            directions = nil
            requesting = false
        }
        guard let engine, let course, !requesting else { return }
        // 始めたときにコースから離れている: スタート地点(遠くから途中で始め直したときは、近いコースの所)まで Apple の経路で
        if !engine.joined, let a = engine.approach {
            if Date().timeIntervalSince(lastRequest) > 30 { requestDetour(.toStart(Navigator.joinTarget(course, a, location))) }
            return
        }
        if engine.offRoute {
            if Date().timeIntervalSince(lastRequest) > 30 { requestDetour(.back) }
            return
        }
        guard let p = engine.progress else { return }
        // 一般道の区間の 700m 手前(短い区間は直線のままでも迷わないので頼まない)
        if let f = course.appleLegs.first(where: { $0.lowerBound - p < 700 && $0.upperBound > p + 50 }),
           !freeRequested.contains(Int(f.lowerBound)), Date().timeIntervalSince(lastRequest) > 20 {
            freeRequested.insert(Int(f.lowerBound))
            requestDetour(.free(f))
        }
    }

    /// コースに乗る所。スタート地点が 20km 以内か、近いコースの所がコースの最初の 5km ならスタート地点。
    /// それより先(翌日に途中から始め直した)なら、近いコースの所
    static func joinTarget(_ course: NaviLine, _ a: NaviLine.Match, _ loc: CLLocation?) -> Double {
        guard let loc, let first = course.pts.first else { return 0 }
        let here = GeoPoint(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude)
        return a.at < 5000 || geoDistance(here, first) < 20_000 ? 0 : a.at
    }

    private func checkDetourEnd() {
        guard let engine, let d = detour, let k = detourKind else { return }
        var done = d.arrived
        switch k {
        case .back:
            if !engine.offRoute { done = true }
        case .free(let f):
            if !engine.offRoute, let p = engine.progress, p >= f.upperBound - 30 { done = true }
        case .toStart:
            if engine.joined { done = true }
        }
        if done {
            detour = nil
            detourKind = nil
            detourLine = nil
            detourTargetAt = nil
        }
    }

    private func requestDetour(_ kind: DetourKind) {
        guard let course, let engine, let loc = location else { return }
        let targetAt: Double
        switch kind {
        case .back:
            // コースの先で、いま進んでいる向きの先にいちばん近い所へ戻る(後ろへ戻るとUターンになるため)。
            // 向きが分からないときは、外れる前にいた所の 300m 先
            // 戻る道に従わずに走り続けているときは、戻る先をだんだん先へずらす(同じ所へ U ターンで戻そうとし続けないように)
            let p = engine.progress ?? 0
            targetAt = Navigator.backTarget(course, progress: p, loc: loc, skip: back.skip(nextVia: course.nextVia(after: p).map { $0.at - p }))
            back.tried()
        case .free(let f):
            // 経由地まではちょうどそこまで(50m 先にすると、もう戻りの道になる)
            targetAt = course.endsAtVia(f) ? f.upperBound : min(course.length, f.upperBound + 50)
        case .toStart(let at):
            targetAt = at
        }
        let target = course.point(at: targetAt)
        requesting = true
        lastRequest = Date()
        let req = MKDirections.Request()
        req.source = MKMapItem(placemark: MKPlacemark(coordinate: loc.coordinate))
        req.destination = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: target.lat, longitude: target.lon)))
        req.transportType = .automobile
        // Apple の経路は今の向きを知らないので、いくつか出してもらい、今の進む向きのまま走り出せるものを選ぶ
        req.requestsAlternateRoutes = true
        let heading: Double? = loc.course >= 0 && loc.speed > 2 ? loc.course : nil
        let asked = MKDirections(request: req)
        directions = asked
        asked.calculate { [weak self] res, err in
            DispatchQueue.main.async {
                // 取りやめた・頼み直したあとに届いた返事は使わない
                guard let self, self.directions === asked else { return }
                self.directions = nil
                self.requesting = false
                // 電波が弱いと返事が遅い。待っているあいだに案内を終えた・コースに戻った・一般道の区間を過ぎたなら使わない
                guard self.active, self.engine === engine, self.stillNeeded(kind) else { return }
                guard let route = Navigator.pick(res?.routes ?? [], heading: heading) else {
                    NSLog("Apple の経路を取れません: \(String(describing: err))")
                    // 一般道の区間は、電波が戻ったら頼み直す(20 秒おき)
                    if case .free(let f) = kind {
                        self.freeRequested.remove(Int(f.lowerBound))
                        if self.detour == nil, self.freeFailSaid.insert(Int(f.lowerBound)).inserted {
                            self.say(["電波が届かないか、一般道の経路を探せません。地図の青い線に沿って進んでください"])
                        }
                    }
                    // 前に探せた経路があれば(そこからも外れて頼み直した)、それを出したまま
                    if case .back = kind, self.detour == nil {
                        self.backFailed = true
                        if let text = self.noRoute.failed(at: Date().timeIntervalSince1970, hint: self.courseHint() ?? "コースに向かってください") { self.say([text]) }
                    }
                    if case .toStart(let at) = kind, !self.toStartFailSaid {
                        self.toStartFailSaid = true
                        self.say([at > 0 ? "コースまでの道を探せませんでした。地図の青い線に向かってください" : "スタート地点までの道を探せませんでした。地図の旗に向かってください"])
                    }
                    return
                }
                let goal: String
                switch kind {
                case .toStart(let at): goal = at > 0 ? "コースに乗る所" : "スタート地点"
                case .free(let f): goal = course.endsAtVia(f) ? "経由地" : "コースに戻る所"
                case .back: goal = "コースに戻る所"
                }
                let line = Navigator.line(of: route, goal: goal)
                self.detour = NaviEngine(line: line, isDetour: true)
                self.detourKind = kind
                self.detourLine = line
                self.detourTargetAt = targetAt
                self.noRoute.reset()
                self.backFailed = false
                var intro: String
                switch kind {
                case .back: intro = "コースに戻る道を案内します"
                case .free: intro = "ここからの一般道は、アップルの経路で案内します"
                case .toStart(let at): intro = at > 0 ? "コースまでの道を、アップルの経路で案内します" : "スタート地点までの道を、アップルの経路で案内します"
                }
                // どの経路も今の向きと逆(Uターンが要る)なら、そう言う(Apple の手順は経路の向きで右左を言うため)
                var uturn = false
                if let h = heading, let b = Navigator.startBearing(route), abs(angleDiff(b, h)) > 120 {
                    uturn = true
                    intro += "。いまと逆の向きの道です。安全な所でUターンしてください"
                } else if let s = line.steps.first(where: { $0.kind != "arrive" }) {
                    intro += "。\(NaviSpeech.distance(max(0, s.at)))先、\(s.text)"
                }
                self.log("detour", ["to": Int(targetAt), "uturn": uturn])
                // 30 秒おきの頼み直しのたびに同じ知らせを言わない(曲がる所の案内は、経路に沿って別に言う)
                if self.back.shouldSay(at: Date().timeIntervalSince1970) { self.say([intro]) }
                self.updateBanner()
            }
        }
    }

    /// 頼んだ経路が、返事の来た今もまだ要るか
    private func stillNeeded(_ kind: DetourKind) -> Bool {
        guard let engine else { return false }
        switch kind {
        case .back: return engine.offRoute
        case .free(let f): return engine.offRoute || (engine.progress ?? 0) < f.upperBound - 30
        case .toStart: return !engine.joined
        }
    }

    /// 今の位置から見た、コースに戻る所の方向と距離
    private func courseHint() -> String? {
        guard let course, let engine, let loc = location else { return nil }
        let to = course.point(at: Navigator.backTarget(course, progress: engine.progress ?? 0, loc: loc))
        return NaviSpeech.courseHint(from: GeoPoint(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude), to: to,
                                     heading: loc.course >= 0 && loc.speed > 2 ? loc.course : nil)
    }

    /// コースに戻る所(コースの距離 m)。外れる前にいた所の 300m〜5km 先のうち、
    /// いまの進む向きに 500m 進んだ所にいちばん近い所。向きが分からないときは 300m 先
    static func backTarget(_ course: NaviLine, progress: Double, loc: CLLocation, skip: Double = BackPolicy.first) -> Double {
        let near = min(course.length, progress + skip)
        guard loc.course >= 0, loc.speed > 2 else { return near }
        let r = loc.course * .pi / 180
        let lat = loc.coordinate.latitude + 500 * cos(r) / 110_950
        let lon = loc.coordinate.longitude + 500 * sin(r) / (111_320 * cos(loc.coordinate.latitude * .pi / 180))
        let front = GeoPoint(lat: lat, lon: lon)
        var best = (at: near, d: geoDistance(course.point(at: near), front))
        var m = near
        while m <= min(course.length, progress + skip + 4700) {
            let d = geoDistance(course.point(at: m), front)
            if d < best.d { best = (at: m, d: d) }
            m += 100
        }
        return best.at
    }

    /// Apple の経路のうち、走り出しの向き(最初の 80m)が今の進む向きに近いもの。
    /// 向きが分からない・どれも逆向き(Uターン)なら、最初の(いちばん良いとされる)経路
    static func pick(_ routes: [MKRoute], heading: Double?) -> MKRoute? {
        guard let first = routes.first else { return nil }
        guard let h = heading, routes.count > 1 else { return first }
        let ok = routes.filter { r in startBearing(r).map { abs(angleDiff($0, h)) < 90 } ?? false }
        return ok.first ?? first
    }

    /// Apple の経路の走り出し(最初の 80m)の向き
    static func startBearing(_ r: MKRoute) -> Double? {
        let n = r.polyline.pointCount
        let mp = r.polyline.points()
        guard n >= 2 else { return nil }
        let a = GeoPoint(lat: mp[0].coordinate.latitude, lon: mp[0].coordinate.longitude)
        for k in 1..<n {
            let b = GeoPoint(lat: mp[k].coordinate.latitude, lon: mp[k].coordinate.longitude)
            if geoDistance(a, b) >= 80 || k == n - 1 { return geoBearing(a, b) }
        }
        return nil
    }

    /// Apple の手順の文から曲がる向き(右がプラス)。「右側の車線を使って左折」のような文は、車線の「右側/左側」を除いて、先に出る方を使う
    static func appleAngle(_ text: String) -> Double {
        let t = text.replacingOccurrences(of: "右側", with: "").replacingOccurrences(of: "左側", with: "")
        let r = t.range(of: "右")?.lowerBound
        let l = t.range(of: "左")?.lowerBound
        if let r, let l { return r < l ? 90 : -90 }
        return r != nil ? 90 : l != nil ? -90 : 0
    }

    /// Apple の経路を、案内する線にする(手順の文は日本語の「右折して…」など)
    private static func line(of route: MKRoute, goal: String) -> NaviLine {
        let n = route.polyline.pointCount
        let mp = route.polyline.points()
        var pts: [GeoPoint] = []
        pts.reserveCapacity(n)
        for k in 0..<n {
            let c = mp[k].coordinate
            pts.append(GeoPoint(lat: c.latitude, lon: c.longitude))
        }
        var steps: [NaviLine.Step] = []
        var at = 0.0
        for s in route.steps {
            let text = s.instructions.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty && at > 0 && !NaviSpeech.isAppleArrival(text) {
                let angle = Navigator.appleAngle(text)
                steps.append(NaviLine.Step(at: at, kind: "apple", angle: angle, text: text, road: s.notice ?? ""))
            }
            at += s.distance
        }
        if pts.count < 2, let first = pts.first { pts.append(first) }
        let len = zip(pts, pts.dropFirst()).reduce(0.0) { $0 + geoDistance($1.0, $1.1) }
        steps.removeAll { $0.at >= len - 25 }
        steps.append(NaviLine.Step(at: len, kind: "arrive", angle: 0, text: goal, road: ""))
        // 各点までの時間は、Apple の見積もり(expectedTravelTime)を道のりで配る
        var times: [Double] = [0]
        var d = 0.0
        for k in pts.indices.dropFirst() {
            d += geoDistance(pts[k - 1], pts[k])
            times.append(len > 0 ? route.expectedTravelTime * d / len : 0)
        }
        return NaviLine(pts: pts, steps: steps, times: times)
    }

    // MARK: - 画面

    private func updateBanner() {
        guard let engine, let course else { return }
        let e = detour ?? engine
        var b = NaviBanner()
        b.offRoute = engine.offRoute && detour == nil
        b.detour = detour != nil
        if let rem = engine.remaining { b.remaining = NaviSpeech.label(rem) }
        // 目的地までの時間: コースの見積もり(地図で出発日時・自分の走行ログの速さから出したもの)の残り。
        // Apple の経路で戻る・一般道を行く間は、その経路の残り + 戻る所からのコースの時間
        var restTime: Double?
        if let p = engine.progress {
            b.current = course.road(at: p)
            restTime = course.duration(from: p, to: course.length)
            if let v = course.nextVia(after: p) {
                let t = course.duration(from: p, to: v.at)
                b.via = "経由地 \(v.index + 1)/\(course.via.count) まで \(NaviSpeech.label(v.at - p))・\(NaviSpeech.durationLabel(t))(\(NaviSpeech.arrivalLabel(t)))"
            }
        }
        if let d = detour, let to = detourTargetAt, let dp = d.progress {
            restTime = d.line.duration(from: dp, to: d.line.length) + course.duration(from: to, to: course.length)
        }
        // コースに乗る前: スタート地点(またはコース)までの距離
        var joinAt: Double?
        if !engine.joined, let a = engine.approach {
            let at = Navigator.joinTarget(course, a, location)
            joinAt = at
            b.remaining = NaviSpeech.label(course.length - at)
            b.current = at > 0 ? "コースに乗ると案内を始めます" : "スタート地点から案内を始めます"
            if detour == nil { restTime = course.duration(from: at, to: course.length) }
        }
        if let t = restTime, !engine.arrived {
            b.remainingTime = "\(NaviSpeech.durationLabel(t))・\(NaviSpeech.arrivalLabel(t))"
        }
        updateAhead(from: joinAt ?? engine.progress)
        if engine.arrived {
            b.icon = "flag.checkered"
            b.text = "目的地に着きました"
        } else if let d = detour, d.wrongWay {
            b.icon = "arrow.uturn.down"
            b.text = requesting ? "戻る道を探しています" : "道と逆の向きに進んでいます"
        } else if b.offRoute {
            b.icon = "exclamationmark.triangle.fill"
            b.text = requesting && !backFailed ? "戻る道を探しています" : engine.wrongWay ? "コースと逆の向きに進んでいます" : "コースから外れています"
            b.distance = NaviSpeech.label(engine.offDistance)
            // 圏外などで戻る道を出せないあいだは、コースの方向と距離を出し続ける
            if backFailed, let hint = courseHint() {
                b.text = hint
                b.distance = ""
            }
        } else if let at = joinAt, detour == nil {
            b.icon = "flag.fill"
            b.text = requesting ? "道を探しています" : at > 0 ? "コースに向かってください" : "スタート地点に向かってください"
            if let loc = location {
                let here = GeoPoint(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude)
                b.distance = NaviSpeech.label(geoDistance(here, course.point(at: at)))
            }
        } else if let s = e.nextStep, let d = e.distanceToNext {
            b.icon = Navigator.icon(s)
            b.distance = NaviSpeech.label(d)
            var arriveText = "目的地"
            if detour != nil {
                if case .toStart(let at)? = detourKind {
                    arriveText = at > 0 ? "コースに乗る所" : "スタート地点"
                } else if case .free(let f)? = detourKind, course.endsAtVia(f) {
                    arriveText = "経由地"
                } else {
                    arriveText = "コースに戻る所"
                }
            }
            b.text = s.kind == "arrive" ? arriveText : s.text
            b.road = s.road
            b.lanes = Navigator.laneMarks(s)
            if s.kind != "arrive", let n = e.followingStep {
                b.then = NaviThen(icon: Navigator.icon(n), text: n.kind == "arrive" ? arriveText : n.text, gap: NaviSpeech.label(max(0, n.at - s.at)))
            }
        }
        if detour == nil, !b.offRoute, engine.joined, !engine.arrived, !engine.wrongWay, let p = engine.progress {
            b.curve = Navigator.curveMark(course, at: p, speed: location?.speed ?? -1)
        }
        if b != banner { banner = b }
    }

    /// 次のカーブの表示。p はコースの上の位置(m)、speed は今の速さ(m/s。わからなければ負)
    static func curveMark(_ line: NaviLine, at p: Double, speed: Double) -> NaviCurveMark? {
        // 速いほど手前から: 30 秒ぶん(100 km/h で 830m)。遅いときは 600m
        guard let c = line.nextCurve(after: p, within: max(600, speed * 30)) else { return nil }
        let d = max(0, c.start - p)
        let a = abs(c.angle)
        let icon = a >= 150 ? (c.isRight ? "arrow.uturn.right" : "arrow.uturn.left")
            : a >= 60 ? (c.isRight ? "arrow.turn.up.right" : "arrow.turn.up.left")
            : (c.isRight ? "arrow.up.right" : "arrow.up.left")
        let level = c.radius <= 30 ? 2 : c.radius <= 60 ? 1 : 0
        let fast = speed >= 0 && d <= max(200, speed * 10) && speed * 3.6 >= Double(c.targetKmh + 5)
        var then = ""
        if let n = line.curve(after: c) {
            then = "続いて \(n.isRight ? "右" : "左") \(n.radiusLabel)・\(n.targetKmh)"
        }
        return NaviCurveMark(icon: icon, title: c.label, kmh: c.targetKmh, distance: d < 1 ? "いま" : NaviSpeech.label(d), level: level, fast: fast, then: then)
    }

    /// これから進むコースの先 3km の線。50m 以上進んだら作り直す
    private func updateAhead(from: Double?) {
        guard let course, let from else {
            if !ahead.isEmpty { ahead = [] }
            aheadFrom = nil
            return
        }
        if let last = aheadFrom, abs(last - from) < 50 { return }
        aheadFrom = from
        var pts: [GeoPoint] = []
        var m = from
        let end = min(course.length, from + 3000)
        while m < end {
            pts.append(course.point(at: m))
            m += 50
        }
        pts.append(course.point(at: end))
        ahead = pts.count >= 2 ? pts : []
    }

    /// 車線の向き(turn:lanes の値)の矢印
    static func laneIcon(_ dir: String) -> String {
        switch dir {
        case "left", "sharp_left": return "arrow.turn.up.left"
        case "slight_left", "merge_to_left": return "arrow.up.left"
        case "right", "sharp_right": return "arrow.turn.up.right"
        case "slight_right", "merge_to_right": return "arrow.up.right"
        case "reverse": return "arrow.uturn.down"
        default: return "arrow.up"
        }
    }

    /// 案内の車線を矢印にする。使える車線は、案内の向きに近い矢印を出す(「左折・直進」の車線で直進するなら直進の矢印)
    static func laneMarks(_ s: NaviLine.Step) -> [NaviLaneMark] {
        guard s.lanes.count >= 2 else { return [] }
        let want = icon(s)
        return s.lanes.enumerated().map { k, lane in
            let icons = lane.split(separator: ";").map { laneIcon(String($0)) }
            let ok = s.use.contains(k)
            let pick = ok ? (icons.first { $0 == want } ?? icons.first) : icons.first
            return NaviLaneMark(icon: pick ?? "arrow.up", ok: ok)
        }
    }

    static func icon(_ s: NaviLine.Step) -> String {
        let a = abs(s.angle)
        let right = s.angle > 0
        switch s.kind {
        case "arrive": return "flag.checkered"
        case "free": return "map"
        case "enterExp", "jct", "exitExp":
            return a < 3 ? "arrow.up" : right ? "arrow.up.right" : "arrow.up.left"
        default:
            if a < 25 { return "arrow.up" }
            if a < 55 { return right ? "arrow.up.right" : "arrow.up.left" }
            if a < 150 { return right ? "arrow.turn.up.right" : "arrow.turn.up.left" }
            return "arrow.uturn.down"
        }
    }

    // MARK: - 声

    private func say(_ texts: [String], force: Bool = false) {
        let list = texts.filter { !$0.isEmpty }
        guard !list.isEmpty else { return }
        for t in list { log("say", ["text": t, "silent": muted && !force]) }
        guard force || !muted else { return }
        let volume = Float(AppSettings.shared.naviVolume)
        let duck = AppSettings.shared.naviDuck
        queue.async {
            let s = AVAudioSession.sharedInstance()
            do {
                // ナビの声: ほかの音(音楽・ほかのナビ)は小さくして(設定でやめられる)、話し声のアプリは一時停止してもらう
                try s.setCategory(.playback, mode: .voicePrompt,
                                  options: duck ? [.duckOthers, .interruptSpokenAudioAndMixWithOthers] : [.mixWithOthers, .interruptSpokenAudioAndMixWithOthers])
                try s.setActive(true)
            } catch {
                NSLog("ナビの声のオーディオを設定できません: \(error)")
            }
            self.reviveSpeech()
            self.speechAsked = Date()
            for t in list {
                let u = AVSpeechUtterance(string: t)
                u.voice = AVSpeechSynthesisVoice(language: "ja-JP")
                u.rate = AVSpeechUtteranceDefaultSpeechRate * 1.05
                u.volume = volume
                self.synth.speak(u)
            }
        }
    }

    /// 読み上げが途中で止まったままなら、作り直す(queue の中で呼ぶ)。ほかのナビの声などに割り込まれると、
    /// 読んでいる途中のまま進まなくなり、後の案内が全部並んだまま出ないことがある
    private func reviveSpeech() {
        defer { if !synth.isSpeaking { speechMoved = Date() } }
        guard synth.isSpeaking, synth.isPaused || Date().timeIntervalSince(speechMoved) > 20 else { return }
        log("revive", [:])
        synth.delegate = nil
        synth.stopSpeaking(at: .immediate)
        synth = AVSpeechSynthesizer()
        synth.delegate = self
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange, utterance: AVSpeechUtterance) {
        queue.async { self.speechMoved = Date() }
    }

    /// 記録中なら、ナビの動き(言った文・外れた・経路を頼んだなど)を走行フォルダの navi.jsonl に1行ずつ残す
    private func log(_ event: String, _ more: [String: Any]) {
        let t = (Date().timeIntervalSince1970 * 10).rounded() / 10
        let write = { [logQueue] in
            guard let id = Recorder.shared.current?.id else { return }
            var o = more
            o["t"] = t
            o["event"] = event
            if let e = self.engine {
                if let p = e.progress { o["at"] = Int(p) }
                o["off"] = Int(e.offDistance)
                o["offRoute"] = e.offRoute
            }
            guard var d = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]) else { return }
            d.append(0x0A)
            let file = LogStore.shared.dir(id).appendingPathComponent(NaviLog.fileName)
            logQueue.async {
                if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil) }
                guard let h = try? FileHandle(forWritingTo: file) else { return }
                h.seekToEndOfFile()
                h.write(d)
                try? h.close()
            }
        }
        if Thread.isMainThread { write() } else { DispatchQueue.main.async(execute: write) }
    }

    /// 車窓スポット案内(ScenicGuide)の声。ナビの「声を出さない」に従う。ナビの案内を話している間は割り込まず後ろに並ぶ
    func sayScenic(_ text: String) {
        say([text])
    }

    /// 音量の設定を変えたときに、その大きさで試しに話す
    func sayTest() {
        queue.async { self.synth.stopSpeaking(at: .immediate) }
        say(["この大きさで案内します"], force: true)
    }

    /// ヘルプの「試しに聞く」から呼ぶ(「声を出さない」でも話す)
    func sayPreview(_ text: String) {
        queue.async { self.synth.stopSpeaking(at: .immediate) }
        say([text], force: true)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        queue.async { self.speechMoved = Date() }
        restoreAudio()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        restoreAudio()
    }

    /// 読み終えたら、ほかの音の大きさを戻し、記録の合図の音(Beeper)の設定に戻す
    private func restoreAudio() {
        queue.asyncAfter(deadline: .now() + 0.3) {
            // 頼んだ直後は isSpeaking がまだ false のことがある。ここでオーディオを止めると、その案内が途中で止まったままになる
            guard !self.synth.isSpeaking, Date().timeIntervalSince(self.speechAsked) > 0.8 else { return }
            let s = AVAudioSession.sharedInstance()
            try? s.setActive(false, options: .notifyOthersOnDeactivation)
            try? s.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        }
    }
}
