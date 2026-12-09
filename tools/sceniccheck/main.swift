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
    // 案内の順番: 最初の1回だけ言い、見え続けている間は言わない。20秒あける
    var a = ScenicCore.Announcer()
    let first = a.update(t: 0, hits: v)
    check("最初は点数の高い1つ", first.count == 1, first.map { $0.spot.name }.joined(separator: ","))
    let second = a.update(t: 15, hits: v)
    check("20秒たつまで次は言わない", second.isEmpty, "\(second.count)")
    let third = a.update(t: 30, hits: v)
    check("次は2つ目", third.count == 1 && third[0].spot.id != first[0].spot.id, third.map { $0.spot.name }.joined(separator: ","))
    let fourth = a.update(t: 60, hits: v)
    check("見え続けているものはもう言わない", fourth.isEmpty, fourth.map { $0.spot.name }.joined(separator: ","))
    _ = a.update(t: 700, hits: [])
    let again = a.update(t: 800, hits: v)
    check("見えなくなって10分たてばまた言う", again.count == 1, "\(again.count)")
}

check("距離の言い方", ScenicCore.distanceText(25_300) == "25キロ" && ScenicCore.distanceText(3_840) == "3.8キロ" && ScenicCore.distanceText(640) == "600メートル", ScenicCore.distanceText(3_840))
exit(failed ? 1 : 0)
