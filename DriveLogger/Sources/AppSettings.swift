import Foundation

/// 設定(送り先など)。UserDefaults に保存する
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    static let defaultServer = "http://192.168.11.123:8080"

    @Published var serverURL: String {
        didSet { UserDefaults.standard.set(serverURL, forKey: "serverURL") }
    }
    /// 加速度などを記録する頻度(Hz)
    @Published var motionHz: Int {
        didSet { UserDefaults.standard.set(motionHz, forKey: "motionHz") }
    }
    /// 走行が終わったら自動で送る
    @Published var autoUpload: Bool {
        didSet { UserDefaults.standard.set(autoUpload, forKey: "autoUpload") }
    }

    /// 記録中は画面を自動で消さない(画面を消しても記録は続くが、念のため)
    @Published var keepScreenOn: Bool {
        didSet {
            UserDefaults.standard.set(keepScreenOn, forKey: "keepScreenOn")
            Recorder.shared.updateIdleTimer()
        }
    }

    /// 記録画面の地図の種類
    @Published var mapStyle: MapStyle {
        didSet { UserDefaults.standard.set(mapStyle.rawValue, forKey: "mapStyle") }
    }
    /// 地図の追尾で進行方向を上にする(false なら北が上)
    @Published var mapHeadingUp: Bool {
        didSet { UserDefaults.standard.set(mapHeadingUp, forKey: "mapHeadingUp") }
    }
    /// 記録中、急な操作を音で知らせる
    @Published var coachSound: Bool {
        didSet { UserDefaults.standard.set(coachSound, forKey: "coachSound") }
    }

    /// 次に記録する移動手段(前回選んだものを覚えておく)
    @Published var travelMode: TravelMode {
        didSet { UserDefaults.standard.set(travelMode.rawValue, forKey: "travelMode") }
    }

    /// ナビの声の大きさ(0.1〜1。iPhone の音量に対する割合。音楽と同じ音量を使うので、声だけ小さくできる)
    @Published var naviVolume: Double {
        didSet { UserDefaults.standard.set(naviVolume, forKey: "naviVolume") }
    }
    /// ナビが話すあいだ、音楽を小さくする
    @Published var naviDuck: Bool {
        didSet { UserDefaults.standard.set(naviDuck, forKey: "naviDuck") }
    }

    /// 記録中、GPS が切れたとき・戻ったときにバイブで知らせる
    @Published var gpsVibrate: Bool {
        didSet { UserDefaults.standard.set(gpsVibrate, forKey: "gpsVibrate") }
    }

    /// モバイル通信(SIM)のときは自動で送らない(Wi-Fi・テザリングのときだけ送る)
    @Published var uploadWifiOnly: Bool {
        didSet {
            UserDefaults.standard.set(uploadWifiOnly, forKey: "uploadWifiOnly")
            Uploader.shared.networkPolicyChanged()
        }
    }

    /// 記録中、ネットにつながっていれば気象庁の雨雲レーダー(5分ごと)とアメダスの実測(10分ごと)を取る
    @Published var rainRadar: Bool {
        didSet { UserDefaults.standard.set(rainRadar, forKey: "rainRadar") }
    }

    /// 音を一切鳴らさず、画面の表示だけで知らせる(同期・目印・停止・急な操作)
    @Published var soundOff: Bool {
        didSet { UserDefaults.standard.set(soundOff, forKey: "soundOff") }
    }

    /// 地図をダブルタップして上下に動かす拡大縮小で、下に動かすと拡大する(Google マップと同じ向き)。
    /// false なら Apple の地図の標準のまま
    @Published var oneFingerZoomDownIn: Bool {
        didSet { UserDefaults.standard.set(oneFingerZoomDownIn, forKey: "oneFingerZoomDownIn") }
    }

    /// 記録中、車窓から見える山・名所を案内する(ScenicGuide)
    @Published var scenicGuide: Bool {
        didSet { UserDefaults.standard.set(scenicGuide, forKey: "scenicGuide") }
    }
    /// 車窓の案内を声でも知らせる
    @Published var scenicVoice: Bool {
        didSet { UserDefaults.standard.set(scenicVoice, forKey: "scenicVoice") }
    }
    /// 山だけでなく、城・寺社・塔・ダム・湖なども案内する
    @Published var scenicBuildings: Bool {
        didSet { UserDefaults.standard.set(scenicBuildings, forKey: "scenicBuildings") }
    }

    private init() {
        let d = UserDefaults.standard
        scenicGuide = d.object(forKey: "scenicGuide") as? Bool ?? true
        scenicVoice = d.object(forKey: "scenicVoice") as? Bool ?? true
        scenicBuildings = d.object(forKey: "scenicBuildings") as? Bool ?? true
        oneFingerZoomDownIn = d.object(forKey: "oneFingerZoomDownIn") as? Bool ?? true
        soundOff = d.bool(forKey: "soundOff")
        rainRadar = d.object(forKey: "rainRadar") as? Bool ?? true
        uploadWifiOnly = d.object(forKey: "uploadWifiOnly") as? Bool ?? true
        gpsVibrate = d.object(forKey: "gpsVibrate") as? Bool ?? true
        naviVolume = min(1, max(0.1, d.object(forKey: "naviVolume") as? Double ?? 1))
        naviDuck = d.object(forKey: "naviDuck") as? Bool ?? true
        travelMode = d.string(forKey: "travelMode").flatMap(TravelMode.init(rawValue:)) ?? .car
        mapStyle = d.string(forKey: "mapStyle").flatMap(MapStyle.init(rawValue:)) ?? .appleStandard
        mapHeadingUp = d.bool(forKey: "mapHeadingUp")
        coachSound = d.object(forKey: "coachSound") as? Bool ?? true
        serverURL = d.string(forKey: "serverURL") ?? AppSettings.defaultServer
        motionHz = d.object(forKey: "motionHz") as? Int ?? 50
        autoUpload = d.object(forKey: "autoUpload") as? Bool ?? true
        keepScreenOn = d.object(forKey: "keepScreenOn") as? Bool ?? true
    }

    /// 末尾の / を除いた送り先
    var baseURL: URL? {
        var s = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        return URL(string: s)
    }
}
