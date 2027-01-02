import Foundation

// ナビ(コースの音声案内)の計算。位置からコースのどこにいるかを求め、曲がる所の手前で読み上げる文を作る。
// 画面・位置・音には触らない(Foundation だけ)ので、tools/navicheck で走行をまねて確かめられる。
// コースのデータは地図(national-route-conquest-map)の src/naviGuide.ts が作り、MiniPC の /api/navi/guide から受け取る。

/// 地図が作る案内のデータ(/api/navi/guide)
struct NaviGuideData: Codable {
    struct Maneuver: Codable {
        /// pts の添字
        var i: Int
        /// コースの最初からの距離(m)
        var at: Double
        /// turn / road / enterExp / jct / exitExp / free / arrive
        var kind: String
        /// 曲がる角度(右がプラス)
        var angle: Double
        /// 読み上げる文(「300メートル先、」は前に付ける)
        var text: String
        /// その先の道の名前
        var road: String
        /// 交差点の手前の車線(OSM の turn:lanes。進む向きの左から「|」区切り、1つの車線の向きは「;」区切り)。データにある所だけ
        var lanes: String? = nil
        /// lanes のうち、この案内で進むのに使える車線(左から 0 始まり)
        var use: [Int]? = nil
    }
    struct RoadMark: Codable {
        var i: Int
        var name: String
    }
    var v: Int
    var name: String
    var length: Double
    /// [緯度, 経度, 緯度, 経度, ...]
    var pts: [Double]
    var man: [Maneuver]
    var roads: [RoadMark]
    /// 一般道(データにない道)の区間 [始めの添字, 終わりの添字]
    var free: [[Int]]
    /// 高速道路の区間
    var exp: [[Int]]
    var savedAt: String?
    /// 経由地 [[緯度, 経度], ...](地図で置いた点のうち、出発と到着を除いたもの)。
    /// 案内のデータには無いので、アプリが受け取るときにコースの一覧の点から足す。前の版で受け取ったものは nil
    var via: [[Double]]? = nil
    /// pts の各点に着くまでの秒数(地図が出発日時・自分の走行ログの速さ・休憩から見積もったもの)。古いデータは nil
    var ts: [Double]? = nil
    /// 全体の秒数。古いデータは nil
    var total: Double? = nil
}

struct GeoPoint: Equatable {
    var lat: Double
    var lon: Double
}

/// 2点の距離(m)。短い距離用の近似
func geoDistance(_ a: GeoPoint, _ b: GeoPoint) -> Double {
    let x = (b.lon - a.lon) * 111_320 * cos((a.lat + b.lat) / 2 * .pi / 180)
    let y = (b.lat - a.lat) * 110_950
    return (x * x + y * y).squareRoot()
}

/// a から b への方位(度。北が 0、東が 90)
func geoBearing(_ a: GeoPoint, _ b: GeoPoint) -> Double {
    let x = (b.lon - a.lon) * cos((a.lat + b.lat) / 2 * .pi / 180)
    let y = b.lat - a.lat
    return atan2(x, y) * 180 / .pi
}

/// 角度の差(-180〜180)
func angleDiff(_ a: Double, _ b: Double) -> Double {
    var d = (a - b).truncatingRemainder(dividingBy: 360)
    if d > 180 { d -= 360 }
    if d < -180 { d += 360 }
    return d
}

/// 案内する線(コース、または Apple の経路)と、その上の案内
struct NaviLine {
    struct Step {
        /// 線の最初からの距離(m)
        var at: Double
        var kind: String
        var angle: Double
        var text: String
        var road: String
        /// 交差点の手前の車線(左から。1つの車線の向きは「;」区切り: "left", "through;right" など)。無ければ空
        var lanes: [String] = []
        /// lanes のうち、進むのに使える車線の添字
        var use: [Int] = []
    }
    let pts: [GeoPoint]
    /// 各点の、線の最初からの距離(m)
    let acc: [Double]
    let steps: [Step]
    /// 道の名前が変わる所(距離 m, 名前)
    let roads: [(at: Double, name: String)]
    /// 一般道の区間(距離 m)
    let free: [ClosedRange<Double>]
    let exp: [ClosedRange<Double>]
    /// 経由地の、線の最初からの距離(m。順番どおり)
    let via: [Double]
    /// 各点に着くまでの秒数(acc と同じ数)。地図の見積もりが無ければ道の種類の目安(NaviLine.defaultTimes)
    let times: [Double]
    /// times が地図の見積もり(出発日時・自分の走行ログの速さ)か
    let timesFromMap: Bool
    /// 線の上のカーブ(ふつうの道は半径が NaviCurve.findRadius 以下、高速道路は expFindRadius 以下の所。交差点で曲がる所・一般道の区間は除く)
    private(set) var curves: [NaviCurve] = []

    var length: Double { acc.last ?? 0 }
    /// 全体の秒数
    var totalTime: Double { times.last ?? 0 }

    init(pts: [GeoPoint], steps: [Step], roads: [(at: Double, name: String)] = [], free: [ClosedRange<Double>] = [], exp: [ClosedRange<Double>] = [], via: [GeoPoint] = [], times: [Double]? = nil) {
        self.pts = pts
        var acc: [Double] = [0]
        for k in pts.indices.dropFirst() { acc.append(acc[k - 1] + geoDistance(pts[k - 1], pts[k])) }
        self.acc = acc
        self.steps = steps.sorted { $0.at < $1.at }
        self.roads = roads
        self.free = free
        self.exp = exp
        self.via = NaviLine.place(via, pts: pts, acc: acc)
        if let t = times, t.count == pts.count, zip(t, t.dropFirst()).allSatisfy({ $0.0 <= $0.1 }) {
            self.times = t
            timesFromMap = true
        } else {
            self.times = NaviLine.defaultTimes(acc: acc, free: free, exp: exp)
            timesFromMap = false
        }
        // 交差点で曲がる案内の所のカーブは出さない(道なりで道の名前が変わるだけの所は出す)
        let skipAt = self.steps.filter { $0.kind != "arrive" && ($0.kind != "road" || abs($0.angle) >= 25) }.map(\.at)
        let road = NaviCurve.find(pts: pts, acc: acc, skip: free + exp, skipAt: skipAt)
        // 高速道路は緩いカーブまで、長めに測って探す。分かれ道がカーブの途中にあっても出す
        let fast = exp.isEmpty ? [] : NaviCurve.findExp(pts: pts, acc: acc, exp: exp, skip: free, skipAt: skipAt)
            .filter { c in !road.contains { $0.start < c.end && $0.end > c.start } }
        curves = (road + fast).sorted { $0.start < $1.start }
    }

    /// m より先(m がカーブの中ならそのカーブ)の、案内に出すカーブ。within m より先なら nil
    func nextCurve(after m: Double, within: Double = 600) -> NaviCurve? {
        curves.first { $0.end > m && $0.shown }.flatMap { $0.start - m <= within ? $0 : nil }
    }

    /// カーブ c のすぐ後(出口から gap m 以内。指定がなければ 150m、高速道路は 300m)に続く、案内に出すカーブ(S字・つづら折り)
    func curve(after c: NaviCurve, gap: Double? = nil) -> NaviCurve? {
        let gap = gap ?? (c.onExp ? 300 : 150)
        return curves.first { $0.start >= c.end - 1 && $0.shown }.flatMap { $0.start - c.end <= gap ? $0 : nil }
    }

    /// 地図の見積もりが無いときの秒数: 高速道路 80km/h・一般道(点線)25km/h・ほか 38km/h
    static func defaultTimes(acc: [Double], free: [ClosedRange<Double>], exp: [ClosedRange<Double>]) -> [Double] {
        var out: [Double] = [0]
        for k in acc.indices.dropFirst() {
            let mid = (acc[k - 1] + acc[k]) / 2
            let kmh = exp.contains { $0.contains(mid) } ? 80.0 : free.contains { $0.contains(mid) } ? 25.0 : 38.0
            out.append(out[k - 1] + (acc[k] - acc[k - 1]) / (kmh / 3.6))
        }
        return out
    }

    /// 線の最初から m の所に着くまでの秒数
    func time(at m: Double) -> Double {
        guard acc.count >= 2 else { return 0 }
        if m <= 0 { return 0 }
        if m >= length { return totalTime }
        var lo = 0, hi = acc.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if acc[mid] <= m { lo = mid } else { hi = mid }
        }
        let seg = acc[hi] - acc[lo]
        let f = seg > 0 ? (m - acc[lo]) / seg : 0
        return times[lo] + (times[hi] - times[lo]) * f
    }

    /// from m から to m までにかかる秒数
    func duration(from: Double, to: Double) -> Double { max(0, time(at: to) - time(at: from)) }

    /// 経由地を線の上に置く(順番に、前の経由地より先でいちばん近い所)
    static func place(_ via: [GeoPoint], pts: [GeoPoint], acc: [Double]) -> [Double] {
        guard pts.count >= 2 else { return [] }
        var out: [Double] = []
        var from = 0
        for v in via {
            let cosLat = cos(v.lat * .pi / 180)
            var best: (at: Double, off: Double, k: Int)?
            for k in from..<(pts.count - 1) {
                let a = pts[k], b = pts[k + 1]
                let ax = (a.lon - v.lon) * 111_320 * cosLat, ay = (a.lat - v.lat) * 110_950
                let bx = (b.lon - v.lon) * 111_320 * cosLat, by = (b.lat - v.lat) * 110_950
                let dx = bx - ax, dy = by - ay
                let len2 = dx * dx + dy * dy
                let t = len2 < 1e-6 ? 0 : max(0, min(1, -(ax * dx + ay * dy) / len2))
                let off = ((ax + t * dx) * (ax + t * dx) + (ay + t * dy) * (ay + t * dy)).squareRoot()
                if best == nil || off < best!.off - 1 { best = (at: acc[k] + t * (acc[k + 1] - acc[k]), off: off, k: k) }
            }
            // 道筋から 2km 以上離れた点(置き損ね)は数えない
            guard let b = best, b.off < 2000 else { continue }
            out.append(b.at)
            from = b.k
        }
        return out
    }

    /// m より先の次の経由地(何番目か・距離 m)。無ければ nil
    func nextVia(after m: Double) -> (index: Int, at: Double)? {
        guard let k = via.firstIndex(where: { $0 > m + 30 }) else { return nil }
        return (k, via[k])
    }

    /// 地図の案内のデータから作る。点が 2 つ未満なら nil
    init?(guide g: NaviGuideData) {
        var pts: [GeoPoint] = []
        var k = 0
        while k + 1 < g.pts.count {
            pts.append(GeoPoint(lat: g.pts[k], lon: g.pts[k + 1]))
            k += 2
        }
        guard pts.count >= 2 else { return nil }
        var acc: [Double] = [0]
        for j in pts.indices.dropFirst() { acc.append(acc[j - 1] + geoDistance(pts[j - 1], pts[j])) }
        let at = { (i: Int) -> Double in acc[max(0, min(acc.count - 1, i))] }
        let steps = g.man.map { m -> Step in
            let lanes = (m.lanes ?? "").split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            let ok = lanes.count >= 2
            return Step(at: at(m.i), kind: m.kind, angle: m.angle, text: NaviSpeech.clean(m.text), road: NaviSpeech.clean(m.road),
                        lanes: ok ? lanes : [], use: ok ? (m.use ?? []).filter { $0 >= 0 && $0 < lanes.count }.sorted() : [])
        }
        let ranges = { (list: [[Int]]) -> [ClosedRange<Double>] in
            list.compactMap { r -> ClosedRange<Double>? in r.count == 2 && at(r[0]) <= at(r[1]) ? at(r[0])...at(r[1]) : nil }
        }
        let via = (g.via ?? []).compactMap { v -> GeoPoint? in v.count == 2 ? GeoPoint(lat: v[0], lon: v[1]) : nil }
        self.init(pts: pts, steps: steps, roads: g.roads.map { (at: at($0.i), name: NaviSpeech.clean($0.name)) }, free: ranges(g.free), exp: ranges(g.exp), via: via, times: g.ts)
    }

    /// 線の最初から m の位置
    func point(at m: Double) -> GeoPoint {
        guard let last = pts.last else { return GeoPoint(lat: 0, lon: 0) }
        if m <= 0 { return pts[0] }
        if m >= length { return last }
        var lo = 0
        var hi = acc.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if acc[mid] <= m { lo = mid } else { hi = mid }
        }
        let t = (m - acc[lo]) / max(1e-9, acc[hi] - acc[lo])
        return GeoPoint(lat: pts[lo].lat + (pts[hi].lat - pts[lo].lat) * t, lon: pts[lo].lon + (pts[hi].lon - pts[lo].lon) * t)
    }

    /// m の所の線の向き(前後 10m)
    func bearing(at m: Double) -> Double {
        geoBearing(point(at: max(0, m - 10)), point(at: min(length, m + 10)))
    }

    /// m の所の道の名前
    func road(at m: Double) -> String {
        var name = ""
        for r in roads where r.at <= m + 1 { name = r.name }
        return name
    }

    /// Apple の経路を頼む一般道の区間。途中に経由地(岬や駅に寄って同じ道を戻る、など)があればそこで分ける。
    /// 分けないと、出る所と戻る所が同じ点なので、経由地に寄らずに素通りする経路になる。
    /// 短い区間(300m 以下)は線のままでも迷わないので入れない
    var appleLegs: [ClosedRange<Double>] {
        free.flatMap { f -> [ClosedRange<Double>] in
            var out: [ClosedRange<Double>] = []
            var from = f.lowerBound
            for v in via where v > from + 30 && v < f.upperBound - 30 {
                out.append(from...v)
                from = v
            }
            out.append(from...f.upperBound)
            return out
        }.filter { $0.upperBound - $0.lowerBound > 300 }
    }

    /// 区間の終わりが、一般道の途中の経由地か(そこまで行って、先の区間はあらためて頼む)
    func endsAtVia(_ leg: ClosedRange<Double>) -> Bool {
        via.contains { abs($0 - leg.upperBound) < 1 } && free.contains { $0.lowerBound <= leg.upperBound && $0.upperBound > leg.upperBound + 1 }
    }

    func inFree(_ m: Double) -> ClosedRange<Double>? { free.first { $0.contains(m) } }

    struct Match {
        /// 線の最初からの距離(m)
        var at: Double
        /// 線からの距離(m)
        var off: Double
        /// 進む向きが線の向きと逆(120 度より違う)。向きがわからないときは false
        var against = false
    }

    /// 位置に近い線上の点。near(前回の距離)があればその前後を先に探し、heading(進む向き)と逆向きの所は避ける。
    /// near がない(最初の位置)ときは、いちばん近い所と大差ない(+40m 以内)なかでいちばん手前を選ぶ。
    /// 出発と到着が同じ周回コースで、家の前で始めたのに到着の所と取り違えないように
    /// before があれば、線の最初からその距離までの所だけを探す(near が無いときの探し方)
    func match(_ p: GeoPoint, heading: Double?, near: Double?, before: Double? = nil) -> Match? {
        guard pts.count >= 2 else { return nil }
        let cosLat = cos(p.lat * .pi / 180)
        func search(_ range: Range<Int>, earliest: Bool = false) -> (Match, Double)? {
            var best: (Match, Double)?
            var cands: [(Match, Double)] = []
            for k in range {
                let a = pts[k], b = pts[k + 1]
                let ax = (a.lon - p.lon) * 111_320 * cosLat, ay = (a.lat - p.lat) * 110_950
                let bx = (b.lon - p.lon) * 111_320 * cosLat, by = (b.lat - p.lat) * 110_950
                let dx = bx - ax, dy = by - ay
                let len2 = dx * dx + dy * dy
                let t = len2 < 1e-6 ? 0 : max(0, min(1, -(ax * dx + ay * dy) / len2))
                let off = ((ax + t * dx) * (ax + t * dx) + (ay + t * dy) * (ay + t * dy)).squareRoot()
                var score = off
                var against = false
                if let h = heading, len2 > 1 {
                    let segBearing = atan2(dx, dy) * 180 / .pi
                    let diff = abs(angleDiff(h, segBearing))
                    if diff > 100 { score += 150 }
                    against = diff > 120
                }
                let m = Match(at: acc[k] + t * (acc[k + 1] - acc[k]), off: off, against: against)
                if earliest { cands.append((m, score)) }
                if best == nil || score < best!.1 { best = (m, score) }
            }
            if earliest, let b = best {
                var pick = b
                for c in cands where c.1 <= b.1 + 40 && c.0.at < pick.0.at { pick = c }
                return pick
            }
            return best
        }
        let segs = pts.count - 1
        if let n = near {
            var lo = 0
            // near の 300m 手前から 3km 先まで
            while lo < segs && acc[lo + 1] < n - 300 { lo += 1 }
            var hi = lo
            while hi < segs && acc[hi] <= n + 3000 { hi += 1 }
            if hi > lo, let r = search(lo..<hi), r.1 < 60 { return r.0 }
        }
        var end = segs
        if let b = before { while end > 1 && acc[end - 1] >= b { end -= 1 } }
        return search(0..<end, earliest: near == nil)?.0
    }

    /// 出発と到着が近い(1km 以内)周回コース
    var isLoop: Bool {
        guard let a = pts.first, let b = pts.last else { return false }
        return geoDistance(a, b) < 1000
    }
}

/// コースの上のカーブ(山道やカーブの多い高速道路で、次のカーブの半径と目安の速さを画面に出す)。
/// 地図の道筋の点(曲がり角の点)ごとの向きの変わり方から半径を求める。点が 1 つずつの角でなく、
/// 30m 以上の長さで向きの変わった量を見るので、道のデータの点の細かさに左右されにくい
struct NaviCurve: Equatable {
    /// 入口・出口・いちばんきつい所(線の最初からの距離 m)
    var start: Double
    var end: Double
    var apex: Double
    /// 曲がる量(度。右がプラス)
    var angle: Double
    /// いちばんきつい所の半径(m)
    var radius: Double
    /// 高速道路の区間のカーブか
    var onExp = false

    /// 目安の速さで回ったときの横G。区間採点のカーブの「小ささ」はこれ以下で満点(SegmentEval の size 0.15〜0.35G)、
    /// 運転評価がカーブとして数え始めるのもこの横G(SegmentEval の curveG)
    static let targetG = 0.15
    /// カーブとして拾う半径(これより緩い所は道なり)
    static let findRadius = 250.0
    /// 画面に出す半径(これより緩いカーブは出さない)
    static let showRadius = 150.0
    /// 半径を測る長さ(m)。点の受け持つ長さがこれより短いときは、前後の点まで広げて測る
    static let window = 15.0
    /// 曲がる量がこれより小さいものはカーブとしない(度)
    static let minAngle = 20.0
    /// 交差点などの案内からこの距離以内のカーブは出さない(m)
    static let skipNear = 40.0
    /// 高速道路: 画面に出す半径。R400 の目安は 85 km/h で、中国道・首都高のようなカーブの多い道では出て、
    /// 新東名のような緩い道では出ない(全国の高速道路のデータで、中国道は 10km に 2 か所ほど、東名は 0.3 か所、新東名は 0)
    static let expShowRadius = 400.0
    /// 高速道路: 拾う半径・測る長さ・曲がる量
    static let expFindRadius = 600.0
    static let expWindow = 30.0
    static let expMinAngle = 15.0
    /// 高速道路: 1 つの点でこれより大きく向きが変わるのは道の形ではない(古いコースの、つなぎ目の折り返し)ので除く(度)
    static let expMaxKink = 80.0

    var isRight: Bool { angle > 0 }
    /// 画面に出すか
    var shown: Bool { radius <= (onExp ? NaviCurve.expShowRadius : NaviCurve.showRadius) }

    /// 横G g で半径 r を回る速さ(km/h)
    static func speed(radius r: Double, g: Double = targetG) -> Double {
        (g * 9.80665 * r).squareRoot() * 3.6
    }

    /// 画面に出す目安の速さ(km/h。5 km/h 刻みで切り下げ、最低 10)
    var targetKmh: Int { max(10, Int(NaviCurve.speed(radius: radius) / 5) * 5) }

    /// 画面に出す半径(100m 未満は 5m、以上は 10m 刻み)
    var radiusLabel: String {
        let step = radius < 100 ? 5.0 : 10.0
        return "R\(Int(max(step, (radius / step).rounded() * step)))"
    }

    /// 「右カーブ R45」
    var label: String { "\(isRight ? "右" : "左")カーブ \(radiusLabel)" }

    /// 線の点から、ふつうの道のカーブを探す。skip の区間の中と、skipAt(交差点の案内の所)の近くのものは除く
    static func find(pts: [GeoPoint], acc: [Double], skip: [ClosedRange<Double>] = [], skipAt: [Double] = []) -> [NaviCurve] {
        search(pts: pts, acc: acc, findRadius: findRadius, window: window, minAngle: minAngle).filter { c in
            !skip.contains { $0.contains(c.apex) } && !skipAt.contains { $0 >= c.start - skipNear && $0 <= c.end + skipNear }
        }
    }

    /// 高速道路の区間(exp)のカーブ。skipAt(分かれ道・出入口の案内の所)は、いちばんきつい所がその近くのものだけ除く
    /// (分かれ道がカーブの途中にあるのはふつうなので)
    static func findExp(pts: [GeoPoint], acc: [Double], exp: [ClosedRange<Double>], skip: [ClosedRange<Double>] = [], skipAt: [Double] = []) -> [NaviCurve] {
        search(pts: pts, acc: acc, findRadius: expFindRadius, window: expWindow, minAngle: expMinAngle, maxKink: expMaxKink).filter { c in
            exp.contains { $0.contains(c.apex) } && !skip.contains { $0.contains(c.apex) } && !skipAt.contains { abs($0 - c.apex) <= skipNear }
        }.map { c in
            var c = c
            c.onExp = true
            return c
        }
    }

    private static func search(pts: [GeoPoint], acc: [Double], findRadius: Double, window: Double, minAngle: Double, maxKink: Double = 360) -> [NaviCurve] {
        let n = pts.count
        guard n >= 3 else { return [] }
        // 点ごとの向きの変わり(ラジアン。右がプラス)と、その点が受け持つ長さ(前後の線の半分ずつ)
        var turn = [Double](repeating: 0, count: n)
        var len = [Double](repeating: 0, count: n)
        var prev: Int? = nil
        for k in 1..<(n - 1) {
            let a = prev ?? k - 1
            guard acc[k] - acc[a] > 0.5, acc[k + 1] - acc[k] > 0.5 else { continue }
            turn[k] = angleDiff(geoBearing(pts[k], pts[k + 1]), geoBearing(pts[a], pts[k])) * .pi / 180
            // 前後の線の短いほう(まっすぐな長い線とつながる端の点が、長い線の分まで受け持たないように)
            len[k] = min(acc[k] - acc[a], acc[k + 1] - acc[k])
            prev = k
        }
        // 点ごとの半径: 向きの変わりを、その点の受け持つ長さで割る。長さが window m に足りなければ、近いほうの隣の点から
        // 足りない長さの割合だけ向きの変わりを足す(点の間が細かい所で、1 つの点の小さなずれを急なカーブと取り違えないように)
        var radius = [Double](repeating: .infinity, count: n)
        var sign = [Double](repeating: 0, count: n)
        for k in 1..<(n - 1) where len[k] > 0 && turn[k] != 0 {
            var lo = k, hi = k
            var l = len[k], t = turn[k]
            while l < window - 1e-9 {
                let left = lo > 1 ? acc[k] - acc[lo - 1] : Double.infinity
                let right = hi < n - 2 ? acc[hi + 1] - acc[k] : Double.infinity
                if left == .infinity && right == .infinity { break }
                let j: Int
                if left <= right { lo -= 1; j = lo } else { hi += 1; j = hi }
                guard len[j] > 0 else { continue }
                let f = min(1, (window - l) / len[j])
                l += len[j] * f
                t += turn[j] * f
            }
            if abs(t) > 1e-6 {
                radius[k] = l / abs(t)
                sign[k] = t > 0 ? 1 : -1
            }
        }
        // 半径が findRadius 以下で向きが同じ点をつなぐ(間の 20m 以内のまっすぐな所はつなぐ)
        var out: [NaviCurve] = []
        var k = 1
        while k < n - 1 {
            guard radius[k] <= findRadius else { k += 1; continue }
            let s = sign[k]
            var first = k, last = k
            var j = k + 1
            while j < n - 1 {
                if radius[j] <= findRadius && sign[j] == s {
                    last = j
                } else if acc[j] - acc[last] > 20 || (radius[j] <= findRadius && sign[j] != s) {
                    break
                }
                j += 1
            }
            k = last + 1
            var ang = 0.0
            var apex = first
            var kink = 0.0
            for i in first...last {
                ang += turn[i]
                kink = max(kink, abs(turn[i]) * 180 / .pi)
                if radius[i] < radius[apex] { apex = i }
            }
            let deg = ang * 180 / .pi
            guard abs(deg) >= minAngle, deg * s > 0, kink <= maxKink else { continue }
            // 入口・出口は端の点から半分の線まで(長いまっすぐな線が続くときは window の半分まで)
            out.append(NaviCurve(start: acc[first] - min(len[first], window) / 2, end: acc[last] + min(len[last], window) / 2,
                                 apex: acc[apex], angle: deg, radius: radius[apex]))
        }
        return out
    }
}

/// 読み上げの文に使う距離
enum NaviSpeech {
    /// 道の名前が2回続くもの(「神奈川県道40号神奈川県道40号横浜厚木線」。都道府県道のデータの名前にある)を1回にする
    static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: "([^、]+?[都道府県]道[0-9]+号)\\1", with: "$1", options: .regularExpression)
    }

    /// 使う車線を声で言う(「いちばん右の車線」「左側の車線」「左から2番目の車線」)。
    /// 全部の車線が使える・使える車線がわからない・飛び飛びのときは空
    static func laneHint(count n: Int, use: [Int]) -> String {
        let u = Array(Set(use)).sorted()
        guard n >= 2, let first = u.first, let last = u.last, u.count < n, last - first + 1 == u.count, first >= 0, last < n else { return "" }
        if first == 0 { return u.count == 1 ? "いちばん左の車線" : "左側の車線" }
        if last == n - 1 { return u.count == 1 ? "いちばん右の車線" : "右側の車線" }
        if u.count == 1 { return "左から\(first + 1)番目の車線" }
        return "真ん中の車線"
    }

    static func distance(_ m: Double) -> String {
        if m >= 950 {
            let km = (m / 500).rounded() / 2
            return km == km.rounded() ? "\(Int(km))キロ" : String(format: "%.1fキロ", km)
        }
        let step: Double = m >= 300 ? 100 : 50
        return "\(Int(max(step, (m / step).rounded() * step)))メートル"
    }

    /// Apple の経路の手順のうち、終わりに着いたことを言うもの(「目的地に到着」「目的地は左側です」)。
    /// 経路の終わりはコースに戻る所なので、読むと走っている途中で目的地に着いたように聞こえる(2027-01-01 の走行)
    static func isAppleArrival(_ text: String) -> Bool { text.contains("目的地") }

    /// 方角(北・北東…)
    static func compass(_ bearing: Double) -> String {
        let names = ["北", "北東", "東", "南東", "南", "南西", "西", "北西"]
        let k = Int(((bearing.truncatingRemainder(dividingBy: 360) + 360 + 22.5) / 45).rounded(.down)) % 8
        return names[k]
    }

    /// 進む向き(heading)から見た、方位 bearing の方向(「前」「右前」「右」「右うしろ」「うしろ」…)
    static func side(_ bearing: Double, from heading: Double) -> String {
        let names = ["前", "右前", "右", "右うしろ", "うしろ", "左うしろ", "左", "左前"]
        let d = (angleDiff(bearing, heading) + 360).truncatingRemainder(dividingBy: 360)
        return names[Int(((d + 22.5) / 45).rounded(.down)) % 8]
    }

    /// 電波が届かず戻る道を出せないときに、コースのある方向と直線の距離を言う(「コースは右うしろ、直線で1.5キロです」)。
    /// 止まっていて向きがわからないときは方角で言う
    static func courseHint(from here: GeoPoint, to target: GeoPoint, heading: Double?) -> String {
        let b = geoBearing(here, target)
        let dir = heading.map { side(b, from: $0) } ?? "\(compass(b))の方角"
        return "コースは\(dir)、直線で\(distance(geoDistance(here, target)))です"
    }

    /// 秒を「2時間05分」「35分」にする
    static func durationLabel(_ sec: Double) -> String {
        let m = max(0, Int((sec / 60).rounded()))
        if m < 60 { return "\(m)分" }
        return String(format: "%ld時間%02ld分", m / 60, m % 60)
    }

    /// 今から sec 秒後の時刻(「14:35着」。日付が変われば「12/7 1:10着」)
    static func arrivalLabel(_ sec: Double, now: Date = Date()) -> String {
        let t = now.addingTimeInterval(sec)
        let cal = Calendar.current
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = cal.isDate(t, inSameDayAs: now) ? "H:mm" : "M/d H:mm"
        return f.string(from: t) + "着"
    }

    /// 画面に出す距離
    static func label(_ m: Double) -> String {
        if m >= 1000 { return String(format: m >= 10_000 ? "%.0f km" : "%.1f km", m / 1000) }
        return "\(Int((m / 10).rounded() * 10)) m"
    }
}

/// 戻る道を探せない(圏外など)ときに、いつ何を言うか。30 秒おきの頼み直しのたびに同じことを言わない
struct NoRouteNotice {
    /// 同じ外れのあいだに、方向と距離を言い直す間隔(秒)
    static let interval = 120.0
    private var last: Double?

    /// 探せなかったとき。言う文(言わないときは nil)。hint は NaviSpeech.courseHint
    mutating func failed(at time: Double, hint: String) -> String? {
        guard let l = last else {
            last = time
            return "電波が届かないか、戻る道を探せません。\(hint)"
        }
        guard time - l >= NoRouteNotice.interval else { return nil }
        last = time
        return hint
    }

    /// コースに戻った・道を探せた
    mutating func reset() { last = nil }
}

/// 走行フォルダに残すナビの動きの記録(Navigator が書く)
enum NaviLog {
    static let fileName = "navi.jsonl"
}

/// コースに戻る道を頼み直すときの、戻る先と知らせ方。
/// 戻る道に従わず別の道で先へ向かっているとき、外れた所のすぐ先へ戻そうとし続けると「Uターンしてください」を
/// 30 秒おきに繰り返す(2027-01-01 観音崎からの帰り: 約5分で8回)。頼み直すたびに、戻る先を先へずらす
struct BackPolicy {
    /// 最初に頼むときの、戻る先(外れた所からの距離 m)
    static let first = 300.0
    private static let steps = [first, 1500, 4000, 8000, 15000]
    /// 知らせ(Uターン・探し直し)を繰り返す間隔(秒)
    static let interval = 120.0
    private var tries = 0
    private var last: Double?

    /// 次に頼む戻る先。外れた所からこの距離より先にする。次の経由地(nextVia m 先)は、4 回目までは飛ばさない
    func skip(nextVia: Double?) -> Double {
        let s = BackPolicy.steps[min(tries, BackPolicy.steps.count - 1)]
        if tries < 4, let v = nextVia { return min(s, max(BackPolicy.first, v)) }
        return s
    }

    mutating func tried() { tries += 1 }

    /// 経路を探せたとき、知らせを言うか
    mutating func shouldSay(at time: Double) -> Bool {
        if let l = last, time - l < BackPolicy.interval { return false }
        last = time
        return true
    }

    mutating func reset() {
        tries = 0
        last = nil
    }
}

/// 線に沿った案内。位置を渡すたびに、読み上げる文を返す
final class NaviEngine {
    let line: NaviLine
    /// Apple の経路(コースに戻る道)のときは true。外れたとき・道なりの読み上げをしない
    let isDetour: Bool

    /// いまの位置(線の最初からの距離 m)。まだわからなければ nil
    private(set) var progress: Double?
    /// 線から離れている距離(m)
    private(set) var offDistance: Double = 0
    /// コースから外れているか
    private(set) var offRoute = false
    /// 目的地に着いた
    private(set) var arrived = false
    /// 次の案内(steps の添字)
    private(set) var nextIndex = 0
    /// コースに乗ったか。始めたときにコースから離れている(家がスタート地点から遠い)あいだは false で、案内はしない
    private(set) var joined: Bool
    /// コースに乗る前の、いちばん近いコースの所
    private(set) var approach: NaviLine.Match?
    /// 線の上を、線と逆向きに走っている(6 秒続いたら true)。案内の左右が逆になるので、このあいだは案内しない
    private(set) var wrongWay = false

    /// 案内ごとに読み上げた段階(0 = まだ、1 = 遠く、2 = 近く、3 = まもなく)
    private var said: [Int]
    /// 「道なり」を言った案内
    private var cruiseSaid = Set<Int>()
    private var offSince: Double?
    private var onSince: Double?
    private var wrongSince: Double?
    private var rightSince: Double?
    private var lastFix: Double?
    private var lastSpeed: Double = 0
    private var lastProgressAtFix: Double = 0
    /// 案内を始めてからいちばん手前にいた所(線の最初からの距離 m)
    private var startAt: Double?

    init(line: NaviLine, isDetour: Bool = false) {
        self.line = line
        self.isDetour = isDetour
        joined = isDetour
        said = Array(repeating: 0, count: line.steps.count)
    }

    var nextStep: NaviLine.Step? { nextIndex < line.steps.count ? line.steps[nextIndex] : nil }
    /// その次の案内(画面に「その先」として出す)
    var followingStep: NaviLine.Step? { nextIndex + 1 < line.steps.count ? line.steps[nextIndex + 1] : nil }
    var distanceToNext: Double? {
        guard let p = progress, let s = nextStep else { return nil }
        return max(0, s.at - p)
    }
    var remaining: Double? { progress.map { max(0, line.length - $0) } }
    var currentRoad: String { progress.map { line.road(at: $0) } ?? "" }
    var inFree: Bool { progress.flatMap { line.inFree($0) } != nil }

    /// 案内を始めるときの文
    func startText() -> String {
        let p = progress ?? 0
        guard let s = line.steps.first(where: { $0.kind != "arrive" && $0.at > p + 15 }) ?? line.steps.last else { return "" }
        let d = max(0, s.at - p)
        // 最初にどちらへ進むか(周回コースは行きと帰りの線が近くて分かりにくいので、方角と道の名前で言う)
        let dir = NaviSpeech.compass(geoBearing(line.point(at: p), line.point(at: p + 300)))
        let road = line.road(at: p)
        let head = road.isEmpty || road == "一般道" ? "\(dir)へ進みます。" : "\(road)を\(dir)へ進みます。"
        if s.kind == "arrive" { return head + "目的地まで\(NaviSpeech.distance(d))です" }
        return head + "最初の案内は\(NaviSpeech.distance(d))先、\(s.text)です"
    }

    /// 位置が来たとき。speed は m/s(わからなければ負)、heading は進む向き(度、わからなければ nil)、hAcc は位置の誤差(m)、time は秒
    func update(_ p: GeoPoint, speed: Double, heading: Double?, hAcc: Double, time: Double) -> [String] {
        var out: [String] = []
        let h = speed > 2 ? heading : nil
        // 周回コースで、まだ前半にいて(始めたばかりも)出発点の近く(3km 以内)にいるときは、前半だけから探す。
        // 行きと帰りが同じ道だと、出発点へ向かう向き(帰りと同じ向き)で走ったときや始めた場所で、帰りの線に付いて
        // 「到着まであと少し」「復路」になってしまうため。前半に付けば、逆向きなら逆向きと知らせる
        let early = (progress ?? 0) < line.length / 2
        let before: Double? = early && line.isLoop && line.pts.first.map({ geoDistance(p, $0) < 3000 }) == true ? line.length / 2 : nil
        guard var m = line.match(p, heading: h, near: progress, before: before) else { return out }
        // match は逆向きの所を避けるので、くねくね道では逆向きに走ると少し離れた別の所(向きの合う所)に付いてしまう。
        // いちばん近い所が逆向きで、向きの合う所よりずっと近ければ、逆向きに走っているとみなす
        if let hh = h, !m.against, let q = line.match(p, heading: nil, near: progress, before: before), q.off < 25, m.off > q.off + 25,
           abs(angleDiff(hh, line.bearing(at: q.at))) > 120 {
            m = q
            m.against = true
        }
        offDistance = m.off
        let free = line.inFree(m.at) != nil
        // 外れたか: 誤差を見込んで 45m より離れた状態が 5 秒続いたら(一般道の区間は直線なので見ない)
        let offLimit = max(45, min(hAcc, 60) * 1.5)
        // コースに乗るまでは、近いコースの所を覚えるだけ(外れた・道なりなどは言わない)。一般道の区間は直線なので広めに見る
        if !joined {
            if m.off > (free ? 300 : offLimit + 15) {
                approach = m
                return out
            }
            joined = true
            approach = nil
        }
        // 線と逆向きに走っているか(線のそばで、向きがわかるときだけ見る)
        if h != nil && m.off <= offLimit && !free {
            if m.against {
                rightSince = nil
                if wrongSince == nil { wrongSince = time }
                if let s = wrongSince, time - s >= 6 { wrongWay = true }
            } else {
                wrongSince = nil
                if rightSince == nil { rightSince = time }
                if let s = rightSince, time - s >= 3 { wrongWay = false }
            }
        } else if m.off > offLimit {
            wrongSince = nil
            wrongWay = false
        }
        if !isDetour {
            if wrongWay {
                // コースを逆向きに走っている: 外れたのと同じに扱う(戻る道は今の向きから Apple の経路で探す)
                onSince = nil
                if !offRoute {
                    offRoute = true
                    out.append("コースと逆の向きに進んでいます")
                }
            } else if m.off > offLimit && !free && speed > 1 {
                onSince = nil
                if offSince == nil { offSince = time }
                if !offRoute, let s = offSince, time - s >= 5 {
                    offRoute = true
                    out.append("コースから外れました")
                }
            } else if m.off < 30 + min(hAcc, 30) && !(m.against && h != nil) {
                offSince = nil
                if onSince == nil { onSince = time }
                if offRoute, let s = onSince, time - s >= 3 {
                    offRoute = false
                    out.append("コースに戻りました")
                }
            }
        }
        // 外れているあいだは位置を進めない(戻ったところから続ける)。ただし大きく先へ進んだ所で戻ったときはそこから
        if offRoute { return out }
        // 線を逆向きに走っているあいだ(決まる前の 6 秒も)は、位置も案内も進めない(手順の左右が逆になる。
        // Apple の経路なら Navigator が今の向きで頼み直す)
        if wrongWay || (m.against && h != nil && !free) {
            // 位置は来ているので、トンネルのときのように進んだとみなして案内しない
            lastFix = time
            lastSpeed = 0
            return out
        }
        startAt = min(startAt ?? m.at, m.at)
        progress = m.at
        lastFix = time
        lastSpeed = max(0, speed)
        lastProgressAtFix = m.at
        out += announce(speed: max(0, speed))
        return out
    }

    /// 1 秒ごとに呼ぶ。トンネルなどで位置が来ないあいだは、最後の速さで進んだとみなして案内を続ける(最大 5km)
    func tick(time: Double) -> [String] {
        guard !offRoute, !wrongWay, !arrived, let f = lastFix, time - f > 3, lastSpeed > 5 else { return [] }
        let p = lastProgressAtFix + min(5000, lastSpeed * (time - f))
        if p <= (progress ?? 0) { return [] }
        progress = min(p, line.length)
        return announce(speed: lastSpeed)
    }

    /// 線の終わりの呼び方。Apple の経路の終わりはコースに戻る所などで、目的地ではない
    private func goalText(_ s: NaviLine.Step) -> String { isDetour && !s.text.isEmpty ? s.text : "目的地" }

    /// 次の案内までの距離に応じて読み上げる
    private func announce(speed v: Double) -> [String] {
        guard let p = progress, !arrived else { return [] }
        var out: [String] = []
        // 位置が大きく戻ったとき(トンネルで進みすぎた・最初の位置が違った)は、まだ先の案内を言い直せるよう戻す
        while nextIndex > 0 && line.steps[nextIndex - 1].at > p + 100 {
            nextIndex -= 1
            said[nextIndex] = 0
            cruiseSaid.remove(nextIndex)
        }
        // 通り過ぎた案内を飛ばす
        while nextIndex < line.steps.count && line.steps[nextIndex].at < p - 15 && line.steps[nextIndex].kind != "arrive" {
            nextIndex += 1
        }
        guard nextIndex < line.steps.count else { return out }
        let s = line.steps[nextIndex]
        let d = s.at - p
        // 始めた所から 300m(短い線は半分)進むまでは着いたことにしない(周回コースを家の前で始めたとき)
        let moved = p - (startAt ?? 0) >= min(300, line.length / 2)
        if s.kind == "arrive" && d < 25 && moved {
            arrived = true
            out.append(isDetour ? "" : "目的地に到着しました。案内を終わります")
            return out.filter { !$0.isEmpty }
        }
        // 前の案内を過ぎてしばらく何もなければ「道なり」
        if !isDetour, nextIndex > 0, !cruiseSaid.contains(nextIndex), d > 5000, p - line.steps[nextIndex - 1].at > 30 {
            cruiseSaid.insert(nextIndex)
            out.append("しばらく道なりです。次の案内は\(NaviSpeech.distance(d))先です")
        }
        let near = max(40, v * 7)
        let mid: Double = v >= 11 ? 300 : 150
        let far: Double = v >= 16.7 ? 2000 : v >= 11 ? 1000 : 500
        var stage = 0
        if d <= near { stage = 3 } else if d <= mid { stage = 2 } else if d <= far && d > mid + v * 8 { stage = 1 }
        guard stage > said[nextIndex] else { return out }
        said[nextIndex] = stage
        var text: String
        if s.kind == "arrive" {
            text = (stage == 3 ? "まもなく" : "\(NaviSpeech.distance(d))先、") + "\(goalText(s))です"
        } else {
            text = (stage == 3 ? "まもなく、" : "\(NaviSpeech.distance(d))先、") + s.text
            // 車線がわかれば、遠く・近くの読み上げで使う車線を言う(前もって車線を移れるように)
            let hint = NaviSpeech.laneHint(count: s.lanes.count, use: s.use)
            if stage < 3 && !hint.isEmpty { text += "。\(hint)です" }
            // すぐ次の案内もまとめて言う(200m 以内。「まもなく」のときは 400m 以内)
            if nextIndex + 1 < line.steps.count {
                let n = line.steps[nextIndex + 1]
                let gap = n.at - s.at
                if gap < (stage == 3 ? 400 : 200) {
                    let soon = gap < 100 ? "すぐ" : ""
                    text += n.kind == "arrive" ? "。その先\(soon)、\(goalText(n))です" : "。その先\(soon)、\(n.text)"
                    if gap < 200 { said[nextIndex + 1] = max(said[nextIndex + 1], 2) }
                }
            }
        }
        out.append(text)
        return out
    }
}
