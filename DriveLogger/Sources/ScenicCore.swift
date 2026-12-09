import Foundation

/// 車窓スポット案内の計算(地図リポジトリの server/scenic.mjs と同じ考え)。
/// - 進行方向とスポットの方位の差から、左右・何時の方向・距離を出す
/// - 標高データで、今いる所からスポットの頂(建物なら屋根)まで間に山が挟まっていないかを調べる。
///   地球の丸みと大気の屈折(係数 0.13)も入れる
/// - 小さい建物は遠くだと見えないので、見かけの高さ(角度)が小さすぎるものは数えない
/// 通信や画面には触らない(tools/sceniccheck で Linux/macOS でも確かめられるように)
enum ScenicCore {
    static let earthR = 6_371_008.8
    static let refractionK = 0.13
    static var rEff: Double { earthR / (1 - refractionK) }

    struct Spot: Codable, Hashable {
        var id: String
        var name: String
        var kind: String
        var lat: Double
        var lon: Double
        var ele: Double?
        var height: Double?
        var wiki: String?
    }

    struct KindInfo {
        var label: String
        var height: Double
        var maxKm: Double
        var minAngle: Double
    }

    static func info(_ kind: String) -> KindInfo {
        switch kind {
        case "peak", "volcano": return KindInfo(label: "山", height: 0, maxKm: 150, minAngle: 0.1)
        case "castle": return KindInfo(label: "城", height: 25, maxKm: 15, minAngle: 0.15)
        case "pagoda": return KindInfo(label: "塔", height: 30, maxKm: 15, minAngle: 0.15)
        case "temple": return KindInfo(label: "寺", height: 15, maxKm: 4, minAngle: 0.2)
        case "shrine": return KindInfo(label: "神社", height: 12, maxKm: 3, minAngle: 0.2)
        case "tower": return KindInfo(label: "塔", height: 50, maxKm: 80, minAngle: 0.1)
        case "dam": return KindInfo(label: "ダム", height: 40, maxKm: 10, minAngle: 0.15)
        case "bridge": return KindInfo(label: "橋", height: 30, maxKm: 6, minAngle: 0.15)
        case "lake": return KindInfo(label: "湖", height: 0, maxKm: 8, minAngle: 0)
        case "waterfall": return KindInfo(label: "滝", height: 30, maxKm: 4, minAngle: 0.15)
        default: return KindInfo(label: "名所", height: 10, maxKm: 3, minAngle: 0.2)
        }
    }

    static func isPeak(_ kind: String) -> Bool { kind == "peak" || kind == "volcano" }

    /// 目の高さ(地面から m)。電車は床が高く、高架も多いので少し高め
    static func eyeHeight(_ mode: String) -> Double {
        switch mode {
        case "train": return 2.5
        case "car": return 1.2
        default: return 1.5
        }
    }

    // MARK: - 球面の計算

    static func dist(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let p1 = lat1 * .pi / 180, p2 = lat2 * .pi / 180
        let dp = p2 - p1, dl = (lon2 - lon1) * .pi / 180
        let a = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
        return 2 * earthR * asin(min(1, sqrt(a)))
    }

    /// 方位(北=0、時計回り、度)
    static func bearing(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let p1 = lat1 * .pi / 180, p2 = lat2 * .pi / 180, dl = (lon2 - lon1) * .pi / 180
        let y = sin(dl) * cos(p2)
        let x = cos(p1) * sin(p2) - sin(p1) * cos(p2) * cos(dl)
        return (atan2(y, x) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
    }

    static func destination(_ lat: Double, _ lon: Double, _ brg: Double, _ d: Double) -> (Double, Double) {
        let p1 = lat * .pi / 180, l1 = lon * .pi / 180, th = brg * .pi / 180, dr = d / earthR
        let p2 = asin(sin(p1) * cos(dr) + cos(p1) * sin(dr) * cos(th))
        let l2 = l1 + atan2(sin(th) * sin(dr) * cos(p1), cos(dr) - sin(p1) * sin(p2))
        return (p2 * 180 / .pi, l2 * 180 / .pi)
    }

    static func wrap180(_ a: Double) -> Double {
        var x = (a + 180).truncatingRemainder(dividingBy: 360)
        if x < 0 { x += 360 }
        return x - 180
    }

    struct Direction: Equatable {
        /// 右が+ の角度
        var rel: Double
        /// 1〜12 時
        var clock: Int
        /// 正面/右前方/右/右後方/真後ろ/左後方/左/左前方
        var side: String
        /// front / right / left / back
        var window: String
    }

    static func relativeDirection(heading: Double, bearing brg: Double) -> Direction {
        let rel = wrap180(brg - heading)
        var clock = Int((rel / 30).rounded()) % 12
        if clock < 0 { clock += 12 }
        if clock == 0 { clock = 12 }
        let a = abs(rel)
        let side: String
        if a <= 15 { side = "正面" }
        else if a >= 165 { side = "真後ろ" }
        else {
            let lr = rel > 0 ? "右" : "左"
            side = a <= 67.5 ? "\(lr)前方" : a < 112.5 ? lr : "\(lr)後方"
        }
        let window = a <= 15 ? "front" : a >= 165 ? "back" : rel > 0 ? "right" : "left"
        return Direction(rel: rel, clock: clock, side: side, window: window)
    }

    // MARK: - 見通し

    struct Sight {
        var d: Double
        /// 手前の地形の線より上に出ている高さ(頂から何 m 下まで見えるか。0 未満なら隠れている)
        var visibleM: Double
        /// 頂の上の余裕(0 未満なら頂は隠れている)
        var clearM: Double
        /// 頂の見上げ角(度)
        var angle: Double
    }

    /// 観測点(標高+目の高さ obsH)からスポットの頂(top m)を見て、間の地形がそれより上に出ていないか
    static func lineOfSight(_ sampler: (Double, Double) -> Double?, obsLat: Double, obsLon: Double, obsH: Double,
                            lat: Double, lon: Double, top: Double) -> Sight {
        let d = dist(obsLat, obsLon, lat, lon)
        if d < 1 { return Sight(d: d, visibleM: top - obsH, clearM: .infinity, angle: 90) }
        let step = max(30, min(200, d / 400))
        // 近くの土手・切り通し・防音壁は DEM で分からないので、近すぎる所は見ない
        let skipNear = 150.0
        let skipFar = 100.0
        // スポット自身の山体(頂から ownR 以内)。「どれだけ見えるか」はこれより手前の地形と比べる
        let ownR = min(3000, d * 0.15)
        let tAngle = (top - obsH - d * d / (2 * rEff)) / d
        let brg = bearing(obsLat, obsLon, lat, lon)
        var maxAll = -Double.infinity
        var maxFore = -Double.infinity
        var x = skipNear
        while x < d - skipFar {
            let (la, lo) = destination(obsLat, obsLon, brg, x)
            if let h = sampler(la, lo), h.isFinite {
                let ang = (h - obsH - x * x / (2 * rEff)) / x
                if ang > maxAll { maxAll = ang }
                if x < d - ownR, ang > maxFore { maxFore = ang }
            }
            x += step
        }
        let clearM = maxAll == -.infinity ? Double.infinity : (tAngle - maxAll) * d
        let visibleM = clearM < 0 ? clearM : maxFore == -.infinity ? top - obsH : (tAngle - maxFore) * d
        return Sight(d: d, visibleM: visibleM, clearM: clearM, angle: atan(tAngle) * 180 / .pi)
    }

    struct Hit {
        var spot: Spot
        var d: Double
        var bearing: Double
        var dir: Direction
        var visibleM: Double
        var apparent: Double
        var score: Double
    }

    /// ある地点・向きで見えるスポット(見かけの大きさ×有名さの順)
    static func visibleSpots(_ sampler: (Double, Double) -> Double?, spots: [Spot],
                             lat: Double, lon: Double, heading: Double, mode: String) -> [Hit] {
        let ground = sampler(lat, lon) ?? 0
        let obsH = ground + eyeHeight(mode)
        var out: [Hit] = []
        for s in spots {
            let inf = info(s.kind)
            let d = dist(lat, lon, s.lat, s.lon)
            if d > inf.maxKm * 1000 { continue }
            let brg = bearing(lat, lon, s.lat, s.lon)
            let dir = relativeDirection(heading: heading, bearing: brg)
            if s.kind == "lake" {
                out.append(Hit(spot: s, d: d, bearing: brg, dir: dir, visibleM: 0, apparent: 0, score: 1 - d / (inf.maxKm * 1000)))
                continue
            }
            let base = sampler(s.lat, s.lon) ?? 0
            let peak = isPeak(s.kind)
            let top = peak ? max(s.ele ?? 0, base) : base + (s.height ?? inf.height)
            // 頂が地平線の下なら山を見るまでもない
            if top - obsH - d * d / (2 * rEff) < 0 { continue }
            let sight = lineOfSight(sampler, obsLat: lat, obsLon: lon, obsH: obsH, lat: s.lat, lon: s.lon, top: top)
            let need = peak ? max(30, d / 1000) : (top - base) / 3
            if sight.visibleM < need { continue }
            let shown = peak ? sight.visibleM : min(sight.visibleM, top - base)
            let apparent = atan(shown / d) * 180 / .pi
            if apparent < inf.minAngle { continue }
            let score = apparent * (s.wiki != nil ? 2 : 1)
            out.append(Hit(spot: s, d: d, bearing: brg, dir: dir, visibleM: sight.visibleM, apparent: apparent, score: score))
        }
        return out.sorted { $0.score > $1.score }
    }

    // MARK: - 文

    static func distanceText(_ d: Double) -> String {
        if d >= 10_000 { return "\(Int((d / 1000).rounded()))キロ" }
        if d >= 1000 { return String(format: "%.1fキロ", d / 1000) }
        return "\(Int((d / 100).rounded()) * 100)メートル"
    }

    /// 案内の声(例: 「右前方 2時の方向に 常念岳、25キロ先」)
    static func speech(_ h: Hit) -> String {
        "\(h.dir.side) \(h.dir.clock)時の方向に \(h.spot.name)、\(distanceText(h.d))先"
    }

    /// 画面の1行(例: 「常念岳 2857m」)
    static func title(_ s: Spot) -> String {
        if isPeak(s.kind), let e = s.ele { return "\(s.name) \(Int(e.rounded()))m" }
        return s.name
    }

    // MARK: - 案内の順番

    /// 見え始めたスポットを1つずつ案内する。案内の間は gap 秒あけ、同じスポットは repeatSec 秒たつまでもう一度言わない。
    /// 見えなくなって forget 秒たったら「見えている」をやめる(次に見えたら改めて案内する)
    struct Announcer {
        var gap: Double = 20
        var repeatSec: Double = 600
        var forget: Double = 60
        /// 1回の見える間に案内する数の上限(山並みで次々に言わないよう、点数の高いものから)
        var maxPerTick = 1
        private(set) var lastSaid = -Double.infinity
        private(set) var saidAt: [String: Double] = [:]
        private(set) var seenAt: [String: Double] = [:]

        init() {}

        /// t 秒の時点で見えているもの(点数順)を渡すと、いま言うものを返す
        mutating func update(t: Double, hits: [Hit]) -> [Hit] {
            for (id, last) in seenAt where t - last > forget { seenAt[id] = nil }
            var fresh: [Hit] = []
            for h in hits {
                let id = h.spot.id
                let wasSeen = seenAt[id] != nil
                seenAt[id] = t
                if wasSeen && saidAt[id] != nil { continue }
                if let s = saidAt[id], t - s < repeatSec { continue }
                fresh.append(h)
            }
            guard t - lastSaid >= gap, !fresh.isEmpty else { return [] }
            let out = Array(fresh.prefix(maxPerTick))
            for h in out { saidAt[h.spot.id] = t }
            lastSaid = t
            return out
        }
    }
}
