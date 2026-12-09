import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @ObservedObject var recording = RecordingState.shared
    @State private var testResult: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink(value: HelpIndex()) {
                        Label("使い方とヘルプ", systemImage: "questionmark.circle")
                    }
                } footer: {
                    Text("音の意味、記録・移動手段・運転評価・同乗・ナビなどの仕様をまとめています")
                }
                Section {
                    TextField("http://192.168.11.123:8080", text: $settings.serverURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("既定(自宅のMiniPC)に戻す") { settings.serverURL = AppSettings.defaultServer }
                    Button("つながるか確かめる") { Task { await test() } }
                    if let testResult { Text(testResult).font(.footnote) }
                } header: {
                    Text("送り先(地図サーバー)")
                } footer: {
                    Text("外出先からは、Tailscale をつないで MiniPC の Tailscale のアドレス(http://100.x.x.x:8080 など)を入れてください。")
                }
                Section {
                    Toggle("音を鳴らさない(画面で知らせる)", isOn: $settings.soundOff)
                    Toggle("急な操作を音で知らせる", isOn: $settings.coachSound)
                        .disabled(settings.soundOff)
                } header: {
                    Text("記録中のサポート")
                } footer: {
                    Text("急ブレーキは下がる音、急加速は上がる音、急ハンドルは短く2回、そのほかの急な操作は短く1回、止まり際のカックンは低い音。音は DJI Mic にも入ります。「音を鳴らさない」にすると、記録開始・停止の同期の合図も含めて音を出さず、画面の上に文字で出します(動画との時刻合わせは DriveLog のジャイロの波形合わせで行えます)。")
                }
                Section {
                    Picker("ダブルタップして上下", selection: $settings.oneFingerZoomDownIn) {
                        Text("下で拡大(Google マップ)").tag(true)
                        Text("上で拡大(Apple の標準)").tag(false)
                    }
                } header: {
                    Text("地図")
                } footer: {
                    Text("地図をダブルタップして指を離さずに上下に動かしたときの、拡大縮小の向き")
                }
                Section {
                    Toggle("GPS が切れた・戻ったらバイブ", isOn: $settings.gpsVibrate)
                        // 記録中にここを変えたら、今の記録にもそのまま効かせる
                        .onChange(of: settings.gpsVibrate) { on in
                            if recording.isRecording { Recorder.shared.gpsVibrateNow = on }
                        }
                } header: {
                    Text("GPS の受信状態")
                } footer: {
                    Text("記録中は地図の右上に GPS のランプ(緑=良好 ±20m 以内・黄=弱い ±50m 以内・赤=切断・灰=測位中)を出します。使える位置が\(Int(GPSStatus.lostAfter))秒来ないと切断とみなし2回振動、戻ったら(最初に測位できたときも)1回振動します。車・電車・飛行機のどれでも動きます。ここは記録を始めるときの値で、記録中はランプの左のボタンでその記録だけ切り替えられます。")
                }
                Section {
                    Toggle("記録中に雨雲レーダーとアメダスを取る", isOn: $settings.rainRadar)
                        .disabled(recording.isRecording)
                } header: {
                    Text("雨")
                } footer: {
                    Text("記録中、ネットにつながっていれば(テザリングなど)、気象庁の雨雲レーダーを5分ごとに取って保管し、いまいる場所の雨の強さとこの先30分の予測を記録画面に出します。あわせて最寄りのアメダス観測所の実測(10分ごとの雨量・気温・風)も取って出します。保管したデータは走行ログと一緒に送り、動画の雨雲レーダーに使います。通信量は1時間で1MB ほどです。つながっていない間のぶんは、つながったときに3時間前までさかのぼって取ります。飛行機の記録では取りません。")
                }
                Section {
                    Toggle("車窓から見える山・名所を案内する", isOn: $settings.scenicGuide)
                        .disabled(recording.isRecording)
                    Toggle("声でも知らせる", isOn: $settings.scenicVoice)
                        .disabled(!settings.scenicGuide)
                    Toggle("城・寺社・塔・ダム・湖なども", isOn: $settings.scenicBuildings)
                        .disabled(!settings.scenicGuide)
                } header: {
                    Text("車窓スポット")
                } footer: {
                    Text("記録中(飛行機以外)、進行方向から見て「右前方 2時の方向に 常念岳、25キロ先」のように、見えるはずの山や名所を画面と声で知らせます。国土地理院の標高データで間に山がないかを調べ、地球の丸みも入れて計算します。木・建物・防音壁・トンネルは計算に入らないので、実際には見えないこともあります。山は OpenStreetMap の名前と標高があるもの(Wikipedia のある山・1500m 以上など)、建物は城・Wikipedia のある寺社などです。データはネットにつながっているときに周りの分を取って保管し、一度取った場所は通信なしでも使えます(初めての場所では1回 数MB)。見えたものは走行フォルダの scenic.jsonl に残します。")
                }
                Section {
                    Text("記録中にアプリが裏で終了すると、\(Int(Watchdog.delay))秒ほどで通知が届きます。初めて記録するときに通知を許可してください")
                        .font(.footnote).foregroundStyle(.secondary)
                } header: {
                    Text("アプリが止まったとき")
                }
                Section {
                    Picker("加速度などの頻度", selection: $settings.motionHz) {
                        Text("25 Hz").tag(25)
                        Text("50 Hz").tag(50)
                        Text("100 Hz").tag(100)
                    }
                    .disabled(recording.isRecording)
                    Toggle("走行が終わったら自動で送る", isOn: $settings.autoUpload)
                    Toggle("自動で送るのは Wi-Fi のときだけ", isOn: $settings.uploadWifiOnly)
                    Toggle("記録中は画面を消さない", isOn: $settings.keepScreenOn)
                } header: {
                    Text("記録")
                } footer: {
                    Text("Wi-Fi のときだけにすると、SIM のモバイル通信では自動で送りません(テザリングは Wi-Fi 扱いで送ります)。ログ画面の「未送信のログを送る」はモバイル通信でも送ります。")
                }
                Section("このアプリについて") {
                    LabeledContent("バージョン", value: AppInfo.version)
                    if let commit = AppInfo.commit {
                        LabeledContent("コミット", value: commit)
                    }
                    if let pr = AppInfo.pullRequest {
                        LabeledContent("プルリクエスト", value: pr)
                    }
                }
            }
            .navigationTitle("設定")
            .helpDestinations()
        }
    }

    private func test() async {
        guard let base = settings.baseURL else { testResult = "アドレスが正しくありません"; return }
        do {
            let (_, response) = try await URLSession.shared.data(from: base.appendingPathComponent("api/inbox"))
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            testResult = code == 200 ? "つながりました" : "応答がおかしいです(HTTP \(code))"
        } catch {
            testResult = "つながりません: \(error.localizedDescription)"
        }
    }
}

/// アプリのバージョン。ビルド番号は CI の実行番号(GitHub Actions の Run 番号)、コミットとプルリクエストの番号は CI がビルドしたもの
enum AppInfo {
    private static var info: [String: Any] { Bundle.main.infoDictionary ?? [:] }

    static var version: String {
        let v = info["CFBundleShortVersionString"] as? String ?? "?"
        let b = info["CFBundleVersion"] as? String ?? "?"
        return "\(v)(ビルド \(b))"
    }

    static var commit: String? {
        guard let c = info["GitCommit"] as? String, !c.isEmpty else { return nil }
        return c
    }

    /// ビルドのもとになったプルリクエスト。main のビルドは最後にマージしたもの、
    /// プルリクエストのビルドはそのプルリクエスト(まだマージしていないので、そう書く)
    static var pullRequest: String? {
        guard let n = info["GitPR"] as? String, !n.isEmpty else { return nil }
        return (info["GitEvent"] as? String) == "pull_request" ? "#\(n)(マージ前)" : "#\(n)"
    }
}
