import CoreLocation
import SwiftUI

struct RecordView: View {
    @EnvironmentObject var recorder: Recorder
    @EnvironmentObject var settings: AppSettings
    @ObservedObject private var rain = RainFetcher.shared
    @ObservedObject private var amedas = AmedasFetcher.shared
    @ObservedObject private var scenic = ScenicGuide.shared

    var body: some View {
        VStack(spacing: 16) {
            TrackMapView(track: recorder.track, style: settings.mapStyle, headingUp: $settings.mapHeadingUp,
                         zoomDownIn: settings.oneFingerZoomDownIn)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 160, idealHeight: 240, maxHeight: 280)
                .overlay(alignment: .topLeading) {
                    Menu {
                        Picker("地図", selection: $settings.mapStyle) {
                            ForEach(MapStyle.allCases) { Text($0.title).tag($0) }
                        }
                    } label: {
                        Label(settings.mapStyle.title, systemImage: "map")
                            .font(.footnote.bold())
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(.regularMaterial, in: Capsule())
                    }
                    .padding(8)
                }
                .overlay(alignment: .bottomTrailing) {
                    // 右上は追尾ボタンと方位磁針、右下の端は地理院の出典なので、その少し上に出す
                    if recorder.isRecording {
                        HStack(spacing: 6) {
                            GPSVibrateButton(isOn: $recorder.gpsVibrateNow)
                            GPSLamp(status: recorder.gpsStatus)
                        }
                        .padding(.trailing, 8).padding(.bottom, 24)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))

            // 地図と下のボタンのあいだはスクロールできるようにする(まとめや「記録の前に」が増えてもボタンに重ならない)
            ScrollView {
            VStack(spacing: 16) {
            if recorder.isRecording && mode.isCar {
                // 車の記録中は G円と速度を横に並べ、スクロールせずに両方見えるようにする
                HStack(alignment: .center, spacing: 12) {
                    GDot(lonG: recorder.coachState.lonG, latG: recorder.coachState.latG, ready: recorder.coachState.ready)
                        .frame(width: 112, height: 112)
                    speedView
                        .frame(maxWidth: .infinity)
                }
            } else {
                speedView
            }

            HStack {
                stat("距離", Display.km(recorder.current?.distanceM ?? 0))
                stat("時間", recorder.current.map { Display.duration($0.durationS) } ?? "0:00:00")
                if mode.isCar {
                    stat("横G", String(format: "%.2f", recorder.horizontalG))
                } else {
                    stat("高度", recorder.altitudeM.map { String(format: "%.0fm", $0) } ?? "-")
                }
                stat("GPS精度", recorder.horizontalAccuracy < 0 ? "-" : String(format: "±%.0fm", recorder.horizontalAccuracy))
            }

            if recorder.isRecording && recorder.authorization != .authorizedAlways {
                Text("画面を消しても記録を続けるには、位置情報を「常に」許可してください")
                    .font(.footnote).foregroundStyle(.orange).multilineTextAlignment(.center)
            }

            if !recorder.isRecording && recorder.keepingAliveForUpload {
                Text("地図へ送り終えるまで、裏で起動したままにしています")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }

            if recorder.isRecording && mode.isCar {
                // G円は上で速度の横に出しているので、ここは点数と回数だけ(雨や車窓より上に置く)
                CoachPanel(state: recorder.coachState, showDot: false)
            }

            if recorder.isRecording && rain.active {
                RainPanel(now: rain.now, ahead: rain.ahead, problem: rain.problem,
                          amedasRain: amedas.rain, amedasWeather: amedas.weather)
            }

            if recorder.isRecording && scenic.active {
                ScenicPanel(items: scenic.items, status: scenic.status)
            }

            if !recorder.isRecording, let trip = recorder.lastTrip {
                // 車以外の移動を止めた直後のまとめ(地図には送らない)
                VStack(alignment: .leading, spacing: 4) {
                    Label("今回の\(trip.travelMode.title)の移動", systemImage: trip.travelMode.systemImage)
                        .font(.caption.bold()).foregroundStyle(.secondary)
                    TripSummary(meta: trip)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
                .overlay(alignment: .topTrailing) {
                    Button { recorder.lastTrip = nil } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .padding(6)
                    .accessibilityLabel("閉じる")
                }
            }

            if !recorder.isRecording && recorder.isEvaluating {
                HStack { ProgressView(); Text("運転の評価を計算しています…").font(.footnote).foregroundStyle(.secondary) }
            } else if !recorder.isRecording, let last = recorder.lastEvaluation {
                // 止めた直後に今回の評価を出す(詳しくはログの画面で)
                VStack(alignment: .leading, spacing: 4) {
                    Text(last.eval.mount == nil ? "今回の運転" : "今回の運転(同乗)").font(.caption.bold()).foregroundStyle(.secondary)
                    EvalSummary(eval: last.eval)
                }
                .padding(10)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
                .overlay(alignment: .topTrailing) {
                    Button { recorder.lastEvaluation = nil } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .padding(6)
                    .accessibilityLabel("閉じる")
                }
            }

            if !recorder.isRecording {
                // 記録の前に忘れやすいこと(折りたためる。開閉は覚えておく)
                DisclosureGroup(isExpanded: $showChecklist) {
                    VStack(alignment: .leading, spacing: 3) {
                        if mode.isCar {
                            Text("・DJI の録画を先に始めてから「記録開始」(同期の合図が動画に入る)")
                            Text("・DJI Mic のマイク表示・SD の空き・電池を確認")
                            Text("・空が見える所で、GPS 精度が ±10m 前後になってから発進")
                            Text("・停止は走り終えてから(途中で押すと走行が分かれます)")
                        } else {
                            if mode == .ride {
                                Text("・\(mode.title)の記録は地図(国道の判定)には送りません。運転評価は出します")
                                Text("・記録中は音を鳴らしません")
                                Text("・バス・タクシー・人の運転する車など、自分が運転していない車の移動に使います")
                                Text("・ホルダーなどで固定すると、車と同じ確かさで評価できます")
                                Text("・手持ちやポケットでも評価できます(参考値。端末を動かした区間は採点から外します)")
                            } else {
                                Text("・\(mode.title)の記録は地図(国道の判定)には送りません。運転評価もしません")
                                Text("・記録中は音を鳴らしません")
                            }
                            if mode == .plane {
                                Text("・機内モードでも GPS は使えます。窓際でないとほとんど測位できません")
                                Text("・最初の測位に数分かかることがあります。乗る前に始めておくと確実です")
                            } else {
                                Text("・地下やトンネルでは途切れます。窓際のほうが測位しやすいです")
                            }
                        }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
                } label: {
                    Label("記録の前に", systemImage: "checklist").font(.caption.bold())
                }
                .padding(10)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
            } else {
                Text(mode.isCar ? "停止は走り終えてから(途中で押すと走行が分かれます)"
                                : "\(mode.title)の移動を記録中(地図には送りません)")
                    .font(.caption2).foregroundStyle(.secondary)
            }

            }
            .padding(.vertical, 4)
            }

            if !recorder.isRecording {
                Picker("移動手段", selection: $settings.travelMode) {
                    ForEach(TravelMode.allCases) { m in
                        Text(m.title).tag(m)
                    }
                }
                .pickerStyle(.segmented)
            }

            if recorder.isRecording && mode.isCar {
                HStack(spacing: 12) {
                    bigButton("目印", systemImage: "mappin", color: .blue) { recorder.addMarker("mark") }
                    bigButton("同期", systemImage: "camera.metering.center.weighted", color: .purple) {
                        recorder.addMarker("sync")
                    }
                }
                Text("目印 \(recorder.current?.markers.count ?? 0) 件")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            bigButton(recorder.isRecording ? "停止" : "記録開始",
                      systemImage: recorder.isRecording ? "stop.fill" : "record.circle",
                      color: recorder.isRecording ? .red : .green) {
                if recorder.isRecording { confirmStop = true } else { recorder.start() }
            }
        }
        .padding()
        .confirmationDialog("記録を止めますか?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("停止する", role: .destructive) { recorder.stopWithSync() }
            Button("記録を続ける", role: .cancel) {}
        } message: {
            Text(mode.isCar ? "止める直前に同期の合図(光と音)を出します。DJI の録画はそのあとで止めてください"
                            : "\(mode.title)の移動の記録を止めます")
        }
    }

    /// 記録中はその移動手段、止めているときは次に記録する移動手段
    private var mode: TravelMode { recorder.isRecording ? recorder.mode : settings.travelMode }

    @State private var confirmStop = false
    @AppStorage("showChecklist") private var showChecklist = true

    /// 大きな速度の表示
    private var speedView: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(Display.kmh(recorder.speedMS))
                .font(.system(size: 72, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .foregroundStyle(recorder.speedEstimated ? .secondary : .primary)
            VStack(alignment: .leading, spacing: 0) {
                if recorder.speedEstimated {
                    Text("推定").font(.caption.bold()).foregroundStyle(.orange)
                }
                Text("km/h").font(.title3).foregroundStyle(.secondary)
            }
        }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline).monospacedDigit()
        }
        .frame(maxWidth: .infinity)
    }

    private func bigButton(_ title: String, systemImage: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.title2.bold())
                .frame(maxWidth: .infinity, minHeight: 64)
        }
        .buttonStyle(.borderedProminent)
        .tint(color)
    }
}

/// 記録中、いまいる場所の雨(気象庁の雨雲レーダー)を出す
struct RainPanel: View {
    let now: RainNow?
    let ahead: RainNow?
    let problem: String?
    var amedasRain: Amedas.Observation? = nil
    var amedasWeather: Amedas.Observation? = nil

    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = "H:mm"
        return f
    }()

    /// 気象庁の凡例の色(降っていないときは灰色)
    static func color(_ level: Int) -> Color {
        guard level >= 1, level <= RainRadar.colors.count else { return Color.gray.opacity(0.4) }
        let c = RainRadar.colors[level - 1]
        return Color(red: Double(c.r) / 255, green: Double(c.g) / 255, blue: Double(c.b) / 255)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: (now?.level ?? 0) > 0 ? "cloud.rain.fill" : "cloud")
                    .foregroundStyle(.secondary)
                if let now {
                    Circle().fill(RainPanel.color(now.level)).frame(width: 12, height: 12)
                        .overlay(Circle().stroke(Color.secondary, lineWidth: 0.5))
                    Text(now.level > 0 ? "雨 \(RainRadar.label(now.level))" : "雨は降っていない")
                        .font(.subheadline.bold())
                    Text("\(RainPanel.clock.string(from: now.time)) 時点")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(problem == nil ? "雨雲レーダーを取っています…" : "雨雲レーダーを取れていません")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            if let ahead, now != nil {
                Text(ahead.level > 0
                     ? "この先30分の予測: 最大 \(RainRadar.label(ahead.level))(\(RainPanel.clock.string(from: ahead.time)) ごろ)"
                     : "この先30分は降らない予測")
                    .font(.caption).foregroundStyle(ahead.level > (now?.level ?? 0) ? Color.orange : Color.secondary)
            }
            if let r = amedasRain {
                AmedasLine(rain: r, weather: amedasWeather)
            }
            if let problem {
                Text(problem).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
    }
}

/// アメダス(最寄りの観測所の実測)の1行
struct AmedasLine: View {
    let rain: Amedas.Observation
    let weather: Amedas.Observation?

    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.timeZone = Amedas.jst
        f.dateFormat = "H:mm"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: "gauge.with.dots.needle.33percent").foregroundStyle(.secondary)
                Text("アメダス \(rain.name)(\(String(format: "%.0f", rain.km))km)")
                if let t = rain.time { Text("\(AmedasLine.clock.string(from: t))").foregroundStyle(.secondary) }
            }
            .font(.caption.bold())
            Text(parts.joined(separator: " ・ "))
                .font(.caption).monospacedDigit()
        }
        .padding(.top, 2)
    }

    private var parts: [String] {
        var p: [String] = []
        if let v = rain.precip10m { p.append("10分 \(Amedas.mm(v))mm") }
        if let v = rain.precip1h { p.append("1時間 \(Amedas.mm(v))mm") }
        if let w = weather {
            let other = w.code != rain.code ? "(\(w.name))" : ""
            if let t = w.temp { p.append(String(format: "%.1f℃", t) + other) }
            if let s = Amedas.windText(w) { p.append(s) }
        }
        return p
    }
}

/// 車窓から見える山・名所(ScenicGuide)。左の窓は赤、右の窓は青
struct ScenicPanel: View {
    let items: [ScenicGuide.Item]
    let status: String?

    static func color(_ window: String) -> Color {
        switch window {
        case "left": return .red
        case "right": return .blue
        case "front": return .green
        default: return .secondary
        }
    }

    static func icon(_ kind: String) -> String {
        switch kind {
        case "peak", "volcano": return "mountain.2.fill"
        case "castle": return "building.columns.fill"
        case "temple", "shrine", "pagoda": return "building.fill"
        case "lake": return "drop.fill"
        case "dam", "waterfall": return "water.waves"
        case "tower": return "antenna.radiowaves.left.and.right"
        default: return "binoculars.fill"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "binoculars").foregroundStyle(.secondary)
                Text("車窓から見えるもの").font(.caption.bold()).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            if items.isEmpty {
                Text(status ?? "いま見えるはずの山や名所はありません")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(items) { it in
                HStack(spacing: 6) {
                    Text("\(it.side) \(it.clock)時")
                        .font(.caption.bold()).foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(ScenicPanel.color(it.window), in: Capsule())
                    Image(systemName: ScenicPanel.icon(it.kind)).font(.caption).foregroundStyle(.secondary)
                    Text(it.title).font(.subheadline.bold()).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(it.distance).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            if !items.isEmpty, let status {
                Text(status).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
    }
}
