// 車窓スポット案内の計算(ScenicCore.swift)を、作った地形で確かめる(CI の macOS で動かす)
//   swiftc -O DriveLogger/Sources/ScenicCore.swift tools/sceniccheck/main.swift -o sceniccheck && ./sceniccheck
// 地図リポジトリの server/scenic.test.mjs と同じ場面
import Foundation

var failed = false
func check(_ label: String, _ ok: Bool, _ detail: String) {
    print("\(ok ? "OK" : "NG") \(label): \(detail)")
    if !ok { failed = true }
}

struct Cone { var lat: Double; var lon: Double; var h: Double; var r: Double }
/// 平らな地面(標高 600m)に円すいの山を置いた標高データ
func terrain(_ cones: [Cone]) -> (Double, Double) -> Double? {
    return { lat, lon in
        var h = 600.0
        for c in cones {
            let dLat = (lat - c.lat) * 111_000
            let dLon = (lon - c.lon) * 111_000 * cos(c.lat * .pi / 180)
            let r = (dLat * dLat + dLon * dLon).squareRoot()
            h = max(h, c.h - r * (c.h - 600) / c.r)
        }
        return h
    }
}

// 左右と時計
do {
    let a = ScenicCore.relativeDirection(heading: 0, bearing: 60)
    check("右前方2時", a.clock == 2 && a.side == "右前方" && a.window == "right", "\(a)")
    let b = ScenicCore.relativeDirection(heading: 90, bearing: 0)
    check("左9時", b.clock == 9 && b.side == "左" && b.window == "left", "\(b)")
    let c = ScenicCore.relativeDirection(heading: 355, bearing: 5)
    check("正面12時", c.clock == 12 && c.side == "正面", "\(c)")
    let d = ScenicCore.relativeDirection(heading: 0, bearing: 200)
    check("左後方7時", d.clock == 7 && d.side == "左後方", "\(d)")
}

let (plat, plon) = ScenicCore.destination(36.2, 137.9, 270, 25000)
// 見通し
do {
    let s = terrain([Cone(lat: plat, lon: plon, h: 2800, r: 6000)])
    let r = ScenicCore.lineOfSight(s, obsLat: 36.2, obsLon: 137.9, obsH: 601.2, lat: plat, lon: plon, top: 2800)
    check("間に何もなければ見える", r.visibleM > 800, "\(Int(r.visibleM))m")
    let (blat, blon) = ScenicCore.destination(36.2, 137.9, 270, 3000)
    let s2 = terrain([Cone(lat: plat, lon: plon, h: 2800, r: 6000), Cone(lat: blat, lon: blon, h: 1400, r: 1500)])
    let r2 = ScenicCore.lineOfSight(s2, obsLat: 36.2, obsLon: 137.9, obsH: 601.2, lat: plat, lon: plon, top: 2800)
    check("手前の尾根で隠れる", r2.visibleM < 0, "\(Int(r2.visibleM))m")
    let (flat, flon) = ScenicCore.destination(36.2, 137.9, 90, 140_000)
    let r3 = ScenicCore.lineOfSight({ _, _ in 0 }, obsLat: 36.2, obsLon: 137.9, obsH: 1.2, lat: flat, lon: flon, top: 800)
    check("140km 先の 800m は丸みで沈む", r3.visibleM < 0, "\(Int(r3.visibleM))m")
}

// 見えるスポット
do {
    let (tlat, tlon) = ScenicCore.destination(36.2, 137.9, 90, 2000)
    let (flat, flon) = ScenicCore.destination(36.2, 137.9, 90, 12000)
    let spots = [
        ScenicCore.Spot(id: "p", name: "常念岳", kind: "peak", lat: plat, lon: plon, ele: 2857, height: nil, wiki: "ja:常念岳"),
        ScenicCore.Spot(id: "c", name: "松本城", kind: "castle", lat: tlat, lon: tlon, ele: nil, height: 30, wiki: "ja:松本城"),
        ScenicCore.Spot(id: "t", name: "遠い寺", kind: "temple", lat: flat, lon: flon, ele: nil, height: nil, wiki: nil),
    ]
    let s = terrain([Cone(lat: plat, lon: plon, h: 2857, r: 6000)])
    let v = ScenicCore.visibleSpots(s, spots: spots, lat: 36.2, lon: 137.9, heading: 0, mode: "car")
    let by = Dictionary(uniqueKeysWithValues: v.map { ($0.spot.id, $0) })
    check("山は左", by["p"]?.dir.side == "左", by["p"].map { $0.dir.side } ?? "なし")
    check("城は右", by["c"]?.dir.side == "右", by["c"].map { $0.dir.side } ?? "なし")
    check("遠い寺は数えない", by["t"] == nil, "\(by["t"] != nil)")
    if let p = by["p"] {
        check("案内の文", ScenicCore.speech(p) == "左 9時の方向に 常念岳、25キロ先", ScenicCore.speech(p))
    }
    // 案内の順番: 3回続けて(30秒)見えたら1つずつ、60秒あける。前に言ったものは20分言わない
    var a = ScenicCore.Announcer()
    check("1・2回目に見えただけでは言わない", a.update(t: 0, hits: v).isEmpty && a.update(t: 15, hits: v).isEmpty, "")
    let third = a.update(t: 30, hits: v)
    check("3回続けて見えたら点数の高い1つ", third.count == 1, third.map { $0.spot.name }.joined(separator: ","))
    let between = [45.0, 60, 75].flatMap { a.update(t: $0, hits: v) }
    check("60秒たつまで次は言わない", between.isEmpty, "\(between.count)")
    let next = a.update(t: 90, hits: v)
    check("次は2つ目", next.count == 1 && next[0].spot.id != third.first?.spot.id, next.map { $0.spot.name }.joined(separator: ","))
    let later = stride(from: 105.0, through: 600, by: 15).flatMap { a.update(t: $0, hits: v) }
    check("言ったものは20分言わない", later.isEmpty, later.map { $0.spot.name }.joined(separator: ","))
    var c = ScenicCore.Announcer()
    _ = c.update(t: 0, hits: v); _ = c.update(t: 15, hits: v)
    check("途切れたら数え直す", c.update(t: 60, hits: v).isEmpty, "")
    // 後ろ(真後ろの向き)は言わない
    var b = ScenicCore.Announcer()
    let back = ScenicCore.visibleSpots(s, spots: spots, lat: 36.2, lon: 137.9, heading: 90, mode: "car").filter { $0.spot.id == "p" }
    let saidBack = [0.0, 15, 30, 45].flatMap { b.update(t: $0, hits: back) }
    check("真後ろの山は言わない", saidBack.isEmpty, back.first.map { $0.dir.side } ?? "なし")
}

// 暗さ(12/9 松本の日の入りは 16:33 ごろ)と峰のまとめ
do {
    func alt(_ h: Int, _ m: Int) -> Double {
        var c = DateComponents(); c.year = 2026; c.month = 12; c.day = 9; c.hour = h; c.minute = m
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return ScenicCore.sunAltitude(t: cal.date(from: c)!.timeIntervalSince1970, lat: 36.23, lon: 137.96)
    }
    check("15時は明るい", alt(15, 0) > 5, String(format: "%.1f", alt(15, 0)))
    check("16:35 は日の入りごろ", abs(alt(16, 35)) < 1.5, String(format: "%.1f", alt(16, 35)))
    check("18:30 は暗い", alt(18, 30) < -15, String(format: "%.1f", alt(18, 30)))
    let m = ScenicCore.mergePeaks([
        ScenicCore.Spot(id: "1", name: "剣ヶ峰", kind: "peak", lat: 35.3606, lon: 138.7274, ele: 3776, height: nil, wiki: "ja:剣ヶ峰"),
        ScenicCore.Spot(id: "2", name: "富士山", kind: "peak", lat: 35.3628, lon: 138.731, ele: 3776, height: nil, wiki: "ja:富士山"),
        ScenicCore.Spot(id: "3", name: "白山岳", kind: "peak", lat: 35.367, lon: 138.732, ele: 3756, height: nil, wiki: nil),
        ScenicCore.Spot(id: "4", name: "宝永山", kind: "peak", lat: 35.3256, lon: 138.7139, ele: 2693, height: nil, wiki: "ja:宝永山"),
        ScenicCore.Spot(id: "5", name: "槍ヶ岳", kind: "peak", lat: 36.3420, lon: 137.6476, ele: 3180, height: nil, wiki: "ja:槍ヶ岳"),
        ScenicCore.Spot(id: "6", name: "南岳", kind: "peak", lat: 36.3239, lon: 137.6430, ele: 3033, height: nil, wiki: "ja:南岳"),
    ])
    check("富士山の峰は1つに・槍ヶ岳と南岳は別", m.map { $0.name }.sorted() == ["南岳", "宝永山", "富士山", "槍ヶ岳"].sorted(), m.map { $0.name }.joined(separator: ","))
    check("残した峰の標高はその峰のまま", m.first { $0.name == "富士山" }?.ele == 3776, "")
    check("大きい山ほど有名さが上", ScenicCore.fame(m[0]) > 10 && ScenicCore.fame(ScenicCore.Spot(id: "t", name: "寺", kind: "temple", lat: 0, lon: 0, ele: nil, height: nil, wiki: "x")) < 1, "\(ScenicCore.fame(m[0]))")
}

check("同じ名前の山は記事名で", ScenicCore.spokenName(ScenicCore.Spot(id: "k", name: "駒ヶ岳", kind: "peak", lat: 0, lon: 0, ele: 2967, height: nil, wiki: "ja:甲斐駒ヶ岳")) == "甲斐駒ヶ岳"
      && ScenicCore.spokenName(ScenicCore.Spot(id: "f", name: "富士山", kind: "peak", lat: 0, lon: 0, ele: 3776, height: nil, wiki: "ja:富士山")) == "富士山", "")
check("距離の言い方", ScenicCore.distanceText(25_300) == "25キロ" && ScenicCore.distanceText(3_840) == "3.8キロ" && ScenicCore.distanceText(640) == "600メートル", ScenicCore.distanceText(3_840))
exit(failed ? 1 : 0)
