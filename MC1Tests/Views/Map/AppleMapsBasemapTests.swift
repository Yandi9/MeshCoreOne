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

  @Test(arguments: [
    (80.0, 844.0, true),
    (300.0, 844.0, true),
    // A Live Map panel at its medium height, the smallest it offers at large text sizes.
    (400.0, 844.0, false),
    (150.0, 390.0, false),
  ])
  func `the legal link counts as visible only where its margins clear all of the chrome`(
    _ bottomClearance: Double, _ height: Double, _ fits: Bool
  ) {
    let safeArea = UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
    #expect(AppleMapsBasemap.canShowLegalLink(safeArea: safeArea, bottomClearance: bottomClearance, height: height) == fits)
    let margins = AppleMapsBasemap.layoutMargins(safeArea: safeArea, bottomClearance: bottomClearance, height: height)
    #expect((margins.bottom == safeArea.bottom + bottomClearance) == fits)
    #expect(margins.top + margins.bottom < height)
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
    #expect(!mapView.isOpaque)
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

  @Test
  func `a panel that leaves no room for the legal link shows Standard until there is room`() throws {
    let host = Host(size: CGSize(width: 390, height: 844), legalBottomClearance: 400)
    defer { host.close() }
    #expect(host.coordinator.appleBasemap == nil)
    #expect(host.coordinator.lastAppliedStyleURL == MapStyleSelection.standard.styleURL(isDarkMode: false))
    #expect(!host.mapView.attributionButton.isHidden)

    host.show(.apple, legalBottomClearance: 200)
    let basemap = try #require(host.coordinator.appleBasemap)
    #expect(host.coordinator.lastAppliedStyleURL == MapStyleSelection.apple.styleURL(isDarkMode: false))

    // Only the map's size changes here, as in an iPad split view.
    host.resize(to: CGSize(width: 844, height: 390))
    #expect(host.coordinator.appleBasemap == nil)
    #expect(basemap.mapView.superview == nil)
    #expect(host.coordinator.lastAppliedStyleURL == MapStyleSelection.standard.styleURL(isDarkMode: false))

    host.resize(to: CGSize(width: 390, height: 844))
    #expect(host.coordinator.appleBasemap != nil)
    #expect(host.coordinator.lastAppliedStyleURL == MapStyleSelection.apple.styleURL(isDarkMode: false))
  }

  @Test
  func `the legal link is above the chrome, takes taps, and is the only part of Apple's map VoiceOver finds`() async throws {
    let clearance: CGFloat = 80
    let host = Host(size: CGSize(width: 390, height: 700))
    defer { host.close() }
    // Live Map learns its panel's height only after the map is on screen.
    host.show(.apple, legalBottomClearance: clearance)
    let mapView = host.mapView
    let basemap = try #require(host.coordinator.appleBasemap)
    try await waitUntil(timeout: Self.settleTimeout, "MapKit shows its legal link") {
      basemap.legalLink != nil
    }
    let link = try #require(basemap.legalLink)

    let frame = link.convert(link.bounds, to: mapView)
    let uncovered = CGRect(
      x: 0, y: 0, width: mapView.bounds.width,
      height: mapView.bounds.height - mapView.safeAreaInsets.bottom - clearance
    )
    #expect(uncovered.insetBy(dx: -0.5, dy: -0.5).contains(frame), "legal link at \(frame), uncovered \(uncovered)")
    // MapKit opens the link from a tap on its map, so the touch has to get past MapLibre to reach it.
    let target = try #require(mapView.hitTest(CGPoint(x: frame.midX, y: frame.midY), with: nil))
    #expect(target.isDescendant(of: basemap.mapView))
    let elsewhere = try #require(mapView.hitTest(CGPoint(x: mapView.bounds.midX, y: mapView.bounds.midY), with: nil))
    #expect(!elsewhere.isDescendant(of: basemap.mapView))
    let logo = CGPoint(x: frame.minX - 40, y: frame.midY)
    #expect(mapView.hitTest(logo, with: nil)?.isDescendant(of: basemap.mapView) == false)

    let elements = (0..<mapView.accessibilityElementCount()).map { mapView.accessibilityElement(at: $0) as? UIView }
    #expect(elements.compactMap(\.self).filter { $0.isDescendant(of: basemap.mapView) } == [link])
    #expect(elements.firstIndex(of: link) == mapView.index(ofAccessibilityElement: link))
    #expect(link.isAccessibilityElement)
    #expect(link.accessibilityLabel?.isEmpty == false)

    host.show(.standard)
    let last = mapView.accessibilityElement(at: mapView.accessibilityElementCount() - 1) as? UIView
    #expect(last === mapView.attributionButton)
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
    (-17.0, 179.95, 9.5, 37.0),
    (-17.0, -179.9, 6.0, 0.0),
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

    var longitudes: [Double] = []
    for fraction in [(0.1, 0.1), (0.9, 0.1), (0.5, 0.5), (0.1, 0.9), (0.9, 0.9)] {
      let point = CGPoint(x: host.mapView.bounds.width * fraction.0, y: host.mapView.bounds.height * fraction.1)
      let coordinate = host.mapView.convert(point, toCoordinateFrom: host.mapView)
      let applePoint = Self.point(for: coordinate, on: basemap, in: host.mapView)
      let offset = Self.distance(from: applePoint, to: point, zoom: zoom, bearing: bearing)
      longitudes.append(coordinate.longitude)
      #expect(
        offset < Self.alignmentTolerance,
        "\(offset) points apart, Apple heading \(basemap.mapView.camera.heading), turned \(basemap.isFacingNorthOnly)"
      )
    }
    if abs(longitude) > 179 {
      #expect(longitudes.contains { $0 > 0 } && longitudes.contains { $0 < 0 }, "the view has to cross the 180th meridian")
    }
  }

  @Test
  func `a rotated map that Apple keeps facing north turns back to north when it settles`() async throws {
    let host = Host(size: CGSize(width: 390, height: 700))
    defer { host.close() }
    let basemap = try #require(host.coordinator.appleBasemap)
    host.turnFarOut(to: 120)
    #expect(basemap.isFacingNorthOnly)

    try await host.waitForNorth()
    basemap.align(with: host.mapView, isSettled: true)
    #expect(!basemap.isFacingNorthOnly)
    #expect(basemap.mapView.transform == .identity)
    #expect(host.coordinator.deepestCallback == 1)
  }

  @Test
  func `picking Apple Maps while zoomed out and rotated turns the map back to north`() async throws {
    let host = Host(size: CGSize(width: 390, height: 700), style: .standard)
    defer { host.close() }
    host.turnFarOut(to: 90)
    #expect(host.mapView.direction == 90)

    host.show(.apple)
    try await host.waitForNorth()
    #expect(host.coordinator.appleBasemap?.mapView.transform == .identity)
  }

  // Each of these cancels a running camera animation, which MapLibre reports through `regionDidChange`.
  // Turning the map from inside that callback used to repeat until the app ran out of stack.

  @Test
  func `touching the map while it turns does not repeat the turn without end`() async throws {
    let host = Host(size: CGSize(width: 390, height: 700))
    defer { host.close() }
    host.turnFarOut(to: 120)
    host.mapView.setDirection(60, animated: true)
    host.mapView.touchesBegan([], with: nil)
    #expect(host.coordinator.deepestCallback == 1)
    try await host.waitForNorth()
    #expect(host.coordinator.deepestCallback == 1)
  }

  @Test
  func `MapLibre straightening a small twist by itself does not repeat the turn without end`() async throws {
    let host = Host(size: CGSize(width: 390, height: 700))
    defer { host.close() }
    host.turnFarOut(to: 5)
    // What MapLibre does right after a twist of less than 7 degrees ends.
    host.mapView.resetNorth()
    #expect(host.coordinator.deepestCallback == 1)
    try await host.waitForNorth()
    #expect(host.coordinator.deepestCallback == 1)
  }

  @Test
  func `turning back to north lets another camera move finish first`() async throws {
    let host = Host(size: CGSize(width: 390, height: 700))
    defer { host.close() }
    host.turnFarOut(to: 120)
    let target = CLLocationCoordinate2D(latitude: 10, longitude: 30)
    host.glide(to: target)
    #expect(host.coordinator.deepestCallback == 1)

    try await host.waitForNorth()
    #expect(abs(host.mapView.centerCoordinate.latitude - target.latitude) < 0.01)
    #expect(abs(host.mapView.centerCoordinate.longitude - target.longitude) < 0.01)
    #expect(abs(host.mapView.zoomLevel - 4) < 0.01)
  }

  @Test
  func `a rotated map zoomed in keeps its heading`() throws {
    let host = Host(size: CGSize(width: 390, height: 700))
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
    let host = Host(size: CGSize(width: 390, height: 700))
    defer { host.close() }
    host.mapView.setCenter(CLLocationCoordinate2D(latitude: 26.37, longitude: -80.1), zoomLevel: 11, animated: false)

    host.resize(to: CGSize(width: 700, height: 390))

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

  /// How far apart two points are on screen. MapKit may place a coordinate past the 180th meridian one world to the side.
  private static func distance(from start: CGPoint, to end: CGPoint, zoom: Double, bearing: Double) -> Double {
    let world = 512 * pow(2, zoom)
    let angle = -bearing * .pi / 180
    return [-world, 0, world]
      .map { hypot(end.x - start.x + $0 * cos(angle), end.y - start.y + $0 * sin(angle)) }
      .min() ?? .infinity
  }

  private static let settleTimeout: Duration = .seconds(20)

  /// Counts how deeply `regionDidChange` nests, and stops passing it on at a depth only endless repetition
  /// reaches, so that bug fails a test instead of crashing the test host.
  private final class CountingCoordinator: MC1MapView.Coordinator {
    private static let depthLimit = 10
    private(set) var deepestCallback = 0
    private var depth = 0

    override func mapView(_ mapView: MLNMapView, regionDidChangeWith reason: MLNCameraChangeReason, animated: Bool) {
      depth += 1
      defer { depth -= 1 }
      deepestCallback = max(deepestCallback, depth)
      guard depth < Self.depthLimit else { return }
      super.mapView(mapView, regionDidChangeWith: reason, animated: animated)
    }
  }

  @MainActor
  private final class Host {
    let coordinator = CountingCoordinator()
    let window: UIWindow

    var mapView: MLNMapView {
      coordinator.mapView
    }

    init(size: CGSize, style: MapStyleSelection = .apple, legalBottomClearance: CGFloat = 0) {
      // Camera animations only advance in a window that is on screen.
      window = if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
        UIWindow(windowScene: scene)
      } else {
        UIWindow()
      }
      window.frame = CGRect(origin: .zero, size: size)
      coordinator.mapView.delegate = coordinator
      coordinator.mapView.frame = window.bounds
      window.addSubview(coordinator.mapView)
      window.makeKeyAndVisible()
      show(style, legalBottomClearance: legalBottomClearance)
    }

    func show(_ style: MapStyleSelection, legalBottomClearance: CGFloat = 0) {
      coordinator.requestedBasemap = MC1MapView.Coordinator.BasemapRequest(
        style: style, isDarkMode: false, isOffline: false, legalBottomClearance: legalBottomClearance
      )
      coordinator.applyBasemap()
      mapView.layoutIfNeeded()
    }

    func resize(to size: CGSize) {
      mapView.frame = CGRect(origin: .zero, size: size)
      mapView.layoutIfNeeded()
    }

    /// Far enough out that Apple's map always faces north.
    func turnFarOut(to direction: CLLocationDirection) {
      mapView.setCenter(CLLocationCoordinate2D(latitude: 20, longitude: -40), zoomLevel: 3, direction: direction, animated: false)
    }

    /// Not inline in the async tests: there, Swift picks the variant that waits for the animation.
    func glide(to center: CLLocationCoordinate2D) {
      mapView.setCenter(center, zoomLevel: 4, direction: 120, animated: true)
    }

    func waitForNorth() async throws {
      try await waitUntil(timeout: settleTimeout, "the map turns back to north") {
        self.mapView.direction == 0 && !self.coordinator.isUserInteracting
      }
    }

    func close() {
      coordinator.idleMapView.appleBasemap = nil
      mapView.removeFromSuperview()
      window.isHidden = true
    }
  }
}
