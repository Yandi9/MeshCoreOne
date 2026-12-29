import MapKit
@testable import MC1
import MapLibre
import Testing
import UIKit

/// Not part of the app. Copied in by ci/map-diagnostics.sh to see what Apple's map contains on a real simulator.
@MainActor
struct MapDiagnosticsTests {
  private static let folder = URL(filePath: "/tmp/mc1-map-diagnostics")

  private func describe(_ view: UIView, in map: UIView, depth: Int = 0) -> String {
    let frame = view.convert(view.bounds, to: map)
    let center = CGPoint(x: frame.midX, y: frame.midY)
    let hit = map.hitTest(center, with: nil).map { String(describing: type(of: $0)) } ?? "nil"
    var line = String(repeating: "  ", count: depth) + "\(type(of: view)) frame=\(frame) hidden=\(view.isHidden) alpha=\(view.alpha)"
    line += " touches=\(view.isUserInteractionEnabled) hit=\(hit) ax=\(view.isAccessibilityElement)"
    line += " label=\(view.accessibilityLabel ?? "-") gestures=\((view.gestureRecognizers ?? []).map { String(describing: type(of: $0)) })\n"
    guard depth < 4 else { return line }
    return line + view.subviews.map { describe($0, in: map, depth: depth + 1) }.joined()
  }

  private func save(_ view: UIView, _ name: String) throws {
    let image = UIGraphicsImageRenderer(bounds: view.bounds).image { _ in
      view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
    }
    try image.pngData()?.write(to: Self.folder.appending(path: name + ".png"))
  }

  @Test func `describe Apple's map`() async throws {
    try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
    let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: scene)
    window.frame = CGRect(x: 0, y: 0, width: 390, height: 700)
    var report = ""

    let plain = MKMapView(frame: window.bounds)
    plain.setRegion(MKCoordinateRegion(center: .init(latitude: 18.4, longitude: -66.1), latitudinalMeters: 20000, longitudinalMeters: 20000), animated: false)
    window.addSubview(plain)
    window.makeKeyAndVisible()
    try await Task.sleep(for: .seconds(15))
    report += "== a plain MKMapView\n" + describe(plain, in: plain)
    try save(window, "plain")
    plain.removeFromSuperview()

    let coordinator = MC1MapView.Coordinator()
    let mapView = coordinator.mapView
    mapView.delegate = coordinator
    mapView.frame = window.bounds
    window.addSubview(mapView)
    coordinator.requestedBasemap = .init(style: .apple, isDarkMode: false, isOffline: false, legalBottomClearance: 80)
    coordinator.applyBasemap()
    mapView.setCenter(CLLocationCoordinate2D(latitude: 18.4, longitude: -66.1), zoomLevel: 11, animated: false)
    mapView.layoutIfNeeded()
    try await Task.sleep(for: .seconds(15))
    if let basemap = coordinator.appleBasemap {
      report += "== the app's basemap\n" + describe(basemap.mapView, in: basemap.mapView)
      report += "legalLink: \(String(describing: basemap.legalLink(in: mapView)))\n"
    }
    try save(window, "app")
    try report.write(to: Self.folder.appending(path: "views.txt"), atomically: true, encoding: .utf8)
  }
}
