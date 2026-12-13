import CoreLocation
import CoreMotion
import UIKit

/// 記録中かどうかだけを知らせる。Recorder は記録中 1 秒に何回も変わる(速度・G・軌跡など)ので、
/// 記録中かどうかしか使わない画面(ログ・振り返り・設定)はこちらを見る。Recorder を見ると、裏のタブに開いたままの
/// 振り返り(グラフ)まで 1 秒に何回も描き直され、iPhone X では画面が固まって iOS に終了させられた(2026-11-18)
final class RecordingState: ObservableObject {
    static let shared = RecordingState()
    @Published fileprivate(set) var isRecording = false
    private init() {}
}

/// GPS・加速度・回転・気圧を記録する。位置情報のバックグラウンド更新でアプリが動き続けるので、
/// 画面を消しても、ほかのアプリを開いても記録が続く
final class Recorder: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = Recorder()

    @Published private(set) var isRecording = false {
        didSet { if RecordingState.shared.isRecording != isRecording { RecordingState.shared.isRecording = isRecording } }
    }
    @Published private(set) var current: SessionMeta?
    @Published private(set) var speedMS: Double = 0
    @Published private(set) var horizontalAccuracy: Double = -1
    @Published private(set) var horizontalG: Double = 0
    /// GPS の高度(m)。測れていなければ nil
    @Published private(set) var altitudeM: Double?
    /// 記録中・直前に記録した移動手段
    @Published private(set) var mode: TravelMode = .car
    /// 直前に止めた車以外の移動(記録画面にまとめを出す)
    @Published var lastTrip: SessionMeta?
    /// 速度を位置の動きから推定している(トンネルなどで GPS の速度が来ないとき)
    @Published private(set) var speedEstimated = false
    /// 画面の上に少しのあいだ出す知らせ(「音を鳴らさない」設定のときの代わり)
    @Published private(set) var notice: (text: String, at: Date)?
    /// 速度の推定に使う、ひとつ前の位置(この3つは位置のスレッドの中だけで使う)
    private var prevForSpeed: CLLocation?
    private var estimatedSpeed: Double = 0
    /// いま速度を推定している途中か(推定値を location.csv の speed_est_ms 列にも書く)
    private var estimating = false

    /// 画面で知らせる(メインスレッドで呼ぶ)
    func showNotice(_ text: String) {
        let n = (text: text, at: Date())
        notice = n
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            if self.notice?.at == n.at { self.notice = nil }
        }
    }

    /// GPS の受信状態(記録中のランプ)
    @Published private(set) var gpsStatus: GPSStatus = .searching
    /// この記録で GPS の切断・再接続をバイブで知らせるか。記録開始のときに設定の値(既定はオン)から始め、
    /// 記録中は記録画面のボタンで切り替えられる(切り替えはこの記録だけ。次の記録はまた設定の値から)
    @Published var gpsVibrateNow = true
    /// 最後に使える位置(±50m 以内)が来た時刻(端末の起動からの秒)
    private var lastUsableFix: TimeInterval?
    private var lastFixAccuracy: Double = -1
    private var gpsTimer: Timer?
    @Published private(set) var track: [CLLocationCoordinate2D] = []
    @Published private(set) var authorization: CLAuthorizationStatus = .notDetermined
    @Published var flash = false
    /// 記録中のサポート(G の点・直近 5 分の点数・出来事の回数)
    @Published private(set) var coachState = CoachState()
    /// motionQueue の中だけで使う
    private var coach: LiveCoach?

    /// 位置はメインスレッドではなく専用のスレッドで受け取る(画面が固まっても記録が続く)。
    /// location の設定・開始・停止もこのスレッドで行う
    private let locThread: LocationThread
    private let location: CLLocationManager
    /// 位置のスレッドの中だけで使う「記録中か」(メインの isRecording とは別に持つ)
    private var locRecording = false
    private let motion = CMMotionManager()
    private let altimeter = CMAltimeter()
    private let motionQueue = OperationQueue()
    /// ファイルへの書き込みはこの順番待ちで1つずつ行う
    private let io = DispatchQueue(label: "recorder.io")

    private var gpx: GPXWriter?
    private var locationCSV: AppendFile?
    private var motionCSV: AppendFile?
    private var pressureCSV: AppendFile?
    private var meta: SessionMeta?
    /// 位置のスレッドの中だけで使う
    private var lastGood: CLLocation?
    /// 最後に来た位置(目印を付けるときにメインスレッドから読むので、鍵をかけて読み書きする)
    private var lastLocation: CLLocation? {
        get { lastLocationLock.lock(); defer { lastLocationLock.unlock() }; return _lastLocation }
        set { lastLocationLock.lock(); _lastLocation = newValue; lastLocationLock.unlock() }
    }
    private var _lastLocation: CLLocation?
    private let lastLocationLock = NSLock()
    private var lastUIUpdate: TimeInterval = 0
    /// G円だけを 10 Hz で動かすための最後の時刻(LiveG)
    private var lastLiveGUpdate: TimeInterval = 0
    private var lastMetaSave: TimeInterval = 0

    /// 画面に出す値は、ここにためて 1 秒に 1 回だけまとめて出す(メインスレッドで使う)。
    /// 位置・加速度が来るたびに @Published を書き換えると、記録画面が 1 秒に何回も描き直される。
    /// iPhone X では記録して 1 時間ほどで SwiftUI の描き直しが 10 秒を超え、iOS に終了させられた
    /// (2026-11-29 伊豆で 4 回。.ips はどれも scene-update watchdog・メインスレッドは SwiftUI の更新中)
    private struct PendingUI {
        var speed: Double?
        var speedEstimated = false
        var horizontalAccuracy: Double?
        var altitude: Double??
        var horizontalG: Double?
        var coach: CoachState?
        var track: [CLLocationCoordinate2D] = []
        var current: SessionMeta?
    }
    private var pending = PendingUI()

    private override init() {
        // 作ったスレッドの RunLoop に位置が届くので、位置のスレッドの上で作る
        let thread = LocationThread()
        locThread = thread
        location = thread.sync { CLLocationManager() }
        super.init()
        motionQueue.maxConcurrentOperationCount = 1
        motionQueue.qualityOfService = .userInitiated
        let loc = location
        authorization = locThread.sync {
            loc.delegate = self
            loc.desiredAccuracy = kCLLocationAccuracyBestForNavigation
            loc.distanceFilter = kCLDistanceFilterNone
            loc.activityType = .automotiveNavigation
            loc.pausesLocationUpdatesAutomatically = false
            return loc.authorizationStatus
        }
    }

    // MARK: - 開始・停止

    func start() {
        guard !isRecording else { return }
        lastEvaluation = nil
        lastTrip = nil
        let mode = AppSettings.shared.travelMode
        self.mode = mode
        // 記録中のサポート(G の点・急な操作の音)は車のときだけ
        if mode.isCar {
            let c = LiveCoach()
            c.onEvent = { e in
                DispatchQueue.main.async {
                if AppSettings.shared.soundOff {
                    Recorder.shared.showNotice(e.rawValue)
                } else if AppSettings.shared.coachSound {
                    Beeper.shared.playLater(.coach(e))
                }
            }
            }
            coach = c
        } else {
            coach = nil
        }
        coachState = CoachState()
        pending = PendingUI()
        altitudeM = nil
        speedEstimated = false
        if keepingAliveForUpload {
            keepingAliveForUpload = false
            keepAliveDeadline?.cancel()
            keepAliveDeadline = nil
        }
        restoreRecordingAccuracy()
        locThread.async {
            if self.location.authorizationStatus == .notDetermined {
                self.location.requestWhenInUseAuthorization()
            } else if self.location.authorizationStatus == .authorizedWhenInUse {
                // 画面を消しても続けるには「常に許可」が要る
                self.location.requestAlwaysAuthorization()
            }
        }

        let now = Date()
        let id = Fmt.sessionID.string(from: now)
        let dir = LogStore.shared.dir(id)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let uptimeToUnix = now.timeIntervalSince1970 - ProcessInfo.processInfo.systemUptime
        let info = Bundle.main.infoDictionary
        var m = SessionMeta(
            id: id, start: now, end: nil,
            device: Recorder.deviceModel(), systemVersion: UIDevice.current.systemVersion,
            appVersion: "\(info?["CFBundleShortVersionString"] ?? "?") (\(info?["CFBundleVersion"] ?? "?"))",
            // 同乗も運転評価をするので、加速度は車と同じ頻度で取る
            motionHz: mode.hasDriveEval ? AppSettings.shared.motionHz : TravelMode.tripMotionHz, uptimeToUnix: uptimeToUnix)
        m.points = 0
        m.mode = mode

        do {
            gpx = try GPXWriter(url: dir.appendingPathComponent("track.gpx"), name: id)
            locationCSV = try AppendFile(url: dir.appendingPathComponent("location.csv"), header:
                "unix_s,lat,lon,alt_m,h_acc_m,v_acc_m,speed_ms,speed_acc_ms,course_deg,course_acc_deg,floor,speed_est_ms\n",
                flushBytes: 8 * 1024)
            motionCSV = try AppendFile(url: dir.appendingPathComponent("motion.csv"), header:
                "unix_s,ax_g,ay_g,az_g,grav_x,grav_y,grav_z,rot_x_rads,rot_y_rads,rot_z_rads,q_w,q_x,q_y,q_z,heading_deg\n")
            pressureCSV = try AppendFile(url: dir.appendingPathComponent("pressure.csv"), header:
                "unix_s,pressure_hpa,rel_alt_m\n", flushBytes: 4 * 1024)
        } catch {
            NSLog("ファイルを作れません: \(error)")
            return
        }

        meta = m
        lastLocation = nil
        LogStore.shared.save(m)
        current = m
        track = []
        isRecording = true
        updateIdleTimer()
        startGPSWatch()

        locThread.async {
            self.lastGood = nil
            self.prevForSpeed = nil
            self.estimatedSpeed = 0
            self.estimating = false
            self.locRecording = true
            self.location.allowsBackgroundLocationUpdates = true
            self.location.showsBackgroundLocationIndicator = true
            self.location.startUpdatingLocation()
            self.location.startUpdatingHeading()
        }
        startMotion(hz: m.motionHz, uptimeToUnix: uptimeToUnix)
        startAltimeter(uptimeToUnix: uptimeToUnix)
        // 雨雲レーダー(ネットにつながっているときだけ取れる)。飛行機では取らない
        if mode != .plane {
            RainFetcher.shared.start(folder: dir, at: now)
            AmedasFetcher.shared.start(folder: dir)
        }
        // 車窓から見える山・名所の案内(飛行機では出さない)
        ScenicGuide.shared.start(folder: dir, mode: mode)

        // 車なら、記録を始めたときに動画と合わせる合図(光と音)を自動で1回出す。
        // 電車や飛行機の中では音を鳴らさない
        if mode.isCar { addMarker("sync") }
    }

    /// 停止ボタンから呼ぶ。止める直前に同期の合図(光と音)を出し、鳴り終わってから止める
    @Published private(set) var isStopping = false
    /// 止めたあと、評価を計算している間 true
    @Published private(set) var isEvaluating = false
    /// 直前に止めた走行の評価(記録画面に出す)
    @Published var lastEvaluation: (id: String, eval: Evaluation)?
    func stopWithSync() {
        guard isRecording, !isStopping else { return }
        guard mode.isCar else { stop(); return }
        isStopping = true
        addMarker("sync")
        // 同期音は 0.52 秒。少し余裕を持たせてから停止音を鳴らして止める
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            self.isStopping = false
            self.stop()
        }
    }

    /// 記録中で「記録中は画面を消さない」がオンのときだけ、画面の自動ロックを止める
    func updateIdleTimer() {
        // ナビの案内中も画面を消さない
        let on = (isRecording && AppSettings.shared.keepScreenOn) || Navigator.shared.active
        DispatchQueue.main.async { UIApplication.shared.isIdleTimerDisabled = on }
    }

    func stop() {
        guard isRecording else { return }
        // 位置のスレッドで受け取り中の位置を書き終えてから閉じる(この後の io.sync より前に書き込みが並ぶ)
        locThread.sync {
            self.locRecording = false
            self.location.stopUpdatingHeading()
        }
        if AppSettings.shared.autoUpload {
            // 送り終えるまでは、精度を落とした位置の更新を続けてアプリを起こしておく。
            // 止めるとすぐに眠ってしまい、画面を消したときにテザリングで送れない
            beginUploadKeepAlive()
        } else {
            locThread.async {
                self.location.stopUpdatingLocation()
                self.location.allowsBackgroundLocationUpdates = false
            }
        }
        motion.stopDeviceMotionUpdates()
        altimeter.stopRelativeAltitudeUpdates()
        stopGPSWatch()
        RainFetcher.shared.stop()
        AmedasFetcher.shared.stop()
        ScenicGuide.shared.stop()
        isRecording = false
        updateIdleTimer()
        motionQueue.waitUntilAllOperationsAreFinished()
        var finishedID: String?
        io.sync {
            gpx?.close(); locationCSV?.close(); motionCSV?.close(); pressureCSV?.close()
            gpx = nil; locationCSV = nil; motionCSV = nil; pressureCSV = nil
            if var m = meta {
                m.end = Date()
                LogStore.shared.save(m)
                finishedID = m.id
                meta = nil
            }
        }
        current = nil
        coach = nil
        // 車以外は音を鳴らさない。運転評価は車と同乗だけ
        if !mode.isCar {
            lastTrip = finishedID.flatMap { LogStore.shared.load($0) }
        }
        guard mode.hasDriveEval else {
            if AppSettings.shared.autoUpload { Uploader.shared.uploadPending() }
            return
        }
        if mode.isCar, Beeper.shared.play(.stop) == nil { showNotice("記録を止めました") }
        // 運転評価を計算してから送る(evaluation.json も一緒に送り、地図ですぐ見られるようにする)
        guard let id = finishedID else {
            if AppSettings.shared.autoUpload { Uploader.shared.uploadPending() }
            return
        }
        isEvaluating = true
        LogStore.shared.evaluate(id) { [weak self] e in
            self?.isEvaluating = false
            self?.lastEvaluation = e.map { (id, $0) }
            if AppSettings.shared.autoUpload { Uploader.shared.uploadPending() }
        }
    }

    // MARK: - 送信が終わるまでアプリを起こしておく

    /// 記録を止めてから、送り終えるまで(最長この秒数)アプリを起こしておく
    static let uploadKeepAliveLimit: TimeInterval = 15 * 60
    @Published private(set) var keepingAliveForUpload = false
    private var keepAliveDeadline: DispatchWorkItem?

    private func beginUploadKeepAlive() {
        keepingAliveForUpload = true
        locThread.async {
            self.location.desiredAccuracy = kCLLocationAccuracyThreeKilometers
            self.location.distanceFilter = 500
            self.location.allowsBackgroundLocationUpdates = true
            self.location.startUpdatingLocation()
        }
        keepAliveDeadline?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.endUploadKeepAlive() }
        keepAliveDeadline = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Recorder.uploadKeepAliveLimit, execute: item)
    }

    /// 送り終えたとき(または諦めたとき)に呼ぶ
    func endUploadKeepAlive() {
        guard keepingAliveForUpload, !isRecording else { return }
        keepingAliveForUpload = false
        keepAliveDeadline?.cancel()
        keepAliveDeadline = nil
        locThread.async {
            self.location.stopUpdatingLocation()
            self.location.allowsBackgroundLocationUpdates = false
        }
        restoreRecordingAccuracy()
    }

    private func restoreRecordingAccuracy() {
        let type = mode.activityType
        locThread.async {
            self.location.desiredAccuracy = kCLLocationAccuracyBestForNavigation
            self.location.distanceFilter = kCLDistanceFilterNone
            self.location.activityType = type
        }
    }

    // MARK: - 目印と動画の同期

    /// kind: "mark"(目印)か "sync"(動画と合わせる合図。画面を光らせて音を鳴らす)
    func addMarker(_ kind: String) {
        guard isRecording else { return }
        let loc = lastLocation
        let played: Date?
        if kind == "sync" {
            played = Beeper.shared.play(.sync)
            if played == nil { showNotice("同期の合図") }
            flash = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.flash = false }
        } else {
            played = Beeper.shared.play(.mark)
            if played == nil { showNotice("目印を付けました") }
        }
        // 時刻は音が出た瞬間に合わせる(動画の音声から同期の合図を探すため)
        let marker = Marker(kind: kind, time: played ?? Date(), lat: loc?.coordinate.latitude, lon: loc?.coordinate.longitude)
        io.async {
            self.meta?.markers.append(marker)
            if let m = self.meta { LogStore.shared.save(m) }
            DispatchQueue.main.async { self.current = self.meta }
        }
    }

    // MARK: - 位置

    // 位置の通知は位置のスレッド(locThread)に届く

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        if locRecording && status == .authorizedWhenInUse {
            manager.requestAlwaysAuthorization()
        }
        DispatchQueue.main.async { self.authorization = status }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        for loc in locations { handle(loc) }
    }

    /// 位置のスレッドで呼ばれる。ファイルへの書き込みは io に並べ、画面の値だけメインスレッドに渡す
    /// (メインスレッドが固まっていても、位置は location.csv と GPX に書かれ続ける)
    private func handle(_ loc: CLLocation) {
        guard locRecording, loc.horizontalAccuracy >= 0 else { return }
        lastLocation = loc
        let t = loc.timestamp.timeIntervalSince1970
        let speed = loc.speed >= 0 ? loc.speed : nil
        let coord = loc.coordinate, acc = loc.horizontalAccuracy
        let altitude = loc.verticalAccuracy >= 0 ? loc.altitude : nil
        // GPS の速度が来ないとき(トンネルなど)は位置の動きから推定する。speed_ms は空のまま、推定値は speed_est_ms 列に書く
        let estimated = estimateSpeed(loc, speed: speed)
        motionQueue.addOperation {
            self.coach?.addLocation(t: t, lat: coord.latitude, lon: coord.longitude, speed: speed, accuracy: acc)
        }
        let line = [
            Fmt.n(t, 3), Fmt.n(loc.coordinate.latitude, 7), Fmt.n(loc.coordinate.longitude, 7),
            loc.verticalAccuracy >= 0 ? Fmt.n(loc.altitude, 2) : "",
            Fmt.n(loc.horizontalAccuracy, 1), loc.verticalAccuracy >= 0 ? Fmt.n(loc.verticalAccuracy, 1) : "",
            speed.map { Fmt.n($0, 2) } ?? "", loc.speedAccuracy >= 0 ? Fmt.n(loc.speedAccuracy, 2) : "",
            loc.course >= 0 ? Fmt.n(loc.course, 1) : "", loc.courseAccuracy >= 0 ? Fmt.n(loc.courseAccuracy, 1) : "",
            loc.floor.map { String($0.level) } ?? "",
            estimated.map { Fmt.n($0, 2) } ?? "",
        ].joined(separator: ",") + "\n"

        // 地図に送る GPX と距離には、精度の良い点だけを使う
        let good = loc.horizontalAccuracy <= 50
        var addDistance = 0.0
        if good {
            if let prev = lastGood, loc.horizontalAccuracy <= 30 { addDistance = loc.distance(from: prev) }
            if loc.horizontalAccuracy <= 30 || lastGood == nil { lastGood = loc }
        }

        io.async {
            self.locationCSV?.append(line)
            guard good else { return }
            self.gpx?.add(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude,
                          ele: loc.verticalAccuracy >= 0 ? loc.altitude : nil, time: loc.timestamp, speed: speed)
            if var m = self.meta {
                m.points += 1
                m.distanceM += addDistance
                if let s = speed { m.maxSpeedMS = max(m.maxSpeedMS, s) }
                if let a = altitude { m.maxAltitudeM = max(m.maxAltitudeM ?? a, a) }
                self.meta = m
            }
            // 落ちたときのため、30秒ごとに meta.json と書きかけのファイルを保存する
            let now = ProcessInfo.processInfo.systemUptime
            if now - self.lastMetaSave > 30, let m = self.meta {
                self.lastMetaSave = now
                self.locationCSV?.flush(); self.motionCSV?.flush(); self.pressureCSV?.flush(); self.gpx?.flush()
                LogStore.shared.save(m)
            }
        }

        DispatchQueue.main.async {
            guard self.isRecording else { return }
            self.lastFixAccuracy = acc
            if acc <= GPSStatus.usableAccuracy { self.lastUsableFix = ProcessInfo.processInfo.systemUptime }
            // 画面の値はためておき、1 秒ごとのタイマーでまとめて出す(publishUI)
            if let s = speed {
                self.pending.speed = s
                self.pending.speedEstimated = false
            } else if let e = estimated {
                self.pending.speed = e
                self.pending.speedEstimated = true
            } else {
                self.pending.speed = 0
                self.pending.speedEstimated = false
            }
            self.pending.horizontalAccuracy = acc
            self.pending.altitude = .some(altitude)
            if good {
                self.pending.track.append(loc.coordinate)
                RainFetcher.shared.note(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude, time: loc.timestamp)
                AmedasFetcher.shared.note(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude, time: loc.timestamp)
                ScenicGuide.shared.note(loc)
            }
            self.io.async { let m = self.meta; DispatchQueue.main.async { if self.isRecording { self.pending.current = m } } }
        }
    }

    // MARK: - 速度の推定

    /// GPS の速度が来ないとき(トンネルの中で iOS が位置だけを推測で動かしているときなど)は、
    /// ひとつ前の位置からの距離÷時間で速度を推定する。GPS の速度があるとき・推定できないときは nil。
    /// 推定値は画面に出し、location.csv の speed_est_ms 列にも書く(speed_ms 列は空のまま)
    private func estimateSpeed(_ loc: CLLocation, speed: Double?) -> Double? {
        defer { prevForSpeed = loc }
        if let s = speed {
            estimatedSpeed = s
            estimating = false
            return nil
        }
        // 基地局の測位(±数百m〜)に切り替わった後は、位置の差が速度にならないので推定しない
        guard let prev = prevForSpeed,
              loc.horizontalAccuracy <= GPSStatus.usableAccuracy,
              prev.horizontalAccuracy <= GPSStatus.usableAccuracy else {
            estimating = false
            return nil
        }
        let dt = loc.timestamp.timeIntervalSince(prev.timestamp)
        if dt > 10 || dt < 0 {
            estimating = false
            return nil
        }
        // 間隔が短すぎる点は距離の誤差が大きいので、直前の推定値を使う
        if dt < 0.5 { return estimating ? estimatedSpeed : nil }
        let raw = loc.distance(from: prev) / dt
        // 位置のぶれで跳ねないよう、少しならす
        estimatedSpeed = estimatedSpeed * 0.6 + raw * 0.4
        estimating = true
        return estimatedSpeed
    }

    /// ためておいた画面の値を、まとめて出す(1 秒ごとのタイマーから。メインスレッド)。
    /// アプリが裏にあるとき(画面を消した・ほかのアプリを開いた)は描かないので出さない(戻ったら次の 1 秒で出る)。
    /// 値が変わらないものは書かない(@Published は同じ値でも描き直しを起こす)
    private func publishUI() {
        guard isRecording, UIApplication.shared.applicationState != .background else { return }
        let p = pending
        pending.track = []
        pending.current = nil
        if let v = p.speed, v != speedMS { speedMS = v }
        if p.speedEstimated != speedEstimated { speedEstimated = p.speedEstimated }
        if let v = p.horizontalAccuracy, v != horizontalAccuracy { horizontalAccuracy = v }
        if let v = p.altitude, v != altitudeM { altitudeM = v }
        if let v = p.horizontalG, v != horizontalG { horizontalG = v }
        if let c = p.coach { coachState = c; pending.coach = nil }
        if !p.track.isEmpty { track.append(contentsOf: p.track) }
        if let m = p.current, m != current { current = m }
    }

    // MARK: - GPS の受信状態

    private func startGPSWatch() {
        lastUsableFix = nil
        lastFixAccuracy = -1
        gpsStatus = .searching
        gpsVibrateNow = AppSettings.shared.gpsVibrate
        gpsTimer?.invalidate()
        // 位置が来なくなったことは位置の通知では分からないので、1秒ごとに確かめる
        // (記録中は位置情報のバックグラウンド更新でアプリが起きているので、画面を消しても動く)
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, self.isRecording else { return }
            self.updateGPSStatus()
            self.publishUI()
            Watchdog.arm(mode: self.mode)
        }
        RunLoop.main.add(t, forMode: .common)
        gpsTimer = t
        Watchdog.requestPermission()
        Watchdog.arm(mode: mode, force: true)
    }

    private func stopGPSWatch() {
        gpsTimer?.invalidate()
        gpsTimer = nil
        gpsStatus = .searching
        Watchdog.disarm()
    }

    /// メインスレッドで呼ぶ
    private func updateGPSStatus() {
        guard isRecording else { return }
        let next: GPSStatus
        if let last = lastUsableFix {
            if ProcessInfo.processInfo.systemUptime - last > GPSStatus.lostAfter {
                next = .lost
            } else {
                next = lastFixAccuracy >= 0 && lastFixAccuracy <= GPSStatus.goodAccuracy ? .good : .weak
            }
        } else {
            next = .searching
        }
        guard next != gpsStatus else { return }
        let prev = gpsStatus
        gpsStatus = next
        guard gpsVibrateNow else { return }
        if next == .lost && prev.receiving {
            GPSHaptics.lost()
        } else if next.receiving && (prev == .lost || prev == .searching) {
            GPSHaptics.back()
        }
    }

    // MARK: - 加速度・回転

    private func startMotion(hz: Int, uptimeToUnix: Double) {
        guard motion.isDeviceMotionAvailable else { return }
        motion.deviceMotionUpdateInterval = 1.0 / Double(max(1, hz))
        let frame: CMAttitudeReferenceFrame =
            CMMotionManager.availableAttitudeReferenceFrames().contains(.xMagneticNorthZVertical)
            ? .xMagneticNorthZVertical : .xArbitraryCorrectedZVertical
        motion.startDeviceMotionUpdates(using: frame, to: motionQueue) { [weak self] dm, _ in
            guard let self, let dm else { return }
            let a = dm.userAcceleration, g = dm.gravity, r = dm.rotationRate, q = dm.attitude.quaternion
            let heading = frame == .xMagneticNorthZVertical && dm.heading >= 0 ? Fmt.n(dm.heading, 1) : ""
            let line = [
                Fmt.n(dm.timestamp + uptimeToUnix, 3),
                Fmt.n(a.x, 4), Fmt.n(a.y, 4), Fmt.n(a.z, 4),
                Fmt.n(g.x, 4), Fmt.n(g.y, 4), Fmt.n(g.z, 4),
                Fmt.n(r.x, 4), Fmt.n(r.y, 4), Fmt.n(r.z, 4),
                Fmt.n(q.w, 5), Fmt.n(q.x, 5), Fmt.n(q.y, 5), Fmt.n(q.z, 5), heading,
            ].joined(separator: ",") + "\n"
            self.io.async { self.motionCSV?.append(line) }
            self.coach?.addMotion(t: dm.timestamp + uptimeToUnix, a: Vec3(a.x, a.y, a.z),
                                  g: Vec3(g.x, g.y, g.z), r: Vec3(r.x, r.y, r.z))

            // 画面に出す横方向の G(重力に垂直な成分の大きさ)。車の向きへの座標合わせは第2段で行う
            let dot = a.x * g.x + a.y * g.y + a.z * g.z
            let hx = a.x - dot * g.x, hy = a.y - dot * g.y, hz = a.z - dot * g.z
            let hg = (hx * hx + hy * hy + hz * hz).squareRoot()
            // G円の点だけは 10 Hz で別に出す(LiveG。G円の部品だけが描き直されるので、画面全体は重くならない)
            if dm.timestamp - self.lastLiveGUpdate >= LiveG.interval, let cs = self.coach?.state, cs.ready {
                self.lastLiveGUpdate = dm.timestamp
                let lon = cs.lonG, lat = cs.latG
                DispatchQueue.main.async { LiveG.shared.set(lonG: lon, latG: lat) }
            }
            // 画面の横 G と点数などは、ためておいて 1 秒ごとに出す(publishUI)
            if dm.timestamp - self.lastUIUpdate > 0.5 {
                self.lastUIUpdate = dm.timestamp
                let cs = self.coach?.state
                DispatchQueue.main.async {
                    self.pending.horizontalG = hg
                    if let cs { self.pending.coach = cs }
                }
            }
        }
    }

    // MARK: - 気圧

    private func startAltimeter(uptimeToUnix: Double) {
        guard CMAltimeter.isRelativeAltitudeAvailable() else { return }
        altimeter.startRelativeAltitudeUpdates(to: motionQueue) { [weak self] data, _ in
            guard let self, let data else { return }
            let line = [
                Fmt.n(data.timestamp + uptimeToUnix, 3),
                Fmt.n(data.pressure.doubleValue * 10, 3), // kPa → hPa
                Fmt.n(data.relativeAltitude.doubleValue, 2),
            ].joined(separator: ",") + "\n"
            self.io.async { self.pressureCSV?.append(line) }
        }
    }

    static func deviceModel() -> String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}
