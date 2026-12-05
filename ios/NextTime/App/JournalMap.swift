import MapKit
import SwiftUI

enum JournalMapStyle: String, CaseIterable, Identifiable {
    case standard, imagery, hybrid
    var id: Self { self }
    var title: String {
        switch self { case .standard: "标准地图"; case .imagery: "卫星影像"; case .hybrid: "混合地图" }
    }
    func configuration() -> MKMapConfiguration {
        switch self {
        case .standard:
            let style = MKStandardMapConfiguration(elevationStyle: .flat)
            style.pointOfInterestFilter = .excludingAll; style.showsTraffic = false
            return style
        case .imagery: return MKImageryMapConfiguration(elevationStyle: .flat)
        case .hybrid:
            let style = MKHybridMapConfiguration(elevationStyle: .flat)
            style.pointOfInterestFilter = .excludingAll; style.showsTraffic = false
            return style
        }
    }
}

struct JournalMapPin: Identifiable, Equatable {
    let id: String, name: String
    let latitude: Double, longitude: Double, count: Int
    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
}

struct JournalMap: View {
    let pins: [JournalMapPin]
    let missingCount: Int
    let didSelect: (String) -> Void, returnToList: () -> Void
    @AppStorage("journalMapStyle") private var style: JournalMapStyle = .standard
    @State private var failed = false

    var body: some View {
        VStack(spacing: 0) {
            if missingCount > 0 {
                Button("\(missingCount) 场无可用场馆坐标 · 在列表查看", action: returnToList)
                    .font(.footnote).padding(.horizontal, 16).frame(minHeight: 44)
            }
            if failed {
                Button("底图暂不可用 · 返回列表", action: returnToList)
                    .font(.footnote).frame(minHeight: 44)
            }
            if pins.isEmpty {
                ContentUnavailableView { Label("没有可显示的场馆坐标", systemImage: "mappin.slash") }
                description: { Text("仅显示本机记录中明确到场馆的坐标，不会联网查找地点。") }
                actions: { Button("返回列表", action: returnToList) }
            } else {
                LocalVenueMap(pins: pins, style: style, didSelect: didSelect, didFail: { failed = true }, didLoad: { failed = false })
                    .overlay(alignment: .topTrailing) {
                        Menu {
                            Picker("地图样式", selection: $style) {
                                ForEach(JournalMapStyle.allCases) { Text($0.title).tag($0) }
                            }
                        } label: {
                            Image(systemName: "map")
                                .font(.system(size: 20, weight: .medium))
                                .frame(width: 44, height: 44)
                                .background(.regularMaterial, in: .rect(cornerRadius: 14))
                                .shadow(color: .black.opacity(0.1), radius: 4, y: 2)
                        }
                        .accessibilityLabel("地图样式").accessibilityValue(style.title)
                        .padding(12)
                    }
                    .overlay(alignment: .topLeading) {
                        Button(action: returnToList) {
                            Image(systemName: "list.bullet")
                                .font(.system(size: 20, weight: .medium))
                                .frame(width: 44, height: 44)
                                .background(.regularMaterial, in: .rect(cornerRadius: 14))
                                .shadow(color: .black.opacity(0.1), radius: 4, y: 2)
                        }
                        .accessibilityLabel("返回列表")
                        .padding(12)
                    }
                    .onChange(of: style) { _, _ in failed = false }
            }
        }
    }
}

private final class LocalVenueAnnotation: NSObject, MKAnnotation {
    let pin: JournalMapPin
    var coordinate: CLLocationCoordinate2D { pin.coordinate }
    var title: String? { pin.name }
    var subtitle: String? { "\(pin.count) 场演出" }
    init(_ pin: JournalMapPin) { self.pin = pin }
}

private struct LocalVenueMap: UIViewRepresentable {
    let pins: [JournalMapPin], style: JournalMapStyle
    let didSelect: (String) -> Void, didFail: () -> Void, didLoad: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsUserLocation = false; map.showsCompass = false
        map.register(MKMarkerAnnotationView.self, forAnnotationViewWithReuseIdentifier: "venue")
        return map
    }
    func updateUIView(_ map: MKMapView, context: Context) {
        let coordinator = context.coordinator
        coordinator.view = self
        if coordinator.style != style {
            map.preferredConfiguration = style.configuration()
            coordinator.style = style
        }
        guard coordinator.pins != pins else { return }
        coordinator.pins = pins
        map.removeAnnotations(map.annotations)
        let annotations = pins.map(LocalVenueAnnotation.init)
        map.addAnnotations(annotations)
        if let only = annotations.first, annotations.count == 1 {
            map.setRegion(MKCoordinateRegion(center: only.coordinate, latitudinalMeters: 15_000, longitudinalMeters: 15_000), animated: false)
        } else if !annotations.isEmpty {
            map.showAnnotations(annotations, animated: false)
        }
    }
    final class Coordinator: NSObject, MKMapViewDelegate {
        var view: LocalVenueMap
        var pins: [JournalMapPin] = []
        var style: JournalMapStyle?
        init(_ view: LocalVenueMap) { self.view = view }
        func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
            guard let pin = annotation as? LocalVenueAnnotation else { return nil }
            let marker = mapView.dequeueReusableAnnotationView(withIdentifier: "venue", for: pin) as! MKMarkerAnnotationView
            marker.glyphText = pin.pin.count > 1 ? String(pin.pin.count) : nil
            marker.glyphImage = pin.pin.count > 1 ? nil : UIImage(systemName: "music.note")
            marker.isAccessibilityElement = true
            marker.accessibilityTraits = .button
            marker.accessibilityLabel = "\(pin.pin.name)，\(pin.pin.count) 场演出"
            marker.accessibilityHint = "查看这个场馆的演出"
            return marker
        }
        func mapView(_ mapView: MKMapView, didSelect annotation: any MKAnnotation) {
            guard let marker = annotation as? LocalVenueAnnotation else { return }
            view.didSelect(marker.pin.id)
            mapView.deselectAnnotation(annotation, animated: false)
        }
        func mapViewDidFailLoadingMap(_ mapView: MKMapView, withError error: any Error) { view.didFail() }
        func mapViewDidFinishLoadingMap(_ mapView: MKMapView) { view.didLoad() }
    }
}
