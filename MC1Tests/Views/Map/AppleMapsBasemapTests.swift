import CoreLocation
import MapKit
import MapLibre
@testable import MC1
import Testing
import UIKit

@Suite("Apple Maps basemap", .serialized)
@MainActor
struct AppleMapsBasemapTests {
  /// How far apart the same coordinate may land on the two maps, in points.
  private static let alignmentTolerance = 1.0

  // MARK: - Style selection

  @Test
  func `Apple Maps needs a network and falls back to the offline style without one`() {
    let style = MapStyleSelection.apple
    #expect(style.requiresNetwork)
    #expect(style.usesAppleBasemap(isOffline: false))
    #expect(!style.usesAppleBasemap(isOffline: true))
    #expect(
      style.styleURL(isDarkMode: true, isOffline: true)
        == MapStyleSelection.standard.styleURL(isDarkMode: true, isOffline: true)
    )
  }

  @Test(arguments: [MapStyleSelection.standard, .satellite, .topo])
  func `other styles never use the Apple basemap`(_ style: MapStyleSelection) {
    #expect(!style.usesAppleBasemap(isOffline: false))
    #expect(!style.usesAppleBasemap(isOffline: true))
  }

  @Test
  func `the overlay style is transparent and still serves label glyphs`() throws {
    let url = MapStyleSelection.apple.styleURL(isDarkMode: false)
    let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    #expect((json["layers"] as? [Any])?.isEmpty == true)
    #expect((json["sources"] as? [String: Any])?.isEmpty == true)
    #expect((json["glyphs"] as? String)?.contains("{fontstack}/{range}") == true)
  }

  // MARK: - Limits

  @Test(arguments: [
    CGSize(width: 393, height: 852),
    CGSize(width: 852, height: 393),
    CGSize(width: 1024, height: 1366),
  ])
  func `the farthest zoom keeps one world covering the view at any bearing`(_ size: CGSize) {
    let zoom = AppleMapsBasemap.Limits.minimumZoom(for: size)
    let worldWidth = 512 * pow(2, zoom)
    #expect(worldWidth >= hypot(Double(size.width), Double(size.height)) - 0.001)
    #expect(zoom < AppleMapsBasemap.Limits.maximumZoom)
  }

  @Test
  func `a view smaller than the world can zoom all the way out`() {
    #expect(AppleMapsBasemap.Limits.minimumZoom(for: CGSize(width: 200, height: 200)) == 0)
  }

  @Test
  func `margins lift the legal link and stay symmetric so the camera stays centered`() {
    let margins = AppleMapsBasemap.layoutMargins(
      safeArea: UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 20),
      bottomClearance: 60,
      height: 852
    )
    #expect(margins == UIEdgeInsets(top: 94, left: 20, bottom: 94, right: 20))
  }

  @Test
  func `margins never swallow a short map`() {
    let margins = AppleMapsBasemap.layoutMargins(safeArea: .zero, bottomClearance: 500, height: 200)
    #expect(margins.top + margins.bottom < 200)
  }

  // MARK: - Live map

  @Test
  func `turning the basemap on and off restores MapLibre's limits and credits`() throws {
    let coordinator = MC1MapView.Coordinator()
    let mapView = coordinator.mapView
    let maximumZoom = mapView.maximumZoomLevel
    let maximumPitch = mapView.maximumPitch

    coordinator.syncAppleBasemap(isActive: true, isDarkMode: true, legalBottomClearance: nil)
    let basemap = try #require(coordinator.appleBasemap)
    #expect(mapView.subviews.first === basemap.mapView)
    #expect(basemap.mapView.overrideUserInterfaceStyle == .dark)
    #expect(mapView.maximumZoomLevel == AppleMapsBasemap.Limits.maximumZoom)
    #expect(mapView.maximumPitch == 0)
    #expect(mapView.logoView.isHidden)
    #expect(mapView.attributionButton.isHidden)

    coordinator.syncAppleBasemap(isActive: false, isDarkMode: true, legalBottomClearance: nil)
    #expect(coordinator.appleBasemap == nil)
    #expect(basemap.mapView.superview == nil)
    #expect(abs(mapView.maximumZoomLevel - maximumZoom) < 0.001)
    #expect(abs(mapView.maximumPitch - maximumPitch) < 0.001)
    #expect(!mapView.logoView.isHidden)
    #expect(!mapView.attributionButton.isHidden)
  }

  @Test(arguments: [
    (47.6, -122.33, 12.0, 0.0),
    (18.4, -66.1, 9.5, 0.0),
    (26.37, -80.1, 15.0, 37.0),
    (-33.9, 151.2, 6.0, 210.0),
    (0.0, 170.0, 5.0, 90.0),
    (0.0, 170.0, 5.0, 0.0),
    (47.6, -122.33, 3.0, 0.0),
    (47.6, -122.33, 7.0, 45.0),
    (47.6, -122.33, 9.0, 45.0),
    (26.37, -80.1, 19.0, 0.0),
  ])
  func `both maps draw a coordinate at the same point`(
    _ latitude: Double, _ longitude: Double, _ zoom: Double, _ bearing: Double
  ) throws {
    let host = Host(size: CGSize(width: 390, height: 700), legalBottomClearance: 80)
    defer { host.close() }
    host.mapView.setCenter(
      CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
      zoomLevel: zoom, direction: bearing, animated: false
    )
    let basemap = try #require(host.coordinator.appleBasemap)
    basemap.align(with: host.mapView, isSettled: true)

    for fraction in [(0.1, 0.1), (0.9, 0.1), (0.5, 0.5), (0.1, 0.9), (0.9, 0.9)] {
      let point = CGPoint(x: host.mapView.bounds.width * fraction.0, y: host.mapView.bounds.height * fraction.1)
      let coordinate = host.mapView.convert(point, toCoordinateFrom: host.mapView)
      let applePoint = Self.point(for: coordinate, on: basemap, in: host.mapView)
      let offset = hypot(applePoint.x - point.x, applePoint.y - point.y)
      #expect(
        offset < Self.alignmentTolerance,
        "\(offset) points apart, Apple heading \(basemap.mapView.camera.heading), turned \(basemap.isFacingNorthOnly)"
      )
    }
  }

  @Test
  func `a rotated map that Apple keeps facing north turns back to north when it settles`() async throws {
    let host = Host(size: CGSize(width: 390, height: 700), legalBottomClearance: 0)
    defer { host.close() }
    let basemap = try #require(host.coordinator.appleBasemap)
    host.mapView.setCenter(
      CLLocationCoordinate2D(latitude: 20, longitude: -40), zoomLevel: 3, direction: 120, animated: false
    )
    host.coordinator.mapView(host.mapView, regionDidChangeWith: .gestureRotate, animated: false)

    let deadline = ContinuousClock.now + .seconds(20)
    while host.mapView.direction != 0, ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(50))
    }
    #expect(host.mapView.direction == 0)
    basemap.align(with: host.mapView, isSettled: true)
    #expect(!basemap.isFacingNorthOnly)
    #expect(basemap.mapView.transform == .identity)
  }

  @Test
  func `a rotated map zoomed in keeps its heading`() throws {
    let host = Host(size: CGSize(width: 390, height: 700), legalBottomClearance: 0)
    defer { host.close() }
    let basemap = try #require(host.coordinator.appleBasemap)
    host.mapView.setCenter(
      CLLocationCoordinate2D(latitude: 26.37, longitude: -80.1), zoomLevel: 14, direction: 120, animated: false
    )
    host.coordinator.mapView(host.mapView, regionDidChangeWith: .gestureRotate, animated: false)
    #expect(!basemap.isFacingNorthOnly)
    #expect(abs(host.mapView.direction - 120) < 0.01)
  }

  @Test
  func `resizing the map keeps both maps lined up`() throws {
    let host = Host(size: CGSize(width: 390, height: 700), legalBottomClearance: 0)
    defer { host.close() }
    host.mapView.setCenter(CLLocationCoordinate2D(latitude: 26.37, longitude: -80.1), zoomLevel: 11, animated: false)

    host.mapView.frame = CGRect(x: 0, y: 0, width: 700, height: 390)
    host.mapView.layoutIfNeeded()

    let basemap = try #require(host.coordinator.appleBasemap)
    #expect(basemap.mapView.frame == host.mapView.bounds)
    basemap.align(with: host.mapView, isSettled: true)
    let corner = CGPoint(x: 650, y: 350)
    let coordinate = host.mapView.convert(corner, toCoordinateFrom: host.mapView)
    let applePoint = Self.point(for: coordinate, on: basemap, in: host.mapView)
    #expect(abs(applePoint.x - corner.x) < Self.alignmentTolerance)
    #expect(abs(applePoint.y - corner.y) < Self.alignmentTolerance)
  }

  /// Where the Apple map shows `coordinate`, including any turn of the whole view.
  private static func point(
    for coordinate: CLLocationCoordinate2D, on basemap: AppleMapsBasemap, in view: UIView
  ) -> CGPoint {
    basemap.mapView.convert(basemap.mapView.convert(coordinate, toPointTo: basemap.mapView), to: view)
  }

  @MainActor
  private final class Host {
    let coordinator = MC1MapView.Coordinator()
    let window: UIWindow

    var mapView: MLNMapView {
      coordinator.mapView
    }

    init(size: CGSize, legalBottomClearance: CGFloat) {
      window = UIWindow(frame: CGRect(origin: .zero, size: size))
      coordinator.mapView.delegate = coordinator
      coordinator.mapView.frame = window.bounds
      window.addSubview(coordinator.mapView)
      window.makeKeyAndVisible()
      coordinator.syncAppleBasemap(isActive: true, isDarkMode: false, legalBottomClearance: legalBottomClearance)
      coordinator.mapView.layoutIfNeeded()
    }

    func close() {
      coordinator.idleMapView.appleBasemap = nil
      mapView.removeFromSuperview()
      window.isHidden = true
    }
  }
}
