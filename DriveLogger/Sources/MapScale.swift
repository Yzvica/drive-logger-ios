import MapKit
import UIKit

/// 地図の左上に縮尺(物差し)を常に出す。
/// MKMapView.showsScale は拡大縮小している間しか出ないので、MKScaleView を自分で置く。
enum MapScale {
    /// - Parameter top: 地図の上端からの距離。左上に別のボタンがある画面ではその下にずらす
    @discardableResult
    static func install(on map: MKMapView, top: CGFloat = 8) -> MKScaleView {
        let scale = MKScaleView(mapView: map)
        scale.scaleVisibility = .visible
        scale.legendAlignment = .leading
        scale.translatesAutoresizingMaskIntoConstraints = false

        // 航空写真の上でも読めるよう、うすい下地を敷く
        let backdrop = UIView()
        backdrop.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.7)
        backdrop.layer.cornerRadius = 6
        backdrop.isUserInteractionEnabled = false
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        scale.isUserInteractionEnabled = false

        map.addSubview(backdrop)
        map.addSubview(scale)
        NSLayoutConstraint.activate([
            scale.leadingAnchor.constraint(equalTo: map.leadingAnchor, constant: 14),
            scale.topAnchor.constraint(equalTo: map.topAnchor, constant: top + 4),
            backdrop.leadingAnchor.constraint(equalTo: scale.leadingAnchor, constant: -6),
            backdrop.trailingAnchor.constraint(equalTo: scale.trailingAnchor, constant: 6),
            backdrop.topAnchor.constraint(equalTo: scale.topAnchor, constant: -4),
            backdrop.bottomAnchor.constraint(equalTo: scale.bottomAnchor, constant: 4),
        ])
        return scale
    }
}
