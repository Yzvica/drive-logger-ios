import MapKit
import SwiftUI

/// ナビのタブ。案内中は地図と次の案内、そうでなければコースの一覧(受け取り・開始)
struct NaviView: View {
    @ObservedObject private var navi = Navigator.shared

    var body: some View {
        if navi.active {
            NaviRunView()
        } else {
            NaviCourseList()
        }
    }
}

/// コースの一覧。MiniPC から受け取って、この iPhone に保存したものから案内を始める
struct NaviCourseList: View {
    @ObservedObject private var store = NaviStore.shared

    var body: some View {
        NavigationView {
            List {
                Section {
                    if store.saved.isEmpty {
                        Text("まだありません。下の「MiniPC のコース」から受け取ってください")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(store.saved, id: \.name) { g in
                        Button {
                            Navigator.shared.start(g)
                        } label: {
                            HStack {
                                Image(systemName: "arrow.triangle.turn.up.right.diamond.fill")
                                    .font(.title2)
                                    .foregroundStyle(.blue)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(g.name).font(.headline).foregroundStyle(.primary)
                                    Text("\(NaviSpeech.label(g.length))\(g.total.map { "・約\(NaviSpeech.durationLabel($0))" } ?? "")・案内 \(g.man.count) か所\(NaviCourseList.date(g.savedAt))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text("開始").font(.subheadline.bold())
                            }
                        }
                    }
                    .onDelete { idx in
                        for i in idx { store.delete(store.saved[i]) }
                    }
                } header: {
                    Text("この iPhone のコース(押すと案内を始めます)")
                }

                Section {
                    ForEach(store.server) { c in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(c.name)
                                if let g = c.guide {
                                    Text("\(NaviSpeech.label(g.length))\(g.total.map { "・約\(NaviSpeech.durationLabel($0))" } ?? "")・案内 \(g.maneuvers) か所\(NaviCourseList.date(c.savedAt))")
                                        .font(.caption).foregroundStyle(.secondary)
                                } else {
                                    Text("案内のデータなし(地図で道筋を出してから保存し直してください)")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if c.guide != nil {
                                if store.isSaved(c) {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                } else {
                                    Button("受け取る") { store.download(c) }
                                        .buttonStyle(.bordered)
                                }
                            }
                        }
                    }
                    Button {
                        store.refresh()
                    } label: {
                        Label(store.loading ? "読み込み中…" : "MiniPC から一覧を読む", systemImage: "arrow.clockwise")
                    }
                    .disabled(store.loading)
                    if let m = store.message {
                        Text(m).font(.caption).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("MiniPC のコース")
                } footer: {
                    Text("地図の「🧭 ナビ・コース」で道筋を出してから保存したコース(📱)を受け取れます。家の Wi-Fi で受け取っておけば、走行中は MiniPC につながらなくても案内します。"
                        + "声は CarPlay につないでいれば車のスピーカーから出ます(CarPlay の画面には出せません)。"
                        + "コースから外れたときと一般道(点線)の区間は、Apple の経路で案内します(通信を使います)。")
                }
            }
            .navigationTitle("ナビ")
            .onAppear {
                store.loadLocal()
                if store.server.isEmpty { store.refresh() }
            }
        }
        .navigationViewStyle(.stack)
    }

    static func date(_ iso: String?) -> String {
        guard let iso, let d = ISO8601DateFormatter.withFraction.date(from: iso) ?? ISO8601DateFormatter().date(from: iso) else { return "" }
        return "・\(Display.date.string(from: d))"
    }
}

extension ISO8601DateFormatter {
    /// 地図サーバーの日時(2026-11-23T10:54:21.123Z)
    static let withFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
}

/// 案内中の画面: 上に次の案内、真ん中に地図、下に残りの距離と終了ボタン
struct NaviRunView: View {
    @ObservedObject private var navi = Navigator.shared
    @ObservedObject private var settings = AppSettings.shared
    @State private var confirmStop = false
    @State private var showVolume = false

    var body: some View {
        let b = navi.banner
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: b.icon)
                    .font(.system(size: 46, weight: .bold))
                    .frame(width: 64)
                VStack(alignment: .leading, spacing: 2) {
                    if !b.distance.isEmpty {
                        Text(b.distance).font(.system(size: 34, weight: .bold)).monospacedDigit()
                    }
                    Text(b.text).font(.title3.bold()).lineLimit(2).minimumScaleFactor(0.7)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .foregroundStyle(.white)
            .background(b.offRoute ? Color.red : b.detour ? Color.purple : Color(red: 0.05, green: 0.45, blue: 0.25))

            // 車線(データがある交差点だけ)。使える車線を白く、ほかは薄く
            if !b.lanes.isEmpty && !b.offRoute {
                HStack(spacing: 4) {
                    ForEach(Array(b.lanes.enumerated()), id: \.offset) { _, lane in
                        Image(systemName: lane.icon)
                            .font(.system(size: 24, weight: .bold))
                            .frame(width: 40, height: 36)
                            .foregroundStyle(lane.ok ? Color.white : Color.white.opacity(0.3))
                            .background(lane.ok ? Color.white.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                    }
                }
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity)
                .background(Color(red: 0.03, green: 0.32, blue: 0.18))
            }

            // その次の案内
            if !b.then.text.isEmpty && !b.offRoute {
                HStack(spacing: 8) {
                    Text("その先").font(.subheadline.bold()).foregroundStyle(.white.opacity(0.8))
                    Image(systemName: b.then.icon).font(.system(size: 20, weight: .bold))
                    Text(b.then.text).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 4)
                    Text(b.then.gap).font(.subheadline).monospacedDigit().foregroundStyle(.white.opacity(0.8))
                }
                .padding(.horizontal, 16).padding(.vertical, 6)
                .foregroundStyle(.white)
                .background(b.detour ? Color(red: 0.32, green: 0.12, blue: 0.4) : Color(red: 0.02, green: 0.25, blue: 0.14))
            }

            // 次のカーブ(山道・高速道路)。半径と、区間採点のカーブが満点になる横G 0.15G で回れる速さの目安
            if let c = b.curve {
                HStack(spacing: 8) {
                    Image(systemName: c.icon).font(.system(size: 22, weight: .bold)).frame(width: 30)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(c.title).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                        if !c.then.isEmpty {
                            Text(c.then).font(.caption).foregroundStyle(.white.opacity(0.85)).lineLimit(1).minimumScaleFactor(0.7)
                        }
                    }
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 0) {
                        Text("目安 \(c.kmh) km/h").font(.title3.bold()).monospacedDigit()
                            .foregroundStyle(c.fast ? Color.yellow : Color.white)
                        Text(c.distance).font(.caption).monospacedDigit().foregroundStyle(.white.opacity(0.85))
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 6)
                .foregroundStyle(.white)
                .background(c.level == 2 ? Color(red: 0.62, green: 0.22, blue: 0.08) : c.level == 1 ? Color(red: 0.55, green: 0.38, blue: 0.05) : Color(red: 0.2, green: 0.3, blue: 0.4))
            }

            NaviMapView(course: navi.course, detour: navi.detourLine, ahead: navi.ahead, location: navi.location, zoomDownIn: AppSettings.shared.oneFingerZoomDownIn)
                .ignoresSafeArea(edges: .horizontal)

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(b.remainingTime.isEmpty ? "残り \(b.remaining)" : "残り \(b.remaining)・\(b.remainingTime)")
                        .font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    if !b.via.isEmpty {
                        Text(b.via).font(.subheadline.bold()).monospacedDigit().foregroundStyle(.orange).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    Text(b.detour ? "Apple の経路で案内中" : b.current).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    if !navi.address.isEmpty {
                        Label(navi.address, systemImage: "mappin.and.ellipse")
                            .font(.caption).lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                Spacer()
                Button {
                    showVolume = true
                } label: {
                    Image(systemName: navi.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.title2)
                        .frame(width: 52, height: 44)
                }
                .buttonStyle(.bordered)
                Button(role: .destructive) {
                    confirmStop = true
                } label: {
                    Text("終了").font(.headline).frame(width: 64, height: 44)
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .confirmationDialog("案内を終わりますか?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("終了する", role: .destructive) { navi.stop() }
        }
        .sheet(isPresented: $showVolume) {
            NaviVolumeSheet(navi: navi, settings: settings)
                .presentationDetents([.height(300)])
        }
    }
}

/// 声の大きさ・音楽を小さくするか・消音。案内中の画面のスピーカーのボタンで開く
struct NaviVolumeSheet: View {
    @ObservedObject var navi: Navigator
    @ObservedObject var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("ナビの声").font(.headline)
            HStack(spacing: 12) {
                Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                Slider(value: $settings.naviVolume, in: 0.1...1, step: 0.05, onEditingChanged: { editing in
                    if !editing { navi.sayTest() }
                })
                Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                Text("\(Int((settings.naviVolume * 100).rounded()))%").monospacedDigit().frame(width: 48, alignment: .trailing)
            }
            Toggle("話すあいだ音楽を小さくする", isOn: $settings.naviDuck)
            Toggle("声を出さない", isOn: $navi.muted)
            Text("声は音楽と同じ iPhone の音量で出ます。ここでは声だけを小さくできます。声が聞こえにくいときは 100% にして「音楽を小さくする」をオンにしてください。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(20)
    }
}

/// 案内中の地図。コースの線(青)と Apple の経路(紫)を描き、進行方向を上にして現在地を追う。
/// 指で動かすと追うのをやめ、右上のボタンで戻す
struct NaviMapView: UIViewRepresentable {
    var course: NaviLine?
    var detour: NaviLine?
    /// これから進むコースの先(黄色で描き、向きの矢印を置く)
    var ahead: [GeoPoint] = []
    var location: CLLocation?
    var zoomDownIn: Bool

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsUserLocation = true
        map.pointOfInterestFilter = .excludingAll
        map.showsCompass = false

        let button = UIButton(type: .system)
        button.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.85)
        button.layer.cornerRadius = 8
        button.setImage(UIImage(systemName: "location.north.line.fill"), for: .normal)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.addTarget(context.coordinator, action: #selector(Coordinator.tapFollow), for: .touchUpInside)
        map.addSubview(button)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: map.topAnchor, constant: 8),
            button.trailingAnchor.constraint(equalTo: map.trailingAnchor, constant: -8),
            button.widthAnchor.constraint(equalToConstant: 44),
            button.heightAnchor.constraint(equalToConstant: 44),
        ])
        context.coordinator.button = button
        MapScale.install(on: map)
        context.coordinator.zoom.install(on: map, downIn: zoomDownIn)
        context.coordinator.map = map
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let c = context.coordinator
        c.zoom.update(map, downIn: zoomDownIn)
        // 線は変わったときだけ引き直す(コースは数千点あるので)
        let courseKey = course.map { "\($0.pts.count)-\($0.length)" } ?? ""
        if courseKey != c.courseKey {
            c.courseKey = courseKey
            if let old = c.courseLine { map.removeOverlay(old) }
            c.courseLine = nil
            if let course {
                let line = NaviMapView.polyline(course.pts)
                line.title = "course"
                c.courseLine = line
                map.addOverlay(line, level: .aboveRoads)
            }
        }
        let detourKey = detour.map { "\($0.pts.count)-\($0.length)" } ?? ""
        if detourKey != c.detourKey {
            c.detourKey = detourKey
            if let old = c.detourLine { map.removeOverlay(old) }
            c.detourLine = nil
            if let detour {
                let line = NaviMapView.polyline(detour.pts)
                line.title = "detour"
                c.detourLine = line
                map.addOverlay(line, level: .aboveRoads)
            }
        }
        let aheadKey = ahead.first.map { "\($0.lat),\($0.lon),\(ahead.count)" } ?? ""
        if aheadKey != c.aheadKey {
            c.aheadKey = aheadKey
            if let old = c.aheadLine { map.removeOverlay(old) }
            c.aheadLine = nil
            map.removeAnnotations(c.arrows)
            c.arrows = []
            if ahead.count >= 2 {
                let line = NaviMapView.polyline(ahead)
                line.title = "ahead"
                c.aheadLine = line
                map.addOverlay(line, level: .aboveLabels)
                // 進む向きの矢印(先 3km の線に 400m おき)
                var k = 4
                while k + 1 < ahead.count {
                    let a = ArrowAnnotation()
                    a.coordinate = CLLocationCoordinate2D(latitude: ahead[k].lat, longitude: ahead[k].lon)
                    a.bearing = geoBearing(ahead[k - 1], ahead[k + 1])
                    c.arrows.append(a)
                    k += 8
                }
                map.addAnnotations(c.arrows)
            }
        }
        // スタート地点の旗
        let start = course?.pts.first
        if start != c.startPoint {
            c.startPoint = start
            if let old = c.startMark { map.removeAnnotation(old) }
            c.startMark = nil
            if let start {
                let mark = MKPointAnnotation()
                mark.coordinate = CLLocationCoordinate2D(latitude: start.lat, longitude: start.lon)
                mark.title = "スタート"
                c.startMark = mark
                map.addAnnotation(mark)
            }
        }
        if let loc = location { c.follow(map, loc) }
    }

    /// コースの進む向きの矢印
    final class ArrowAnnotation: MKPointAnnotation {
        var bearing: Double = 0
    }

    /// 今の地図で 画面の 1pt が何 m か(真ん中の縦 100pt の距離から。地図が回っていても同じ)
    static func metersPerPoint(_ map: MKMapView) -> Double? {
        let h = map.bounds.height
        guard h > 120 else { return nil }
        let x = map.bounds.midX
        let a = map.convert(CGPoint(x: x, y: h / 2 - 50), toCoordinateFrom: map)
        let b = map.convert(CGPoint(x: x, y: h / 2 + 50), toCoordinateFrom: map)
        guard CLLocationCoordinate2DIsValid(a), CLLocationCoordinate2DIsValid(b) else { return nil }
        let d = CLLocation(latitude: a.latitude, longitude: a.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
        guard d > 0, d.isFinite else { return nil }
        return d / 100
    }

    private static func polyline(_ pts: [GeoPoint]) -> MKPolyline {
        let coords = pts.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
        return MKPolyline(coordinates: coords, count: coords.count)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, MKMapViewDelegate {
        let zoom = OneFingerZoom()
        weak var map: MKMapView?
        weak var button: UIButton?
        var courseKey = ""
        var detourKey = ""
        var courseLine: MKPolyline?
        var detourLine: MKPolyline?
        var aheadKey = ""
        var aheadLine: MKPolyline?
        var arrows: [ArrowAnnotation] = []
        var startPoint: GeoPoint?
        var startMark: MKPointAnnotation?
        var following = true
        var zoomedIn = false
        var lastCourse: CLLocationDirection = 0

        func mapViewDidFinishLoadingMap(_ mapView: MKMapView) {
            if zoom.applied == nil, let map { zoom.apply(map, downIn: AppSettings.shared.oneFingerZoomDownIn) }
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let line = overlay as? MKPolyline else { return MKOverlayRenderer(overlay: overlay) }
            let r = MKPolylineRenderer(polyline: line)
            if line.title == "detour" {
                r.strokeColor = UIColor.systemPurple
                r.lineWidth = 7
            } else if line.title == "ahead" {
                r.strokeColor = UIColor.systemYellow
                r.lineWidth = 9
            } else {
                r.strokeColor = UIColor.systemBlue.withAlphaComponent(0.75)
                r.lineWidth = 7
            }
            r.lineCap = .round
            r.lineJoin = .round
            return r
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if let a = annotation as? ArrowAnnotation {
                let id = "arrow"
                let v = mapView.dequeueReusableAnnotationView(withIdentifier: id) ?? MKAnnotationView(annotation: a, reuseIdentifier: id)
                v.annotation = a
                let conf = UIImage.SymbolConfiguration(pointSize: 18, weight: .black)
                v.image = UIImage(systemName: "arrowtriangle.up.fill", withConfiguration: conf)?.withTintColor(.black, renderingMode: .alwaysOriginal)
                v.canShowCallout = false
                v.transform = CGAffineTransform(rotationAngle: (a.bearing - mapView.camera.heading) * .pi / 180)
                return v
            }
            if annotation is MKPointAnnotation {
                let id = "start"
                let v = (mapView.dequeueReusableAnnotationView(withIdentifier: id) as? MKMarkerAnnotationView) ?? MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: id)
                v.annotation = annotation
                v.markerTintColor = .systemGreen
                v.glyphImage = UIImage(systemName: "flag.fill")
                v.displayPriority = .required
                return v
            }
            return nil
        }

        /// 地図が回ったら、矢印をコースの向きに合わせ直す
        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            for a in arrows {
                mapView.view(for: a)?.transform = CGAffineTransform(rotationAngle: (a.bearing - mapView.camera.heading) * .pi / 180)
            }
        }

        @objc func tapFollow() {
            following = true
            button?.setImage(UIImage(systemName: "location.north.line.fill"), for: .normal)
            if let map, let loc = map.userLocation.location { follow(map, loc) }
        }

        /// 進行方向を上にして、現在地を画面の少し下(上から 70%)に置く(先が見えるように)
        func follow(_ map: MKMapView, _ loc: CLLocation) {
            if loc.course >= 0 && loc.speed > 1 { lastCourse = loc.course }
            guard following, !zoom.zooming, !userIsTouching(map) else { return }
            guard let mpp = NaviMapView.metersPerPoint(map) else { return }
            let cam = map.camera.copy() as! MKMapCamera
            cam.heading = lastCourse
            if !zoomedIn {
                zoomedIn = true
                cam.centerCoordinateDistance = 1200
            }
            // 現在地を画面の真ん中より 高さの 20% 下(上から 70%)に置く。
            // 前は「カメラの高さ × 0.35」先を真ん中にしていたが、MapKit の縦の見える幅は高さの 0.5 倍ほどしかなく、
            // 現在地が画面の下の外に出ていた。実際の地図の縮尺(1pt が何 m か)を測って決める
            let scale = map.camera.centerCoordinateDistance > 0 ? cam.centerCoordinateDistance / map.camera.centerCoordinateDistance : 1
            let ahead = map.bounds.height * 0.2 * mpp * scale
            let r = lastCourse * .pi / 180
            let lat = loc.coordinate.latitude + ahead * cos(r) / 110_950
            let lon = loc.coordinate.longitude + ahead * sin(r) / (111_320 * cos(loc.coordinate.latitude * .pi / 180))
            cam.centerCoordinate = CLLocationCoordinate2D(latitude: lat, longitude: lon)
            cam.pitch = 0
            map.setCamera(cam, animated: true)
        }

        /// 指で地図を引きずったら追うのをやめる
        func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
            guard following, !zoom.zooming else { return }
            if activeGestures(in: mapView).contains(where: { g in
                g is UIPanGestureRecognizer && g.numberOfTouches == 1
                    && String(describing: type(of: g)).range(of: "OneHanded", options: .caseInsensitive) == nil
            }) {
                following = false
                button?.setImage(UIImage(systemName: "location"), for: .normal)
            }
        }

        private func userIsTouching(_ map: MKMapView) -> Bool { !activeGestures(in: map).isEmpty }

        private func activeGestures(in view: UIView) -> [UIGestureRecognizer] {
            var found = (view.gestureRecognizers ?? []).filter { $0.state == .began || $0.state == .changed }
            for sub in view.subviews { found += activeGestures(in: sub) }
            return found
        }
    }
}
