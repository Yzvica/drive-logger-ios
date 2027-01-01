import SwiftUI

// アプリ内のヘルプ(使い方と仕様)。設定の「使い方とヘルプ」から開く。
// しきい値などの数字は、できるだけコードの定数(DriveEval・SegmentEval・GPSStatus など)から読んで出す。
// 判定の数字を変えたらヘルプも自動で変わるが、文章で説明している手順を変えたときは、ここも直すこと

/// ヘルプの項目
enum HelpTopic: String, CaseIterable, Identifiable, Hashable {
    case overview, sounds, record, modes, coach, eval, segments, ride, logs, upload, navi, scenic, info, trouble

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "画面の構成"
        case .sounds: return "音・バイブ・通知の意味"
        case .record: return "記録のしかた"
        case .modes: return "移動手段のちがい"
        case .coach: return "記録中のサポート(G円・直近5分)"
        case .eval: return "運転評価(5項目)のしくみ"
        case .segments: return "カーブ・停止・発進ごとの採点"
        case .ride: return "同乗モード(固定・手持ち)"
        case .logs: return "ログ・振り返り・記録を分ける"
        case .upload: return "地図サーバーへの送信"
        case .navi: return "ナビ(音声案内)"
        case .scenic: return "車窓スポット案内"
        case .info: return "情報タブ(雨雲・アメダス)"
        case .trouble: return "困ったとき"
        }
    }

    var systemImage: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .sounds: return "speaker.wave.2"
        case .record: return "record.circle"
        case .modes: return "car"
        case .coach: return "scope"
        case .eval: return "star"
        case .segments: return "point.topleft.down.curvedto.point.bottomright.up"
        case .ride: return "bus"
        case .logs: return "list.bullet"
        case .upload: return "arrow.up.circle"
        case .navi: return "arrow.triangle.turn.up.right.diamond"
        case .scenic: return "binoculars"
        case .info: return "cloud.sun"
        case .trouble: return "questionmark.circle"
        }
    }

    /// 検索に使う言葉(題名に出てこないもの)
    var keywords: String {
        switch self {
        case .overview: return "タブ 記録 ログ ナビ 情報 設定"
        case .sounds: return "音 合図 同期 目印 停止 急ブレーキ 急加速 急ハンドル カックン 躍度 バイブ 振動 GPS 通知 消音 DJI Mic 音を鳴らさない"
        case .record: return "記録開始 停止 目印 同期 推定 速度 GPS ランプ 地図 追尾 拡大 ダブルタップ 雨 記録の前に 常に許可"
        case .modes: return "車 同乗 電車 飛行機 その他 trips 国道 制覇 加速度 頻度"
        case .coach: return "G 向き合わせ 直近5分 点数 急な操作 回数 区間"
        case .eval: return "酔いやすさ 躍度 急な操作 止まり際 カーブのつなぎ 点数 しきい値 G 重み"
        case .segments: return "カーブ 右折 左折 停止 発進 小ささ ゆっくり 一筆 減速の強さ 踏み始め 加速の強さ ◎ ○ △ ×"
        case .ride: return "バス タクシー 手持ち ポケット 固定 参考値 姿勢"
        case .logs: return "移動手段を直す 分ける はさみ 再生 リプレイ グラフ 削除 天気 ファイル 共有 トンネル"
        case .upload: return "自動 Wi-Fi テザリング モバイル 未送信 MiniPC Tailscale Google ドライブ _drivelog"
        case .navi: return "コース 受け取る 案内 声 音量 音楽を小さく 外れた 逆 戻りました 到着 道なり Apple 経路 一般道 トンネル CarPlay カーブ 半径 目安 速さ 山道"
        case .scenic: return "車窓 山 名所 城 寺 神社 塔 ダム 湖 左 右 何時 見える 標高 見通し 電車 scenic"
        case .info: return "雨雲レーダー ナウキャスト アメダス 気温 風 予測"
        case .trouble: return "止まる 落ちた 通知 位置情報 常に 送れない GPS 精度 評価できない"
        }
    }
}

/// ヘルプの目次へ行くための値(設定の NavigationStack で navigationDestination に使う)
struct HelpIndex: Hashable {}

extension View {
    /// ヘルプの目次と項目のページへ行けるようにする(設定の画面に付ける)
    func helpDestinations() -> some View {
        navigationDestination(for: HelpIndex.self) { _ in HelpView() }
            .navigationDestination(for: HelpTopic.self) { HelpPage(topic: $0) }
    }
}

/// ヘルプの目次
struct HelpView: View {
    @State private var query = ""

    var body: some View {
        List {
            if query.isEmpty {
                Section {
                    Text("このアプリでできることと、音・数字・判定のしかたをまとめています。数字(しきい値)は、いま入っているアプリの判定に使っている値をそのまま出しています。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section {
                ForEach(topics) { t in
                    NavigationLink(value: t) {
                        Label(t.title, systemImage: t.systemImage)
                    }
                }
            }
        }
        .navigationTitle("使い方とヘルプ")
        .searchable(text: $query, prompt: "音・評価・ナビなどで探す")
        .overlay { if topics.isEmpty { Text("見つかりません").foregroundStyle(.secondary) } }
    }

    private var topics: [HelpTopic] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return HelpTopic.allCases }
        return HelpTopic.allCases.filter { $0.title.localizedCaseInsensitiveContains(q) || $0.keywords.localizedCaseInsensitiveContains(q) }
    }
}

/// 項目 1 つのページ
struct HelpPage: View {
    let topic: HelpTopic

    var body: some View {
        List {
            switch topic {
            case .overview: HelpOverview()
            case .sounds: HelpSounds()
            case .record: HelpRecord()
            case .modes: HelpModes()
            case .coach: HelpCoach()
            case .eval: HelpEval()
            case .segments: HelpSegments()
            case .ride: HelpRide()
            case .logs: HelpLogs()
            case .upload: HelpUpload()
            case .navi: HelpNavi()
            case .scenic: HelpScenic()
            case .info: HelpInfo()
            case .trouble: HelpTrouble()
            }
        }
        .navigationTitle(topic.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 部品

/// 数字の書き方
private enum HF {
    static func n(_ v: Double, _ digits: Int = 2) -> String {
        // 0.30 → 0.3、4.0 → 4 のように、余計な 0 を付けない
        var s = String(format: "%.\(digits)f", v)
        if s.contains(".") {
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
        }
        return s
    }
    static func kmh(_ ms: Double) -> String { n(ms * 3.6, 0) }
    static func pct(_ r: Double) -> String { n(r * 100, 0) + "%" }
}

/// 箇条書きの 1 行
private struct HelpBullet: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("・")
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
    }
}

/// 見出しと説明の 2 段
private struct HelpItem: View {
    let title: String
    let text: String
    var systemImage: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let systemImage {
                Label(title, systemImage: systemImage).font(.subheadline.bold())
            } else {
                Text(title).font(.subheadline.bold())
            }
            Text(text).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
    }
}

/// 音の行(題名・聞こえ方・いつ鳴るか・試しに鳴らすボタン)
private struct SoundRow: View {
    let title: String
    let sound: String
    let when: String
    let kind: Beeper.Kind
    @ObservedObject private var recording = RecordingState.shared
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.bold())
                Text(sound).font(.subheadline)
                Text(when).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button {
                Beeper.shared.playLater(kind)
            } label: {
                Image(systemName: "play.circle.fill").font(.title)
            }
            .buttonStyle(.borderless)
            // 記録中に鳴らすと動画の音に入り、同期の合図や急な操作と間違えるので止めておく
            .disabled(recording.isRecording || settings.soundOff)
            .accessibilityLabel("\(title)の音を試しに鳴らす")
        }
        .padding(.vertical, 2)
    }
}

/// ナビの声の例(押すと読み上げる)
private struct VoiceRow: View {
    let text: String
    let when: String
    @ObservedObject private var navi = Navigator.shared

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("「\(text)」").font(.subheadline.bold())
                Text(when).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button {
                navi.sayPreview(text)
            } label: {
                Image(systemName: "play.circle.fill").font(.title)
            }
            .buttonStyle(.borderless)
            .disabled(navi.active)
            .accessibilityLabel("「\(text)」を試しに聞く")
        }
        .padding(.vertical, 2)
    }
}

// MARK: - 画面の構成

private struct HelpOverview: View {
    var body: some View {
        Section {
            HelpItem(title: "記録", text: "走行を記録する画面。速度・距離・時間・GPS の精度と地図を出します。下で移動手段を選んで「記録開始」を押します。", systemImage: "record.circle")
            HelpItem(title: "ログ", text: "記録した走行の一覧。未送信のログを送る、移動手段を直す、地図とグラフで振り返る、記録を分ける、ができます。", systemImage: "list.bullet")
            HelpItem(title: "ナビ", text: "地図(MiniPC)の「ナビ・コース」で作ったコースを受け取り、声で案内します。", systemImage: "arrow.triangle.turn.up.right.diamond")
            HelpItem(title: "情報", text: "いまいる場所の雨雲レーダー(この先60分の予測)と、最寄りのアメダスの実測を出します。記録していなくても見られます。", systemImage: "cloud.sun")
            HelpItem(title: "設定", text: "送り先(地図サーバー)、音、GPS のバイブ、雨雲レーダー、記録の頻度や自動送信などを変えます。このヘルプもここから開きます。", systemImage: "gearshape")
        } header: {
            Text("下のタブ")
        }
        Section {
            HelpBullet("位置・加速度・回転・気圧を記録し、終わったら自宅の MiniPC(地図サーバー)へ送ります。")
            HelpBullet("車の記録は国道制覇マップに入り、どの国道を走ったかが判定されます。")
            HelpBullet("車と同乗の記録は運転評価(酔いにくい運転かどうか)を出します。")
            HelpBullet("生データは MiniPC 経由で Google ドライブの _drivelog に置かれ、車載動画のメーター(DriveLog)などに使います。")
        } header: {
            Text("このアプリでやること")
        }
    }
}

// MARK: - 音

private struct HelpSounds: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var recording = RecordingState.shared

    var body: some View {
        Section {
            if settings.soundOff {
                Label("いまは「音を鳴らさない」がオンなので、試しに鳴らせません(設定 → 記録中のサポート)", systemImage: "speaker.slash")
                    .font(.footnote).foregroundStyle(.orange)
            } else if recording.isRecording {
                Label("記録中は試しに鳴らせません(動画の音に入ってしまうため)", systemImage: "record.circle")
                    .font(.footnote).foregroundStyle(.orange)
            } else {
                Text("▶ を押すと、その音を鳴らします。音は車の記録のときだけ鳴ります(同乗・電車・飛行機・その他では鳴りません)。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        Section {
            SoundRow(title: "同期の合図", sound: "高い音(2000Hz)が「ピッ・ピッ・ピッ」と3回+画面が白く光る",
                     when: "記録開始のとき・停止の直前に自動で1回ずつ。記録中に「同期」ボタンを押したときも。動画(DJI)の音声と光から、ログと時刻を合わせるための合図です。",
                     kind: .sync)
            SoundRow(title: "目印", sound: "やや高い音(1500Hz)が短く1回",
                     when: "記録中に「目印」ボタンを押したとき。押した時刻と場所がログに残ります。",
                     kind: .mark)
            SoundRow(title: "記録を止めた", sound: "低めの音が2回、下がる(800Hz→600Hz)",
                     when: "停止を確かめて止めたとき(同期の合図のあと)。",
                     kind: .stop)
        } header: {
            Text("合図の音")
        }
        Section {
            SoundRow(title: CoachEvent.brake.rawValue, sound: "2音が下がる(700Hz→480Hz)",
                     when: "減速の G が \(HF.n(DriveEval.harshG))G を超えたとき。", kind: .coach(.brake))
            SoundRow(title: CoachEvent.accel.rawValue, sound: "2音が上がる(480Hz→760Hz)",
                     when: "加速の G が \(HF.n(DriveEval.harshG))G を超えたとき。", kind: .coach(.accel))
            SoundRow(title: CoachEvent.steer.rawValue, sound: "同じ高さ(900Hz)で短く2回",
                     when: "横の G が \(HF.n(DriveEval.harshG))G を超えたとき。", kind: .coach(.steer))
            SoundRow(title: CoachEvent.jerk.rawValue, sound: "中くらいの音(600Hz)が短く1回",
                     when: "G は \(HF.n(DriveEval.harshG))G 未満でも、G の変わり方(躍度)が \(HF.n(DriveEval.harshJerk)) m/s³ を超え、G も \(HF.n(DriveEval.harshJerkG))G を超えたとき(\(HF.n(DriveEval.movingKmh, 0))km/h より速いときだけ)。まとまりが終わってから鳴ります。",
                     kind: .coach(.jerk))
            SoundRow(title: CoachEvent.stopJerk.rawValue, sound: "低い音(380Hz)が1回",
                     when: "止まった瞬間(\(HF.n(DriveEval.stopMaxKmh, 0))km/h を切ったとき)の直前2秒に、前後の躍度が \(HF.n(DriveEval.stopEventJerk)) m/s³ を超えていたとき。止まり際の「カックン」です。",
                     kind: .coach(.stopJerk))
        } header: {
            Text("急な操作の音(記録中のサポート)")
        } footer: {
            Text("設定の「急な操作を音で知らせる」でオン・オフできます。車の向きが分かるまで(走りだして1〜2分)は鳴りません。\(HF.n(DriveEval.harshMergeS, 0))秒以内に続いたものは1回にまとめ、2秒以内には続けて鳴らしません(回数は数えます)。同期の合図(2000Hz)と取り違えないよう、急な操作の音はどれも 1000Hz 以下にしています。")
        }
        Section {
            HelpBullet("横の消音スイッチがオンでも鳴ります。音楽などほかのアプリの音は止めずに重ねて鳴ります。")
            HelpBullet("ほかのアプリを開いていても、画面を消していても鳴ります。")
            HelpBullet("DJI Mic にも音が入るので、動画のあとで場面を探すのにも使えます。")
            HelpBullet("設定の「音を鳴らさない」をオンにすると、同期・目印・停止・急な操作の音をすべて止め、代わりに画面の上にオレンジの文字(「同期の合図」「目印を付けました」「記録を止めました」「急ブレーキ」など)を2.5秒出します。動画との時刻合わせは、DriveLog のジャイロの波形合わせで行えます。")
        } header: {
            Text("音の鳴り方")
        }
        Section {
            HelpItem(title: "GPS が切れた: 2回振動", text: "使える位置(±\(HF.n(GPSStatus.usableAccuracy, 0))m 以内)が \(HF.n(GPSStatus.lostAfter, 0)) 秒来ないと切断とみなします。")
            HelpItem(title: "GPS が戻った・最初に測位できた: 1回振動", text: "車・同乗・電車・飛行機・その他のどれでも動きます。消音モードでも振動します。")
            HelpItem(title: "切り替え", text: "設定の「GPS が切れた・戻ったらバイブ」が記録を始めるときの値です。記録中は地図の右下、GPS ランプの左のボタンでその記録だけ切り替えられます(オンにすると1回振動します)。")
        } header: {
            Text("バイブ(GPS)")
        }
        Section {
            HelpItem(title: "「○○の記録が止まっています」", text: "記録中にアプリが裏で終了したり iOS に止められたりすると、\(HF.n(Watchdog.delay, 0))秒ほどで通知が届きます。アプリを開いて記録し直してください(それまでのログは残っています)。停止ボタンで止めたときは届きません。")
        } header: {
            Text("通知")
        }
        Section {
            Text("ナビの声については「ナビ(音声案内)」のページにまとめています。声は合図の音と別で、ナビの音量の設定に従います。")
                .font(.subheadline).foregroundStyle(.secondary)
            NavigationLink(value: HelpTopic.navi) { Label("ナビ(音声案内)", systemImage: HelpTopic.navi.systemImage) }
        } header: {
            Text("ナビの声")
        }
    }
}

// MARK: - 記録

private struct HelpRecord: View {
    var body: some View {
        Section {
            HelpBullet("下で移動手段(車・同乗・電車・飛行機・その他)を選び、「記録開始」を押します。選んだ手段は次回も覚えています。")
            HelpBullet("車のときは、DJI の録画を先に始めてから「記録開始」を押すと、開始の同期の合図が動画に入ります。")
            HelpBullet("空が見える所で、GPS 精度が ±10m 前後になってから発進すると確実です。")
            HelpBullet("画面を消しても、ほかのアプリを開いても記録は続きます。そのためには位置情報を「常に」許可してください(許可されていないと画面にオレンジの文字が出ます)。")
            HelpBullet("設定の「記録中は画面を消さない」がオンなら、記録中は画面が自動で消えません。")
        } header: {
            Text("始める")
        }
        Section {
            HelpBullet("「停止」を押すと確かめる画面が出ます。車のときは止める直前に同期の合図(光と音)を出すので、DJI の録画はそのあとで止めてください。")
            HelpBullet("停止は走り終えてから押してください。途中で押すと走行が2つに分かれます(あとから分けることはできますが、つなぐことはできません)。")
            HelpBullet("止めると、車・同乗なら運転評価を計算して画面に出します。そのあと設定に従って地図サーバーへ送ります。")
        } header: {
            Text("止める")
        }
        Section {
            HelpItem(title: "速度", text: "GPS の速度(km/h)。トンネルなどで GPS の速度が来ないときは、位置の動きから推定し、灰色の数字と「推定」の文字で出します。")
            HelpItem(title: "距離・時間", text: "この記録で走った距離と経過時間。")
            HelpItem(title: "横G(車)/ 高度(車以外)", text: "車のときは横向きの G、それ以外は GPS の高度を出します。")
            HelpItem(title: "GPS精度", text: "位置の誤差の目安(±m)。小さいほど正確です。")
            HelpItem(title: "目印・同期ボタン(車の記録中)", text: "「目印」は気になった場所に印を付けます(短い音)。「同期」は動画と合わせる合図をもう一度出します(光と3回の音)。どちらもログの詳細に時刻が残ります。")
        } header: {
            Text("記録画面の数字とボタン")
        }
        Section {
            HelpItem(title: "GPS ランプ(記録中・地図の右下)", text: "緑=良好(±\(HF.n(GPSStatus.goodAccuracy, 0))m 以内)、黄=弱い(±\(HF.n(GPSStatus.usableAccuracy, 0))m 以内)、赤=切断(使える位置が \(HF.n(GPSStatus.lostAfter, 0)) 秒来ない)、灰=測位中(まだ一度も測れていない)。左のボタンは GPS のバイブの切り替えです。")
            HelpItem(title: "地図の種類(左上)", text: "Apple 標準・Apple 航空写真・地理院 標準・地理院 淡色・地理院 写真から選べます。")
            HelpItem(title: "追尾ボタン(右上)", text: "押すたびに「追わない → 北が上で追う → 進む向きが上で追う」と切り替わります。指で地図を動かすと追うのをやめます。")
            HelpItem(title: "片手で拡大縮小", text: "地図をダブルタップして、指を離さずに上下に動かすと拡大縮小します。向きは設定の「地図」で選べます(既定は下で拡大=Google マップと同じ)。")
        } header: {
            Text("地図")
        }
        Section {
            HelpItem(title: "雨(記録中)", text: "設定の「記録中に雨雲レーダーとアメダスを取る」がオンで、ネットにつながっていれば(テザリングなど)、気象庁の雨雲レーダーを5分ごとに取り、いまいる場所の雨の強さとこの先30分の予測を出します。最寄りのアメダスの実測(10分ごとの雨量・気温・風)も出します。取ったデータはログと一緒に送り、動画の雨雲レーダーに使います。通信量は1時間で1MB ほど。つながっていなかった間のぶんは、つながったときに3時間前までさかのぼって取ります。飛行機では取りません。")
            HelpItem(title: "記録の前に", text: "止めているときに出る、忘れやすいことのチェックリストです。移動手段ごとに中身が変わります。開け閉めは覚えています。")
            HelpItem(title: "送り終えるまで起動したまま", text: "自動で送る設定のときは、止めたあと送り終えるまで(最長\(HF.n(Recorder.uploadKeepAliveLimit / 60, 0))分)、精度を落とした位置の更新でアプリを起こしておきます。画面を消してもテザリングで送れるようにするためです。")
        } header: {
            Text("そのほかの表示")
        }
    }
}

// MARK: - 移動手段

private struct HelpModes: View {
    var body: some View {
        Section {
            ForEach(TravelMode.allCases) { m in
                VStack(alignment: .leading, spacing: 4) {
                    Label(m.title, systemImage: m.systemImage).font(.subheadline.bold())
                    Text(lines(m).joined(separator: "\n")).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text("手段ごとのちがい")
        }
        Section {
            HelpBullet("車の記録だけが国道制覇マップに入ります(GPX を地図サーバーの /api/inbox に送り、国道の判定をします)。")
            HelpBullet("車以外は地図に入れず、生データだけを Google ドライブの _drivelog\\trips に送ります。")
            HelpBullet("移動手段を間違えたら、ログの詳細で選び直せます。車にすると国道の制覇に入り、車以外にすると制覇から外れます(次に送るときに地図サーバーにも伝えます)。")
            HelpBullet("途中で手段が変わった(バスを降りて歩いた など)ときは、振り返りの画面で記録を2つに分け、それぞれの手段を選べます。")
        } header: {
            Text("地図との関係")
        }
    }

    private func lines(_ m: TravelMode) -> [String] {
        var l: [String] = []
        l.append(m.isCar ? "地図(国道の判定): 入れる" : "地図(国道の判定): 入れない(_drivelog\\trips に送る)")
        l.append(m.hasDriveEval ? (m.allowsHandheldEval ? "運転評価: する(固定でも手持ちでも。手持ちは参考値)" : "運転評価: する") : "運転評価: しない")
        l.append(m.isCar ? "音: 鳴らす(同期・目印・停止・急な操作)" : "音: 鳴らさない")
        l.append(m.isCar ? "記録中のサポート(G円・直近5分): 出す" : "記録中のサポート: 出さない")
        l.append(m.hasDriveEval ? "加速度などの頻度: 設定の値(25/50/100Hz)" : "加速度などの頻度: \(TravelMode.tripMotionHz)Hz(長い移動でファイルと電池を節約)")
        if m == .plane { l.append("雨雲レーダー: 取らない。機内モードでも GPS は使えますが、窓際でないとほとんど測位できません") }
        if m == .ride { l.append("バス・タクシー・人の運転する車など、自分が運転していない車に使います") }
        if m == .other { l.append("徒歩・自転車・船など、ほかのどれでもない移動に使います") }
        return l
    }
}

// MARK: - 記録中のサポート

private struct HelpCoach: View {
    var body: some View {
        Section {
            HelpBullet("車の記録中だけ、記録画面に G円・直近5分の点数・急な操作の回数を出します。G円は速度の左に並べ、スクロールしなくても両方見えるようにしています。G円の点は 1 秒に 10 回動きます(点数や回数は 1 秒ごと)。")
            HelpBullet("最初は「車の向きを合わせています」と出ます。iPhone がどちらを向いて付いているかを、GPS の速度の変化と加速度を比べて決めます(GPS の組を \(LiveCoach.axesSamples) 個集め、よく合ったら完了)。ふつうに走りだせば1〜2分で合います。止まっている間の値は使わないので、記録を始めてから何分止まっていても、走りだしてからの加速・減速で合わせます。止まっている間に iPhone を置き直していても、走りだす時の向きで合わせ直します。")
            HelpBullet("向きが分かるまでは、G の点も点数も出さず、急な操作の音も鳴りません。")
            HelpBullet("走っている途中で iPhone を付け直した(重力の向きが \(HF.n(LiveCoach.remountDeg, 0))° より変わった)ときは、向き合わせをやり直します。")
        } header: {
            Text("向き合わせ")
        }
        Section {
            HelpItem(title: "点の位置", text: "上が減速、下が加速、左右は体が押される向き(左に曲がると点は右へ)。円の外側の端が \(HF.n(GDot.fullG))G です。")
            HelpItem(title: "円", text: "内側の緑の円が \(HF.n(DriveEval.curveG))G、オレンジの円が急な操作の境目(\(HF.n(DriveEval.harshG))G)です。")
            HelpItem(title: "点の色", text: "緑=\(HF.n(DriveEval.curveG))G 未満、黄=\(HF.n(DriveEval.curveG))〜\(HF.n(DriveEval.harshG))G、赤=\(HF.n(DriveEval.harshG))G 以上。")
        } header: {
            Text("G円")
        }
        Section {
            HelpItem(title: "直近5分の点数", text: "直近 \(HF.n(LiveCoach.windowS / 60, 0)) 分を、走り終えたあとの運転評価と同じ計算で採点し、\(HF.n(LiveCoach.scoreEveryS, 0)) 秒ごとに出し直します。その5分の中で \(HF.n(LiveCoach.minMovingS, 0)) 秒以上走るまでは「走行中に出ます」と出ます。点の低い項目があれば、上げるためのひとことを出します。")
            HelpItem(title: "急な操作の回数", text: "この記録での急ブレーキ・急加速・急ハンドル・急な操作・カックンの回数。直前のものは「いま: 急ブレーキ」のように8秒出します。")
            HelpItem(title: "区間の点数", text: "カーブ・停止・発進が終わるたびに、その区間の点数と項目の印(◎○△×)を \(HF.n(LiveCoach.segShowS, 0)) 秒だけ出します。音は鳴りません。")
        } header: {
            Text("点数と回数")
        }
    }
}

// MARK: - 運転評価

private struct HelpEval: View {
    var body: some View {
        Section {
            Text("目的は「酔いにくい運転」かどうかを見ることです。車と同乗の記録を止めると計算し、記録画面(今回の運転)とログの詳細に出します。地図の運転画面でも同じ評価を見られます。")
                .font(.subheadline)
        }
        Section {
            ForEach(DriveEval.items.indices, id: \.self) { i in
                let it = DriveEval.items[i]
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(it.name).font(.subheadline.bold())
                        Spacer()
                        Text("重み \(HF.pct(it.weight))").font(.caption).foregroundStyle(.secondary)
                    }
                    Text(meaning(it.key)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Text("100点: \(HF.n(it.good)) \(unit(it.key)) 以下 / 0点: \(HF.n(it.bad)) \(unit(it.key)) 以上")
                        .font(.caption.monospacedDigit())
                    if let tip = EvalStyle.tips[it.key] {
                        Label(tip, systemImage: "lightbulb").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text("5つの項目")
        } footer: {
            Text("どの項目も値が小さいほど良く、100点の値と0点の値のあいだはまっすぐ点数を割り振ります。総合点は項目の点数を重みで足したものです。")
        }
        Section {
            HelpItem(title: "急ブレーキ・急加速・急ハンドル", text: "前後または横の G が \(HF.n(DriveEval.harshG))G を超えたとき。")
            HelpItem(title: "急な操作", text: "\(HF.n(DriveEval.movingKmh, 0))km/h より速いときに、躍度(1秒ならした G の変わる速さ)が \(HF.n(DriveEval.harshJerk)) m/s³ を超え、G も \(HF.n(DriveEval.harshJerkG))G を超えたとき。")
            HelpItem(title: "カックン", text: "止まった瞬間(\(HF.n(DriveEval.stopMaxKmh, 0))km/h を切ったとき)の直前2秒に、前後の躍度が \(HF.n(DriveEval.stopEventJerk)) m/s³ を超えていたとき。")
            HelpItem(title: "まとめ方", text: "\(HF.n(DriveEval.harshMergeS, 0))秒以内に続いたものは1回と数えます。「走行中」は \(HF.n(DriveEval.movingKmh, 0))km/h より速いときです。")
        } header: {
            Text("急な操作の判定")
        }
        Section {
            HelpItem(title: "色", text: "80点以上=緑、60点以上=黄、それより下=オレンジ。")
            HelpItem(title: "ひとこと", text: "いちばん低い項目が80点未満なら、その項目を上げるためのひとことを出します。")
            HelpItem(title: "「端末の固定が甘かったかもしれません」", text: "iPhone の向き合わせの確かさ(GPS の速度の変化と加速度の合い方)が低かったときに出ます。ホルダーでしっかり固定すると確かになります。")
            HelpItem(title: "評価できなかったとき", text: "走った時間が短すぎる、位置や加速度のデータが足りないときは評価を出しません。")
        } header: {
            Text("表示")
        }
        Section {
            NavigationLink(value: HelpTopic.segments) { Label(HelpTopic.segments.title, systemImage: HelpTopic.segments.systemImage) }
            NavigationLink(value: HelpTopic.ride) { Label(HelpTopic.ride.title, systemImage: HelpTopic.ride.systemImage) }
        }
    }

    private func unit(_ key: String) -> String {
        switch key {
        case "harsh": return "回/10分"
        case "sick": return "m/s²"
        default: return "m/s³"
        }
    }

    private func meaning(_ key: String) -> String {
        switch key {
        case "sick": return "走行中の 0.1〜0.5Hz(2〜10秒周期)のゆっくりした揺れの強さ。乗り物酔いを起こしやすい揺れです。"
        case "jerk": return "走行中の躍度(G の変わる速さ)の上位5%。ペダルやハンドルを急に動かすと大きくなります。"
        case "harsh": return "急ブレーキ・急加速・急ハンドル・急な操作の、10分あたりの回数。"
        case "stop": return "止まる直前1秒の前後の躍度の最大(停止ごとの平均)。カックンとなると大きくなります。"
        case "curve": return "カーブ中の、合成 G の変わる速さの上位5%。カーブの入りと出がなめらかかどうかです。"
        default: return ""
        }
    }
}

// MARK: - 区間の採点

private struct HelpSegments: View {
    var body: some View {
        Section {
            HelpBullet("運転評価とは別に、カーブ・交差点の右左折・停止・発進を1つずつ切り出して0〜100点を付けます。")
            HelpBullet("区間の点数は項目の点数の平均です。総合点には入りません。")
            HelpBullet("最低速度が \(HF.n(SegmentEval.turnKmh, 0))km/h 未満で、向きが \(HF.n(SegmentEval.turnDeg, 0))° 以上変わったものを右左折、それ以外をカーブとします(平均は右左折もカーブに含めます)。")
            HelpBullet("ログの詳細に、種類ごとの回数と平均点、点数の低い3つの場面を出します。場面を押すと、その少し前から振り返りを再生します。")
            HelpBullet("記録中は、区間が終わるたびに点数を \(HF.n(LiveCoach.segShowS, 0)) 秒だけ出します(音なし)。")
        } header: {
            Text("しくみ")
        }
        ForEach(SegStyle.groups, id: \.self) { g in
            Section {
                let items = SegmentEval.items[g.key] ?? []
                ForEach(items.indices, id: \.self) { i in
                    let it = items[i]
                    VStack(alignment: .leading, spacing: 3) {
                        Text(it.name).font(.subheadline.bold())
                        Text(meaning(g.key, it.key)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Text("100点: \(HF.n(it.good)) \(unit(it.key)) 以下 / 0点: \(HF.n(it.bad)) \(unit(it.key)) 以上")
                            .font(.caption.monospacedDigit())
                        if let tip = SegStyle.tips["\(g.key)/\(it.key)"] {
                            Label(tip, systemImage: "lightbulb").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text(g.title)
            }
        }
        Section {
            HelpItem(title: "印", text: "項目ごとに ◎(90点以上)・○(70点以上)・△(50点以上)・×(50点未満)を付けます。動画のスキンと同じです。")
            HelpItem(title: "ひとこと", text: "いちばん低い項目が70点未満なら、上げるためのひとことを出します。")
        } header: {
            Text("表示")
        }
    }

    private func unit(_ key: String) -> String {
        key == "size" || key == "stroke" ? "G" : "m/s³"
    }

    private func meaning(_ group: String, _ key: String) -> String {
        switch (group, key) {
        case ("curve", "size"): return "区間でいちばん強かった横G。"
        case ("curve", "slow"): return "合成 G の変わる速さの最大。ハンドルをゆっくり切ってゆっくり戻すと小さくなります。"
        case ("curve", "stroke"): return "合成 G が途中で落ちて、また上がった量。ブレーキからハンドルへ G が途切れずに移れば0になります。"
        case ("stop", "size"): return "いちばん強かった減速の G。"
        case ("stop", "onset"): return "減速が強まるまでの、前後の躍度の最大。ブレーキの踏み始めのやさしさです。"
        case ("stop", "stop"): return "止まる直前1秒の、前後の躍度の最大。"
        case ("start", "size"): return "いちばん強かった加速の G。"
        case ("start", "onset"): return "加速が強まるまでの、前後の躍度の最大。アクセルの踏み始めのやさしさです。"
        default: return ""
        }
    }
}

// MARK: - 同乗

private struct HelpRide: View {
    var body: some View {
        Section {
            HelpBullet("バス・タクシー・人の運転する車など、自分が運転していない車の移動に使います。")
            HelpBullet("地図(国道の判定)には入れませんが、運転評価は出します。")
            HelpBullet("記録中は音を鳴らさず、G円などのサポートも出しません。GPS のバイブは動きます。")
            HelpBullet("加速度などは車と同じ頻度(設定の値)で記録します。")
        } header: {
            Text("同乗モードとは")
        }
        Section {
            HelpItem(title: "固定", text: "iPhone の重力の向きが平均から \(HF.n(DriveEval.steadyAngleDeg, 0))° より離れた時間が \(HF.pct(DriveEval.steadyMaxRatio)) 以下で、向き合わせの確かさが \(HF.n(DriveEval.fixedMinQuality)) 以上なら、ホルダーなどで固定していたとみなし、車と同じ方法で評価します。評価に「端末を固定して記録(同乗)」と出ます。")
            HelpItem(title: "手持ち", text: "そうでなければ手持ち・ポケットとみなし、iPhone の姿勢の記録を使って向きを補正して評価します(参考値)。評価に「手持ちで記録(参考値)」と、採点に使えた時間の割合を出します。")
        } header: {
            Text("固定か手持ちかは自動で決めます")
        }
        Section {
            HelpBullet("iPhone が傾く速さが \(HF.n(DriveEval.handTilt)) rad/s を超えた所")
            HelpBullet("iPhone の向きの変わる速さと、GPS で見た車の曲がる速さの差が \(HF.n(DriveEval.handYaw)) rad/s を超えた所")
            HelpBullet("GPS の速度の変化と加速度の差が \(HF.n(DriveEval.handAccG))G を超えた所")
            Text("を「手で動かした」とみなし、その前後 \(HF.n(DriveEval.handPadS, 0)) 秒も含めて採点から外します。使えた時間が50%未満のときはオレンジで出し、躍度・急な操作・止まり際・カーブの確かさが下がることを知らせます。")
                .font(.subheadline).foregroundStyle(.secondary)
        } header: {
            Text("手持ちで採点から外す区間")
        }
    }
}

// MARK: - ログ

private struct HelpLogs: View {
    var body: some View {
        Section {
            HelpBullet("最新5件と、日付ごとの「すべてのログ」を出します。下に引っぱると読み直します。")
            HelpBullet("行の右の点数は運転評価です。「未送信」「生データ未送信」「手段の変更を未送信」「分けた記録を未送信」はまだ地図サーバーに届いていないものです。")
            HelpBullet("「未送信のログを送る」はモバイル通信でも送ります(自動送信の「Wi-Fi のときだけ」に関係なく)。")
            HelpBullet("行を左にスワイプすると削除できます(記録中のものは消せません。地図サーバーに送ったものは消えません)。")
        } header: {
            Text("ログの一覧")
        }
        Section {
            HelpItem(title: "移動手段", text: "間違えていたら選び直せます。確かめたあと、次に送るときに地図サーバーにも伝えます。地図のログタブで直した手段も反映されます。")
            HelpItem(title: "天気", text: "地図サーバーが走り終えたあとに取った天気(Open-Meteo の気象モデルの値。観測所の実測ではありません)。飛行機では出しません。")
            HelpItem(title: "運転評価", text: "車と同乗のとき。5項目と、カーブ・停止・発進ごとの採点を出します。")
            HelpItem(title: "目印", text: "目印と同期の合図の時刻。")
            HelpItem(title: "ファイル", text: "track.gpx・location.csv・motion.csv・pressure.csv・evaluation.json・meta.json など。押すと共有(AirDrop・ファイルに保存など)できます。")
        } header: {
            Text("ログの詳細")
        }
        Section {
            HelpBullet("上が地図、下がグラフ(速度と、G・躍度 または 高度)です。横軸は時間と距離を切り替えられます。")
            HelpBullet("グラフを指でなぞると地図の丸が動き、地図の線をタップするとグラフのカーソルが動きます。")
            HelpBullet("▶ で走りを再生します。速さは \(ReviewView.rates.map { "×\(Int($0))" }.joined(separator: "・")) から選べます。「追尾」がオンなら地図が丸についていきます。")
            HelpBullet("急な操作の場所や、カーブ・停止・発進の区間の点数も、再生に合わせて出します。")
            HelpBullet("トンネルなどで GPS が途切れた区間は、地図サーバーが道路(電車は線路)に沿って補った位置を受け取って描きます。")
        } header: {
            Text("地図とグラフで振り返る")
        }
        Section {
            HelpBullet("振り返りでカーソルを置き、はさみのボタンを押すと、その時刻で記録を2つに分けられます(途中で移動手段が変わったときなど)。")
            HelpBullet("前半と後半の移動手段を選べます。後半は分けた時刻の別の記録になり、運転評価はそれぞれで計算し直します。")
            HelpBullet("地図サーバーに送ってある記録は、次に送るときに分けたものに置き換えます(車の部分だけが国道の制覇に入ります)。")
            HelpBullet("片方の位置の記録が少なすぎるときは分けられません。もう少し内側で分けてください。")
        } header: {
            Text("記録を分ける")
        }
    }
}

// MARK: - 送信

private struct HelpUpload: View {
    var body: some View {
        Section {
            HelpItem(title: "GPX(車だけ)", text: "地図サーバーの /api/inbox に送り、国道の判定をします。")
            HelpItem(title: "生データ", text: "位置・加速度・気圧・評価などのファイルを /api/rawlog に送り、MiniPC が Google ドライブの _drivelog に置きます。車以外は _drivelog\\trips に置きます。")
            HelpItem(title: "あとから受け取るもの", text: "トンネルなどを補った位置・走行後に取った天気は、ログや振り返りを開いたときに地図サーバーから受け取ります。")
        } header: {
            Text("何をどこへ送るか")
        }
        Section {
            HelpBullet("設定の「走行が終わったら自動で送る」がオンなら、止めたあとに送ります(車・同乗は運転評価を計算してから)。")
            HelpBullet("「自動で送るのは Wi-Fi のときだけ」がオンなら、SIM のモバイル通信では自動で送りません。テザリング(ほかの iPhone の Wi-Fi)は Wi-Fi 扱いで送ります。")
            HelpBullet("送れなかったものは iPhone に残し、Wi-Fi やテザリングにつながったときに送り直します。")
            HelpBullet("送り終えたものは記録しておき、二度は送りません。")
        } header: {
            Text("いつ送るか")
        }
        Section {
            HelpBullet("設定の「送り先(地図サーバー)」に MiniPC のアドレスを入れます。「つながるか確かめる」で確認できます。")
            HelpBullet("外出先からは Tailscale をつないで、MiniPC の Tailscale のアドレス(http://100.x.x.x:8080 など)を入れてください。")
        } header: {
            Text("送り先")
        }
    }
}

// MARK: - ナビ

private struct HelpNavi: View {
    var body: some View {
        Section {
            HelpBullet("地図(MiniPC)の「🧭 ナビ・コース」で道筋を出してから保存したコース(📱)を、ナビタブの「MiniPC のコース」から受け取ります。")
            HelpBullet("家の Wi-Fi で受け取っておけば、走行中は MiniPC につながらなくても案内します。")
            HelpBullet("「この iPhone のコース」を押すと案内を始めます。案内中は画面を消しません。")
            HelpBullet("記録とは別に動きます。走行を記録するときは、記録タブの「記録開始」も押してください。")
        } header: {
            Text("使い方")
        }
        Section {
            HelpItem(title: "上の帯の色", text: "緑=コースを案内中、紫=Apple の経路で案内中(コースに戻る道・スタート地点までの道・一般道の区間)、赤=コースから外れた・逆向きに進んでいる。")
            HelpItem(title: "地図の線", text: "青=コース、黄=これから進むコースの先3km(進む向きが分かるように)、紫=Apple の経路。")
            HelpItem(title: "カーブの段", text: "コースの先 600m(時速72km を超えると 30 秒ぶん。100km/h で約830m)までに半径150m 以下(高速道路の区間は 400m 以下)のカーブがあると、地図の上に「右カーブ R45・目安 30 km/h」と入口までの距離を出します(カーブの中は「いま」)。半径はコースの道の形から求めた、いちばんきつい所の値です。目安は横G 0.15G で回れる速さで、運転評価の区間採点でカーブの「小ささ」が満点になり、酔いにくい速さです。カーブの手前で減速を終え、ハンドルはゆっくり切ってください。色は R30 以下が赤茶、R60 以下が黄土。目安より 5 km/h 以上速いまま 200m(時速72km を超えると 10 秒ぶん)以内に近づくと目安が黄色になります。すぐ後に続くカーブ(S字・つづら折り)は「続いて 左 R30・20」のように出します。一般道(点線)の区間と、交差点で曲がる所は出しません。声では言いません。")
            HelpItem(title: "下の段", text: "残りの距離、次の経由地までの距離、いまの道、現在地の住所(300m 動くか2分ごとに更新)。")
            HelpItem(title: "スピーカーのボタン", text: "声の大きさ(iPhone の音量に対する割合)、話すあいだ音楽を小さくするか、声を出さないか、を変えます。")
        } header: {
            Text("案内中の画面")
        }
        Section {
            VoiceRow(text: "「コース名」の案内を始めます", when: "案内を始めたとき。")
            VoiceRow(text: "国道1号を北へ進みます。最初の案内は500メートル先、右方向です", when: "コースに乗ったとき。進む道と方角、最初の案内まで言います。")
            VoiceRow(text: "1キロ先、右方向です", when: "曲がる所の手前。遠くの予告は 時速40km 未満で500m、40km 以上で1km、60km 以上で2km 手前。")
            VoiceRow(text: "300メートル先、右方向です。その先、左方向", when: "近づいたとき(時速40km 未満で150m、以上で300m 手前)。すぐ次(200m 以内)の案内もまとめて言います。")
            VoiceRow(text: "まもなく、右方向です", when: "曲がる直前(約7秒手前、近くても40m 手前)。")
            VoiceRow(text: "しばらく道なりです。次の案内は8キロ先です", when: "前の案内を過ぎて、次の案内まで5km より遠いとき。")
            VoiceRow(text: "コースから外れました", when: "コースから約45m(GPS の誤差が大きいときは最大90m)より離れた状態が5秒続いたとき。このあと Apple の経路で戻る道を案内します。")
            VoiceRow(text: "コースと逆の向きに進んでいます", when: "コースを逆向きに6秒走ったとき。いまの向きで戻る道を探します。")
            VoiceRow(text: "コースに戻りました", when: "外れたあと、コースの近くを3秒走ったとき。")
            VoiceRow(text: "まもなく目的地です", when: "到着の手前。")
            VoiceRow(text: "目的地に到着しました。案内を終わります", when: "到着地点の25m 以内に来たとき(始めた所から300m 以上進んでから。周回コースで家の前から始めても、すぐ着いたことにしません)。")
            VoiceRow(text: "案内を終わります", when: "「終了」で止めたとき。")
        } header: {
            Text("声の案内(▶で試しに聞けます)")
        } footer: {
            Text("試しに聞く声は「声を出さない」がオンでも出ます。案内中は試せません。")
        }
        Section {
            HelpItem(title: "トンネル", text: "位置が来ないあいだは、最後の速さで進んだとみなして案内を続けます(最大5km)。")
            HelpItem(title: "一般道の区間", text: "コースのデータにない道(一般道)の区間は、Apple の経路で案内します。")
            HelpItem(title: "スタート地点から遠いとき", text: "スタート地点(または近いコースの所)まで Apple の経路で案内し、コースに乗ってからコースの案内を始めます。")
            HelpItem(title: "道を探せないとき", text: "Apple の経路は通信が要るので、圏外では探せません。「電波が届かないか、戻る道を探せません。コースは右うしろ、直線で1.5キロです」のように、コースの方向と距離を言います(2分おき。画面には出し続けます)。電波が戻れば自動で道を探し直します。コースの上の案内は圏外でも続きます。")
        } header: {
            Text("そのほかの動き")
        }
        Section {
            HelpBullet("声は音楽と同じ iPhone の音量で出ます。ナビの音量はその中で声だけを小さくする割合です。")
            HelpBullet("聞こえにくいときは 100% にして「話すあいだ音楽を小さくする」をオンにしてください。ポッドキャストなど話し声のアプリは、話すあいだ一時停止します。")
            HelpBullet("CarPlay につないでいれば車のスピーカーから声が出ます。CarPlay の画面には出せません(個人で配布するアプリは CarPlay のナビの許可を受けられないため)。")
            HelpBullet("合図の音(同期・急な操作など)とは別です。合図の音は「音を鳴らさない」の設定に従います。")
        } header: {
            Text("声と音量")
        }
    }
}

// MARK: - 情報

private struct HelpScenic: View {
    var body: some View {
        Section {
            HelpItem(title: "何を知らせるか", text: "記録中(飛行機以外)、いま窓から見えるはずの山や名所を、記録画面の「車窓から見えるもの」と声で知らせます。例:「右前方 2時の方向に 常念岳、25キロ先」。時計の向きは進行方向が12時、右が3時、左が9時です。")
            HelpItem(title: "色", text: "赤=左の窓、青=右の窓、緑=正面。")
            HelpItem(title: "見えるかどうかの計算", text: "国土地理院の標高データ(遠くは約120m、近くは約30m の細かさ)で、今いる所から山の頂(建物は屋根の高さ)まで間に山が挟まっていないかを調べます。地球の丸みと空気の屈折も入れます。頂から少しでも見えれば案内し、建物は高さの3分の1以上が見えて、ある程度の大きさに見えるものだけにします。")
            HelpItem(title: "見えないことがある", text: "木・建物・防音壁・切り通し・トンネルは標高データにないので、計算上は見えても実際には見えないことがあります。雲や霞も見ていません。")
            HelpItem(title: "対象", text: "山: OpenStreetMap で名前と標高があり、Wikipedia のある山、1500m 以上で Wikidata のある山、2500m 以上の山。建物など(設定でオフにできます): 城(跡だけのものは除く)と五重塔(3km 以内)、Wikipedia のある寺・神社(1km 以内)、60m 以上の塔、Wikipedia のあるダム・滝・湖・展望地。")
            HelpItem(title: "声", text: "30秒続けて見えたものを1つずつ、1分以上あけて話します。高い山・有名なものを先にし(寺社・城は山とは別に数えます)、4時・8時より後ろのものは言いません。同じものは45分たつまで言い直しません。同じ名前の山(駒ヶ岳など)は Wikipedia の記事名(甲斐駒ヶ岳)で読みます。日の入りのあと(太陽が地平線の4度下より低いとき)は案内を休みます。時速15km より遅いときは向きが定まらないので休みます。電車・その他の記録では、イヤホン・Bluetooth・車につないでいるときだけ話します(車内で声が出ないように)。")
            HelpItem(title: "データと通信", text: "ネットにつながっているときに、周り(山は150km、建物は16km)のデータを取って端末に保管します。初めての場所では数MB。一度取った場所は通信なしで使えます。")
            HelpItem(title: "記録", text: "見えたものは走行フォルダの scenic.jsonl に15秒ごとに残します。DriveLog で変換すると、AviUtl の動画(VSD スキン)にも「右前方 2時 榛名山 12km」のように出ます。")
        } header: {
            Text("車窓スポット案内")
        }
    }
}

private struct HelpInfo: View {
    var body: some View {
        Section {
            HelpItem(title: "雨雲レーダー(いまいる場所)", text: "気象庁の高解像度降水ナウキャスト(約250m・5分おき)から、いまいる場所の雨の強さと、この先60分の予測を出します。色は気象庁の凡例と同じです。")
            HelpItem(title: "アメダス", text: "最寄りの観測所の実測(10分・1時間の雨量、気温、風)。観測所は約17km おきなので、いまいる場所そのものの値ではありません。")
            HelpItem(title: "位置", text: "緯度・経度と更新時刻。「更新」で取り直します。")
        } header: {
            Text("情報タブ")
        } footer: {
            Text("記録中の雨の表示(記録画面)は、記録中に5分ごとに取ってログに保管するもので、こちらとは別です。")
        }
    }
}

// MARK: - 困ったとき

private struct HelpTrouble: View {
    var body: some View {
        Section {
            HelpItem(title: "画面を消すと記録が止まる", text: "iPhone の設定 → 走行ロガー → 位置情報 を「常に」にしてください。")
            HelpItem(title: "「記録が止まっています」と通知が来た", text: "アプリが裏で終了しています。アプリを開いて記録し直してください。それまでのログは残っています。通知が来ないときは、初めて記録したときに通知を許可したか確かめてください。")
            HelpItem(title: "GPS がなかなか測れない", text: "空が見える所で少し待ってください。電車・飛行機は窓際のほうが測位しやすく、飛行機は最初の測位に数分かかることがあります。")
            HelpItem(title: "急な操作の音が鳴らない", text: "車の記録か、設定の「急な操作を音で知らせる」がオンか、「音を鳴らさない」がオフかを確かめてください。走りだして車の向きが分かるまで(1〜2分)は鳴りません。")
            HelpItem(title: "記録中にアプリが落ちた", text: "次にアプリを開いたとき、書きかけのログを閉じて(最後の行まで残します)、ふつうのログと同じように送ります。")
            HelpItem(title: "評価が出ない・確かさが低い", text: "走った時間が短いと評価できません。iPhone をホルダーでしっかり固定すると確かになります。")
            HelpItem(title: "送れない", text: "設定の「つながるか確かめる」で地図サーバーにつながるか確かめてください。外出先では Tailscale が要ります。「Wi-Fi のときだけ」がオンだと、モバイル通信では自動で送りません(ログ画面のボタンなら送ります)。")
            HelpItem(title: "ナビの声が小さい", text: "スピーカーのボタンで 100% にし、「話すあいだ音楽を小さくする」をオンにしてください。iPhone 本体の音量も上げてください。")
        }
        Section {
            LabeledContent("バージョン", value: AppInfo.version)
            if let pr = AppInfo.pullRequest { LabeledContent("プルリクエスト", value: pr) }
        } header: {
            Text("このアプリ")
        }
    }
}
