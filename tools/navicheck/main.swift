// ナビの計算(NaviCore.swift)を、地図が作った本物の案内のデータで走行をまねて確かめる(CI の macOS で動かす)
//   swiftc -O DriveLogger/Sources/NaviCore.swift tools/navicheck/main.swift -o navicheck
//   ./navicheck tools/navicheck
// exp.json / free.json は national-route-conquest-map の src/naviGuide.ts で作った香嵐渓→用賀(高速も使う/下道のみ)
import Foundation

let args = CommandLine.arguments
guard args.count == 2 else {
    print("使い方: navicheck <exp.json と free.json のあるフォルダ>")
    exit(2)
}
var failed = false
func check(_ label: String, _ ok: Bool, _ detail: String) {
    print("\(ok ? "OK" : "NG") \(label): \(detail)")
    if !ok { failed = true }
}

check("距離 1.5km", NaviSpeech.distance(1500) == "1.5キロ", NaviSpeech.distance(1500))
check("距離 2km", NaviSpeech.distance(2000) == "2キロ", NaviSpeech.distance(2000))
check("距離 300m", NaviSpeech.distance(310) == "300メートル", NaviSpeech.distance(310))
check("距離 120m", NaviSpeech.distance(120) == "100メートル", NaviSpeech.distance(120))
check("名前の重なり", NaviSpeech.clean("左折、神奈川県道40号神奈川県道40号横浜厚木線") == "左折、神奈川県道40号横浜厚木線" && NaviSpeech.clean("国道1号") == "国道1号", NaviSpeech.clean("左折、神奈川県道40号神奈川県道40号横浜厚木線"))
check("角度の差", angleDiff(10, 350) == 20 && angleDiff(350, 10) == -20, "\(angleDiff(10, 350))")
check("車線 いちばん右", NaviSpeech.laneHint(count: 3, use: [2]) == "いちばん右の車線", NaviSpeech.laneHint(count: 3, use: [2]))
check("車線 左側", NaviSpeech.laneHint(count: 4, use: [0, 1]) == "左側の車線", NaviSpeech.laneHint(count: 4, use: [0, 1]))
check("車線 左から2番目", NaviSpeech.laneHint(count: 4, use: [1]) == "左から2番目の車線", NaviSpeech.laneHint(count: 4, use: [1]))
check("車線 全部・不明・飛び飛びは言わない", NaviSpeech.laneHint(count: 2, use: [0, 1]).isEmpty && NaviSpeech.laneHint(count: 3, use: []).isEmpty && NaviSpeech.laneHint(count: 3, use: [0, 2]).isEmpty, "")
do {
    // 地図の案内のデータの車線(lanes・use)を読む。古いデータ(車線なし)も読める
    let json = """
    {"v":1,"name":"t","length":2000,"pts":[35,139,35,139.02],"man":[{"i":1,"at":1000,"kind":"turn","angle":90,"text":"右折","road":"","lanes":"left|through|through;right","use":[2]},{"i":1,"at":2000,"kind":"arrive","angle":0,"text":"目的地","road":""}],"roads":[],"free":[],"exp":[]}
    """
    let g = try? JSONDecoder().decode(NaviGuideData.self, from: Data(json.utf8))
    let line = g.flatMap { NaviLine(guide: $0) }
    let s0 = line?.steps.first
    check("車線を読む", s0?.lanes == ["left", "through", "through;right"] && s0?.use == [2] && line?.steps.last?.lanes.isEmpty == true, "\(s0?.lanes ?? []) \(s0?.use ?? [])")
}
do {
    // 東へ 3km の線。1000m で右折(車線あり)、1150m で左折。300m 手前で車線と「その先」を言う
    let pts = (0...3).map { GeoPoint(lat: 35.0, lon: 139.0 + Double($0) * 1000 / (111_320 * cos(35.0 * .pi / 180))) }
    let steps = [
        NaviLine.Step(at: 1000, kind: "turn", angle: 90, text: "右折、国道1号", road: "国道1号", lanes: ["left", "through", "right"], use: [2]),
        NaviLine.Step(at: 1150, kind: "turn", angle: -90, text: "左折、国道2号", road: "国道2号"),
        NaviLine.Step(at: 3000, kind: "arrive", angle: 0, text: "目的地", road: ""),
    ]
    let line = NaviLine(pts: pts, steps: steps)
    let e = NaviEngine(line: line)
    var said: [String] = []
    var t = 0.0
    var m = 0.0
    while m < 1000 {
        said += e.update(line.point(at: m), speed: 12, heading: 90, hAcc: 5, time: t)
        if m > 600 && m < 900 { check("その次の案内", e.followingStep?.text == "左折、国道2号", e.followingStep?.text ?? "なし") ; break }
        m += 12
        t += 1
    }
    let far = said.first { $0.contains("右折、国道1号") } ?? ""
    check("車線と「その先」を言う", far.contains("いちばん右の車線です") && far.contains("その先、左折、国道2号"), far)
}
do {
    // 圏外で戻る道を出せないとき: 進む向きから見たコースの方向と距離
    let here = GeoPoint(lat: 43.5, lon: 144.5)
    let east = GeoPoint(lat: 43.5, lon: 144.5 + 1500 / (111_320 * cos(43.5 * .pi / 180)))
    let h = { (heading: Double?) in NaviSpeech.courseHint(from: here, to: east, heading: heading) }
    check("コースの方向", h(0) == "コースは右、直線で1.5キロです" && h(90) == "コースは前、直線で1.5キロです" && h(180) == "コースは左、直線で1.5キロです"
        && h(315) == "コースは右うしろ、直線で1.5キロです" && h(271) == "コースはうしろ、直線で1.5キロです" && h(nil) == "コースは東の方角、直線で1.5キロです", h(315))
    // 30 秒おきに頼み直して全部だめでも、言うのは最初と 2 分おきだけ。戻れば最初から
    var n = NoRouteNotice()
    let times = stride(from: 0.0, through: 300, by: 30).filter { n.failed(at: $0, hint: "x") != nil }
    n.reset()
    check("圏外の知らせを繰り返さない", times == [0, 120, 240] && n.failed(at: 310, hint: "x")?.contains("電波") == true, "\(times)")
}
do {
    // 戻る道に従わずに走り続けると、戻る先を先へずらし、知らせは2分おきにする
    var b = BackPolicy()
    var skips: [Double] = []
    for _ in 0..<6 { skips.append(b.skip(nextVia: nil)); b.tried() }
    check("戻る先をずらす", skips == [300, 1500, 4000, 8000, 15000, 15000], "\(skips)")
    b.reset()
    var capped: [Double] = []
    for _ in 0..<5 { capped.append(b.skip(nextVia: 2500)); b.tried() }
    check("次の経由地はすぐには飛ばさない", capped == [300, 1500, 2500, 2500, 15000], "\(capped)")
    let said = stride(from: 0.0, through: 270, by: 30).filter { b.shouldSay(at: $0) }
    check("戻る道の知らせを繰り返さない", said == [0, 120, 240], "\(said)")
}
check("時間の書き方", NaviSpeech.durationLabel(35 * 60) == "35分" && NaviSpeech.durationLabel(125 * 60) == "2時間05分", NaviSpeech.durationLabel(125 * 60))
do {
    // 東へ 2km の線(1km ごとの点)。地図の見積もり(ts)があればそれを使い、無ければ道の種類の目安
    let pts = (0...2).map { GeoPoint(lat: 35.0, lon: 139.0 + Double($0) * 1000 / (111_320 * cos(35.0 * .pi / 180))) }
    let withTs = NaviLine(pts: pts, steps: [], times: [0, 60, 300])
    check("地図の所要時間", withTs.timesFromMap && withTs.totalTime == 300 && abs(withTs.duration(from: 500, to: withTs.length) - 270) < 1, "\(withTs.duration(from: 500, to: withTs.length))")
    let noTs = NaviLine(pts: pts, steps: [], exp: [0...1000])
    let want = 1000 / (80 / 3.6) + 1000 / (38 / 3.6)
    check("目安の所要時間", !noTs.timesFromMap && abs(noTs.totalTime - want) < 2, "\(noTs.totalTime)")
    let bad = NaviLine(pts: pts, steps: [], times: [0, 60])
    check("数の合わない所要時間は使わない", !bad.timesFromMap, "\(bad.times)")
}

/// 線から右へ side m ずらした点
func offset(_ line: NaviLine, _ m: Double, _ side: Double) -> GeoPoint {
    let a = line.point(at: max(0, m - 5)), b = line.point(at: min(line.length, m + 5))
    let p = line.point(at: m)
    let br = geoBearing(a, b) * .pi / 180
    // 右向き = 方位 + 90 度
    let dx = side * cos(br), dy = -side * sin(br)
    return GeoPoint(lat: p.lat + dy / 110_950, lon: p.lon + dx / (111_320 * cos(p.lat * .pi / 180)))
}

struct Drive {
    var said: [(Double, String)] = []
    var engine: NaviEngine
}

/// 線を速さ v m/s で走る。noGps の区間(距離 m)は位置を渡さない。detour は (始め, 終わり, ずらす m)
func drive(_ line: NaviLine, v: Double, noGps: ClosedRange<Double>? = nil, detour: (Double, Double, Double)? = nil) -> Drive {
    let e = NaviEngine(line: line)
    var d = Drive(engine: e)
    var t = 0.0
    var seed: UInt64 = 42
    func noise() -> Double {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Double(seed >> 33) / Double(1 << 31) * 10 - 5
    }
    var m = 0.0
    while m <= line.length + 50 && !e.arrived {
        let at = min(m, line.length)
        var side = noise()
        if let dt = detour, at >= dt.0 && at <= dt.1 { side = dt.2 }
        let p = offset(line, at, side)
        let br = geoBearing(line.point(at: max(0, at - 10)), line.point(at: min(line.length, at + 10)))
        var out: [String]
        if let ng = noGps, ng.contains(at) {
            out = e.tick(time: t)
        } else {
            out = e.update(p, speed: v, heading: br, hAcc: 8, time: t)
        }
        for s in out { d.said.append((at, s)) }
        t += 1
        m += v
    }
    return d
}

/// 東へ 300m まっすぐ → 半径 r で右へ turn 度 → 300m まっすぐ の線。曲がる所の点の間は chord m(0 なら、地図が線を間引く 3m のずれになる間)
func arcLine(radius r: Double, turn: Double = 90, chord: Double = 0, steps: [NaviLine.Step] = []) -> NaviLine {
    let lat0 = 35.0, lon0 = 139.0
    let kx = 111_320 * cos(lat0 * .pi / 180), ky = 110_950.0
    var xy: [(Double, Double)] = [(0, 0), (300, 0)]
    // 中心は (300, -r)。向きは東(方位 90)から右へ回る
    let c = chord > 0 ? chord : 2 * (2 * r * 3 - 9).squareRoot()
    let k = max(1, Int((r * turn * .pi / 180 / c).rounded(.up)))
    for i in 1...k {
        let a = turn * .pi / 180 * Double(i) / Double(k)
        xy.append((300 + r * sin(a), -r + r * cos(a)))
    }
    let h = (90 + turn) * .pi / 180
    let last = xy[xy.count - 1]
    xy.append((last.0 + 300 * sin(h), last.1 + 300 * cos(h)))
    let pts = xy.map { GeoPoint(lat: lat0 + $0.1 / ky, lon: lon0 + $0.0 / kx) }
    var all = steps
    all.append(NaviLine.Step(at: 99_999, kind: "arrive", angle: 0, text: "目的地", road: ""))
    return NaviLine(pts: pts, steps: all)
}
for (r, chord) in [(15.0, 0.0), (30.0, 0.0), (60.0, 0.0), (120.0, 0.0), (200.0, 0.0), (20.0, 4.0), (50.0, 8.0), (100.0, 25.0)] {
    let line = arcLine(radius: r, chord: chord)
    let c = line.curves.first
    let ok = line.curves.count == 1 && c.map { abs($0.radius - r) <= r * 0.12 && (r > 150 || abs($0.angle - 90) < 8) && $0.isRight && $0.apex > 290 && $0.apex < 300 + r * 1.6 + 10 } == true
    check("カーブの半径 R\(Int(r))(点の間 \(chord > 0 ? "\(Int(chord))m" : "間引き"))", ok, line.curves.map { String(format: "%@ %.1fm %.0f度 %.0f〜%.0f", $0.label, $0.radius, $0.angle, $0.start, $0.end) }.joined(separator: " / "))
}
do {
    // 目安の速さ: 横G 0.15 で回る速さを 5km/h 刻みで切り下げ
    let c = NaviCurve(start: 0, end: 10, apex: 5, angle: 90, radius: 50)
    check("カーブの目安の速さ", c.targetKmh == 30 && NaviCurve(start: 0, end: 1, apex: 0, angle: -90, radius: 15).targetKmh == 15 && c.label == "右カーブ R50", "\(c.targetKmh) km/h \(c.label)")
    // 緩いカーブ(R200)は拾うが画面には出さない
    let wide = arcLine(radius: 200)
    check("緩いカーブは出さない", wide.curves.count == 1 && wide.nextCurve(after: 0) == nil, "\(wide.curves.count)")
    // 交差点で曲がる案内の所はカーブにしない
    let corner = arcLine(radius: 15, steps: [NaviLine.Step(at: 323, kind: "turn", angle: 90, text: "右折", road: "")])
    check("交差点はカーブにしない", corner.curves.isEmpty, "\(corner.curves.count)")
    // 次のカーブ: 600m より先は出さない、中にいるあいだは出す、過ぎたら出さない
    let line = arcLine(radius: 30)
    let cv = line.curves[0]
    check("次のカーブ", line.nextCurve(after: 0) != nil && line.nextCurve(after: cv.apex)?.apex == cv.apex && line.nextCurve(after: cv.end + 1) == nil && line.nextCurve(after: 0, within: 200) == nil,
          String(format: "%.0f〜%.0f", cv.start, cv.end))
    // 一般道(点線)の区間のカーブは出さない
    check("一般道の区間のカーブは出さない", NaviLine(pts: line.pts, steps: [], free: [0...line.length]).curves.isEmpty, "")
    // 高速道路は R400 まで出す。同じカーブは 1 つだけ
    for (r, turn) in [(50.0, 180.0), (100, 90), (200, 60), (300, 45), (380, 60), (450, 60), (1000, 40)] {
        let e = arcLine(radius: r, turn: turn)
        let on = NaviLine(pts: e.pts, steps: [], exp: [0...e.length])
        let c = on.nextCurve(after: 0)
        check("高速道路のカーブ R\(Int(r))", r > 400 ? c == nil : on.curves.count == 1 && c.map { abs($0.radius - r) <= r * 0.12 && abs($0.angle - turn) < 15 && $0.onExp } == true,
              on.curves.map { String(format: "%.1fm %.0f度", $0.radius, $0.angle) }.joined(separator: " / "))
    }
    // 分かれ道の案内がカーブの途中(いちばんきつい所から離れた所)にあっても出す。つなぎ目の折り返しは出さない
    let e = arcLine(radius: 300, turn: 60)
    let apex = NaviLine(pts: e.pts, steps: [], exp: [0...e.length]).curves.first?.apex ?? 0
    let fork = NaviLine(pts: e.pts, steps: [NaviLine.Step(at: apex + 100, kind: "jct", angle: -30, text: "左方向", road: "")], exp: [0...e.length])
    check("高速道路の分かれ道のあるカーブ", fork.nextCurve(after: 0) != nil, "\(fork.curves.count)")
    let back = [(0.0, 0.0), (500.0, 0.0), (502.0, 3.0), (0.0, 8.0)].map { GeoPoint(lat: 35 + $0.1 / 110_950, lon: 139 + $0.0 / 91_190) }
    let fold = NaviLine(pts: back, steps: [], exp: [0...2000])
    check("高速道路の折り返しはカーブにしない", fold.curves.isEmpty, "\(fold.curves.count)")
    // S 字: 右 R30 → 左 R30 が続くとき、続くカーブを出す
    let kx = 111_320 * cos(35.0 * .pi / 180), ky = 110_950.0
    var xy: [(Double, Double)] = [(0, 0), (300, 0)]
    for i in 1...12 { let a = Double.pi / 2 * Double(i) / 12; xy.append((300 + 30 * sin(a), -30 + 30 * cos(a))) }
    // 南向きになったところから左へ 90 度(中心は (330 + 30, -30))
    for i in 1...12 { let a = Double.pi / 2 * Double(i) / 12; xy.append((360 - 30 * cos(a), -30 - 30 * sin(a))) }
    xy.append((660, -60))
    let s = NaviLine(pts: xy.map { GeoPoint(lat: 35 + $0.1 / ky, lon: 139 + $0.0 / kx) }, steps: [])
    let first = s.nextCurve(after: 0)
    let then = first.flatMap { s.curve(after: $0) }
    check("S字カーブ", s.curves.count == 2 && first?.isRight == true && then?.isRight == false, s.curves.map { String(format: "%@ %.0f〜%.0f", $0.label, $0.start, $0.end) }.joined(separator: " / "))
}

for name in ["exp", "free"] {
    let url = URL(fileURLWithPath: args[1]).appendingPathComponent("\(name).json")
    guard let data = try? Data(contentsOf: url), let g = try? JSONDecoder().decode(NaviGuideData.self, from: data), let line = NaviLine(guide: g) else {
        check("\(name) 読み込み", false, url.path)
        continue
    }
    // 山道のカーブ: 下道のみ(静岡県道389号などのつづら折り)はきついカーブが多い。高速道路(伊勢湾岸道・東名など 290km)は緩いので、出すのは数か所だけ
    let shown = line.curves.filter(\.shown)
    if name == "free" {
        check("free 山道のカーブ", shown.count > 500 && shown.filter { $0.radius <= 30 }.count > 100 && !shown.contains { $0.radius < 4 } && zip(line.curves, line.curves.dropFirst()).allSatisfy { $0.0.end <= $0.1.start + 0.5 },
              "出すカーブ \(shown.count)・R30 以下 \(shown.filter { $0.radius <= 30 }.count)・最小 R\(Int(shown.map(\.radius).min() ?? 0))")
    } else {
        let on = shown.filter(\.onExp)
        check("exp 高速道路のカーブは出しすぎない", (1...15).contains(on.count) && on.allSatisfy { $0.radius >= 30 && $0.radius <= 400 },
              on.map { String(format: "%@ %.0f度 %.1fkm", $0.label, $0.angle, $0.start / 1000) }.joined(separator: " / "))
    }
    check("\(name) 長さ", abs(line.length - g.length) < g.length * 0.01, "\(Int(line.length)) m / 地図 \(Int(g.length)) m")
    // 所要時間の見積もりが無い古いデータは、道の種類の目安(高速 80・下道 38km/h)。高速ありは約4時間、下道のみは9時間台
    let hours = line.totalTime / 3600
    check("\(name) 目安の所要時間", name.hasPrefix("exp") ? (3.5...4.8).contains(hours) : (8...11).contains(hours), String(format: "%.1f 時間 \(NaviSpeech.durationLabel(line.totalTime))", hours))
    let r = drive(line, v: 20)
    check("\(name) 到着", r.engine.arrived, r.said.last?.1 ?? "なし")
    check("\(name) 外れない", !r.said.contains { $0.1.contains("外れ") }, "\(r.said.count) 回読み上げ")
    // どの案内も手前で読み上げる(まとめて言ったものを含む)
    let all = r.said.map { $0.1 }.joined(separator: "\n")
    let missed = line.steps.filter { $0.kind != "arrive" && !all.contains($0.text) }
    check("\(name) 全部の案内を読む", missed.isEmpty, missed.map(\.text).joined(separator: " / "))
    for s in r.said.prefix(8) { print("   \(Int(s.0)) m: \(s.1)") }

    // 途中でコースから 150m 外れて戻る
    let mid = line.length / 2
    let off = drive(line, v: 15, detour: (mid, mid + 600, 150))
    let iOff = off.said.firstIndex { $0.1 == "コースから外れました" }
    let iOn = off.said.firstIndex { $0.1 == "コースに戻りました" }
    check("\(name) 外れて戻る", iOff != nil && iOn != nil && iOff! < iOn! && off.engine.arrived, "\(iOff.map { Int(off.said[$0].0) } ?? -1) m → \(iOn.map { Int(off.said[$0].0) } ?? -1) m")

    // トンネル(位置が来ない 3km)の中の案内も、速さから進んだ距離で読む
    if let s = line.steps.first(where: { $0.at > 20_000 && $0.kind != "arrive" }) {
        let tun = drive(line, v: 20, noGps: (s.at - 2500)...(s.at + 500))
        let got = tun.said.first { $0.1.contains("まもなく") && $0.1.contains(s.text) }
        check("\(name) トンネル", got != nil && abs(got!.0 - s.at) < 300, "\(s.text) を \(got.map { Int($0.0) } ?? -1) m で(案内は \(Int(s.at)) m)")
    }
}

// 出発と到着が同じ周回コース(行きの道をそのまま戻る往復で、いちばん取り違えやすい形)
if let data = try? Data(contentsOf: URL(fileURLWithPath: args[1]).appendingPathComponent("exp.json")),
   let g = try? JSONDecoder().decode(NaviGuideData.self, from: data), let base = NaviLine(guide: g) {
    // 先頭 30km を往復にする
    let half = 30_000.0
    var pts: [GeoPoint] = []
    var m = 0.0
    while m < half { pts.append(base.point(at: m)); m += 50 }
    let back = Array(pts.reversed().dropFirst())
    pts += back
    var steps = base.steps.filter { $0.kind != "arrive" && $0.at < half - 100 }
    let loopLen = NaviLine(pts: pts, steps: []).length
    steps.append(NaviLine.Step(at: loopLen, kind: "arrive", angle: 0, text: "目的地", road: ""))
    let loop = NaviLine(pts: pts, steps: steps)

    // 家の前(出発点 = 到着点)で止まったまま位置を受け取る
    let e = NaviEngine(line: loop)
    var said: [String] = []
    for t in 0..<20 { said += e.update(offset(loop, 0, Double(t % 5) - 2), speed: 0, heading: nil, hAcc: 10, time: Double(t)) }
    check("周回 出発点で到着にしない", !e.arrived && (e.progress ?? 1e9) < 100, "progress \(Int(e.progress ?? -1)) m / \(said.joined(separator: " | "))")

    // 出発点から 500m の所(行きと帰りが同じ道)で始め、出発点へ向かって(帰りと同じ向きに)走り出しても、
    // 帰りの線に付いて「到着」「復路」にしない。行きの線に付き、逆向きと知らせる
    let e3 = NaviEngine(line: loop)
    var said3: [String] = []
    said3 += e3.update(offset(loop, 500, 0), speed: 0, heading: nil, hAcc: 10, time: 0)
    check("周回 出発点から500mで始めても帰りに付かない", (e3.progress ?? 1e9) < half, "progress \(Int(e3.progress ?? -1)) m")
    var m3 = 500.0
    var t3 = 1.0
    while m3 > 100 {
        let br = geoBearing(loop.point(at: m3 + 10), loop.point(at: m3 - 10))
        said3 += e3.update(offset(loop, m3, 0), speed: 12, heading: br, hAcc: 8, time: t3)
        t3 += 1
        m3 -= 12
    }
    check("周回 出発点へ向かっても到着・復路にしない", !e3.arrived && (e3.progress ?? 0) < half && e3.wrongWay,
          "progress \(Int(e3.progress ?? -1)) m wrongWay \(e3.wrongWay) / \(said3.joined(separator: " | "))")

    // そのまま一周すると、最後に到着する
    let r = drive(loop, v: 15)
    check("周回 一周して到着", r.engine.arrived && (r.said.last?.0 ?? 0) > loopLen - 200, "\(Int(r.said.last?.0 ?? -1)) m / \(Int(loopLen)) m")

    // 最初に古い位置(コースの途中)が来てから出発点で走り出しても、最初の案内を読む
    let e2 = NaviEngine(line: loop)
    var said2: [String] = []
    said2 += e2.update(loop.point(at: half * 0.8), speed: 0, heading: nil, hAcc: 10, time: 0)
    var t2 = 1.0
    var m2 = 0.0
    if let first = steps.first(where: { $0.kind != "arrive" }) {
        while m2 < first.at + 100 {
            let br = geoBearing(loop.point(at: max(0, m2 - 10)), loop.point(at: m2 + 10))
            said2 += e2.update(offset(loop, m2, 0), speed: 15, heading: br, hAcc: 8, time: t2)
            t2 += 1
            m2 += 15
        }
        check("位置が戻ったら案内を言い直す", said2.contains { $0.contains(first.text) }, said2.joined(separator: " | "))
    }
}

// 始めたときにコースから 2km 離れている(家がスタート地点から遠い): コースに乗るまでは案内しない・外れたと言わない
if let data = try? Data(contentsOf: URL(fileURLWithPath: args[1]).appendingPathComponent("free.json")),
   let g = try? JSONDecoder().decode(NaviGuideData.self, from: data), let line = NaviLine(guide: g) {
    let e = NaviEngine(line: line)
    var said: [String] = []
    // コースのどこからも 500m 以上離れた、スタート地点のそばの所
    let far = [2000.0, -2000, 3000, -3000, 5000, -5000].map { offset(line, 0, $0) }
        .first { (line.match($0, heading: nil, near: nil)?.off ?? 0) > 500 } ?? offset(line, 0, 2000)
    // 止まったまま、そのあと 20 秒走る(まだコースから離れている)
    for t in 0..<40 {
        let v: Double = t < 20 ? 0 : 10
        said += e.update(far, speed: v, heading: 0, hAcc: 10, time: Double(t))
    }
    check("離れて開始 案内しない", !e.joined && e.progress == nil && e.approach != nil && said.isEmpty, "approach \(Int(e.approach?.off ?? -1)) m / \(said.joined(separator: " | "))")
    // スタート地点に着いたらコースに乗る
    said += e.update(offset(line, 0, 5), speed: 5, heading: nil, hAcc: 10, time: 40)
    let st = e.startText()
    check("離れて開始 スタートで乗る", e.joined && (e.progress ?? 1e9) < 50 && !e.offRoute && st.contains("へ進みます"), st)
    check("方角", NaviSpeech.compass(0) == "北" && NaviSpeech.compass(44) == "北東" && NaviSpeech.compass(-100) == "西" && NaviSpeech.compass(179) == "南", NaviSpeech.compass(-100))
}
// 線を逆向きに走る(温泉などに寄って来た道を引き返した・止まっていたときに頼んだ Apple の経路と逆へ走り出した)。
// 案内の左右が逆になるので、案内はせず、コースなら「逆の向き」と言って外れた扱いにする
if let data = try? Data(contentsOf: URL(fileURLWithPath: args[1]).appendingPathComponent("free.json")),
   let g = try? JSONDecoder().decode(NaviGuideData.self, from: data), let line = NaviLine(guide: g) {
    // 曲がる案内のある所の 1.5km 先から、案内の所を過ぎるまで逆向きに走る
    if let s = line.steps.first(where: { $0.at > 5000 && $0.kind != "arrive" && $0.kind != "free" && line.inFree($0.at) == nil }) {
        func reverse(_ e: NaviEngine) -> [String] {
            var said: [String] = []
            var t = 0.0
            // まず正しい向きに 300m 走って線に乗る
            var m = s.at + 1200
            while m < s.at + 1500 {
                let br = geoBearing(line.point(at: m - 10), line.point(at: m + 10))
                said += e.update(offset(line, m, 0), speed: 12, heading: br, hAcc: 8, time: t)
                t += 1
                m += 12
            }
            said.removeAll()
            // 引き返す
            m = s.at + 1500
            while m > s.at - 300 {
                let br = geoBearing(line.point(at: m + 10), line.point(at: m - 10))
                said += e.update(offset(line, m, 0), speed: 12, heading: br, hAcc: 8, time: t)
                said += e.tick(time: t + 0.5)
                t += 1
                m -= 12
            }
            return said
        }
        let course = NaviEngine(line: line)
        let cs = reverse(course)
        check("逆向き コース", course.offRoute && course.wrongWay && cs.first == "コースと逆の向きに進んでいます" && !cs.contains { $0.contains(s.text) },
              cs.joined(separator: " | "))
        let detour = NaviEngine(line: line, isDetour: true)
        let ds = reverse(detour)
        check("逆向き Apple の経路", detour.wrongWay && !ds.contains { $0.contains(s.text) }, ds.joined(separator: " | "))
        // 向きを直して正しい向きに走れば、また案内する
        var t = 1000.0
        var m = s.at - 600
        var again: [String] = []
        while m < s.at + 50 {
            let br = geoBearing(line.point(at: m - 10), line.point(at: m + 10))
            again += course.update(offset(line, m, 0), speed: 12, heading: br, hAcc: 8, time: t)
            t += 1
            m += 12
        }
        check("逆向き 直したら戻る", !course.wrongWay && !course.offRoute && again.contains("コースに戻りました") && again.contains { $0.contains(s.text) }, again.joined(separator: " | "))
    }
}
// Apple の経路(コースに戻る道)の終わりを「目的地」と言わない
do {
    check("Apple の到着の手順", NaviSpeech.isAppleArrival("目的地に到着") && !NaviSpeech.isAppleArrival("右折して国道16号に入る"), "")
    let a = GeoPoint(lat: 35.4, lon: 139.5), b = GeoPoint(lat: 35.41, lon: 139.5)
    let len = geoDistance(a, b)
    for goal in ["コースに戻る所", "スタート地点"] {
        let line = NaviLine(pts: [a, b], steps: [
            NaviLine.Step(at: len - 120, kind: "apple", angle: 90, text: "右折", road: ""),
            NaviLine.Step(at: len, kind: "arrive", angle: 0, text: goal, road: ""),
        ])
        let e = NaviEngine(line: line, isDetour: true)
        var said: [String] = []
        var m = 0.0
        var t = 0.0
        while m <= len {
            said += e.update(line.point(at: m), speed: 12, heading: 0, hAcc: 8, time: t)
            m += 12
            t += 1
        }
        check("Apple の経路の終わり \(goal)", e.arrived && said.contains { $0.contains(goal) } && !said.contains { $0.contains("目的地") }, said.joined(separator: " | "))
    }
}
// 岬や駅に寄って同じ道を戻る一般道は、経由地で分けて Apple の経路を頼む(分けないと、出る所と戻る所が同じ点なので素通りする)
do {
    let south = GeoPoint(lat: 43.37, lon: 145.81), fork = GeoPoint(lat: 43.38, lon: 145.81), cape = GeoPoint(lat: 43.38, lon: 145.8162), goal = GeoPoint(lat: 43.39, lon: 145.81)
    let a = geoDistance(south, fork), b = a + geoDistance(fork, cape), c = b + geoDistance(cape, fork)
    let course = NaviLine(pts: [south, fork, cape, fork, goal], steps: [
        NaviLine.Step(at: a, kind: "free", angle: 0, text: "ここから一般道の区間", road: ""),
        NaviLine.Step(at: c, kind: "road", angle: 90, text: "右折", road: ""),
        NaviLine.Step(at: c + geoDistance(fork, goal), kind: "arrive", angle: 0, text: "目的地", road: ""),
    ], free: [a...c], via: [cape])
    let legs = course.appleLegs
    check("一般道の途中の経由地で分ける", legs.count == 2 && abs(legs[0].upperBound - b) < 1 && abs(legs[1].lowerBound - b) < 1 && course.endsAtVia(legs[0]) && !course.endsAtVia(legs[1]), "\(legs)")
    let plain = NaviLine(pts: [south, fork, goal], steps: [], free: [a...(a + 500)])
    check("経由地が無ければ分けない", plain.appleLegs.count == 1 && !plain.endsAtVia(plain.appleLegs[0]), "\(plain.appleLegs)")
    // 経由地に停まって戻るあいだ、位置が行きから戻りへ進む
    let e = NaviEngine(line: course)
    var t = 0.0
    var bad = ""
    for m in stride(from: 0.0, through: course.length, by: 10) {
        _ = e.update(course.point(at: m), speed: 10, heading: course.bearing(at: m), hAcc: 8, time: t)
        t += 1
        if abs(m - b) < 5 { for _ in 0..<60 { _ = e.update(cape, speed: 0, heading: nil, hAcc: 8, time: t); t += 1 } }
        if m > b + 60, abs((e.progress ?? 0) - m) > 40 { bad += " \(Int(m)):\(Int(e.progress ?? -1))" }
    }
    check("経由地に寄って戻る", bad.isEmpty && e.arrived, bad)
}
exit(failed ? 1 : 0)
