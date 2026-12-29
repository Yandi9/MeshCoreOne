import CoreLocation
import MapKit
import MapLibre
import UIKit

/// Apple's standard map, drawn behind a transparent MapLibre map.
///
/// Apple Maps has no tile service MapLibre could load, so MapKit draws the basemap and MapLibre
/// keeps drawing pins, lines, and the grid on top. The MapLibre map owns every gesture and the
/// camera; `align(with:)` copies that camera to MapKit.
@MainActor
final class AppleMapsBasemap {
  enum Limits {
    /// Closest MapLibre zoom that MapKit can also show. Past it MapKit stops zooming and pins would drift.
    static let maximumZoom = 19.0
    /// MapKit and MapLibre use different perspective, so a tilted camera cannot line up.
    static let maximumPitch: CGFloat = 0

    /// Farthest zoom at which one world still covers the view at any bearing, because MapKit
    /// does not zoom out past the edge of the world.
    static func minimumZoom(for size: CGSize) -> Double {
      let diagonal = hypot(Double(size.width), Double(size.height))
      guard diagonal > worldWidthAtZoomZero else { return 0 }
      return min(maximumZoom, log2(diagonal / worldWidthAtZoomZero))
    }
  }

  /// Width of MapLibre's world in screen points at zoom 0. It doubles with each zoom level.
  private nonisolated static let worldWidthAtZoomZero = 512.0

  private struct Viewport: Equatable {
    let latitude: Double
    let longitude: Double
    let heading: Double
    let zoom: Double

    var center: CLLocationCoordinate2D {
      CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var mapPointsPerPoint: Double {
      MKMapSize.world.width / (worldWidthAtZoomZero * pow(2, zoom))
    }
  }

  private struct Layout: Equatable {
    let bounds: CGRect
    let margins: UIEdgeInsets
  }

  private enum Calibration {
    /// Starting guess for MapKit's vertical field of view. Measured against the real map right after.
    static let assumedFieldOfViewDegrees = 30.0
    /// Largest scale error left uncorrected: about a quarter point at the edge of a phone screen.
    static let scaleTolerance = 0.0005
    /// Retries after a layout change, for a MapKit view that is not measurable yet.
    static let maximumAttempts = 10
    /// Fraction of the shorter side between the map center and each measured point.
    static let sampleOffset = 0.25
    /// Largest rotation error left uncorrected, in radians: about half a point at the corner of a phone screen.
    static let rotationTolerance = 0.001
  }

  /// The line between two points north and south of the center, as each map draws it.
  private struct Sample {
    let expected: CGVector
    let measured: CGVector

    /// How much larger MapKit draws the map than MapLibre does; 1 when they match.
    var scale: Double {
      hypot(measured.dx, measured.dy) / hypot(expected.dx, expected.dy)
    }

    /// Turn, in radians, that brings MapKit's line onto MapLibre's.
    var rotation: Double {
      atan2(
        measured.dx * expected.dy - measured.dy * expected.dx,
        measured.dx * expected.dx + measured.dy * expected.dy
      )
    }
  }

  /// Largest share of the view height the legal label may be lifted by.
  private static let maximumMarginFraction: CGFloat = 0.4
  /// The legal link and logo are the only views this small in a map with no annotations or controls.
  private static let maximumLegalLinkHeight: CGFloat = 44
  /// Extra room around the legal link for a finger, because its text is only about 11 points high.
  private static let legalLinkTouchSlop: CGFloat = 8

  let mapView = MKMapView()

  /// Extra space below Apple's logo and legal link, so overlay chrome does not cover them.
  var legalBottomClearance: CGFloat = 0 {
    didSet {
      guard oldValue != legalBottomClearance else { return }
      mapView.superview?.setNeedsLayout()
    }
  }

  var isDarkMode = false {
    didSet { mapView.overrideUserInterfaceStyle = isDarkMode ? .dark : .light }
  }

  /// True while MapKit does not take the camera's heading. It always faces north when zoomed far out.
  private(set) var isFacingNorthOnly = false

  /// MapKit's eye distance expressed in screen points. It depends only on the view's layout, so
  /// multiplying by meters per screen point gives the camera distance for any zoom and latitude.
  private var eyeDistanceInPoints = 0.0
  private var isCalibrated = false
  private var calibrationAttempts = 0
  private var lastViewport: Viewport?
  private var lastLayout: Layout?

  init() {
    // `.flat` keeps the Web Mercator projection MapLibre uses; `.realistic` becomes a globe when zoomed out.
    mapView.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .flat)
    mapView.overrideUserInterfaceStyle = .light
    mapView.showsUserLocation = false
    mapView.showsCompass = false
    mapView.showsScale = false
    mapView.isScrollEnabled = false
    mapView.isZoomEnabled = false
    mapView.isPitchEnabled = false
    // MapKit ignores the camera's heading while rotation is disabled.
    mapView.isRotateEnabled = true
    mapView.insetsLayoutMarginsFromSafeArea = false
  }

  // MARK: - Layout

  /// Fills `host` behind MapLibre's own views.
  func layout(in host: UIView) {
    // MapLibre inserts its Metal view at the back when it creates one late, after a background launch.
    if host.subviews.first !== mapView {
      host.sendSubviewToBack(mapView)
    }
    let layout = Layout(
      bounds: host.bounds,
      margins: Self.layoutMargins(
        safeArea: host.safeAreaInsets,
        bottomClearance: legalBottomClearance,
        height: host.bounds.height
      )
    )
    guard layout != lastLayout else { return }
    lastLayout = layout
    // A view's frame is undefined while it is turned.
    mapView.transform = .identity
    mapView.frame = layout.bounds
    mapView.layoutMargins = layout.margins
    mapView.layoutIfNeeded()

    let halfFieldOfView = Calibration.assumedFieldOfViewDegrees / 2 * .pi / 180
    eyeDistanceInPoints = Double(layout.bounds.height) / 2 / tan(halfFieldOfView)
    isCalibrated = false
    calibrationAttempts = 0
    lastViewport = nil
  }

  /// Whether Apple's logo and legal link fit above the safe area and overlay chrome. The margins below take
  /// the same space from the top, so a panel near half the view's height leaves no room.
  static func canShowLegalLink(safeArea: UIEdgeInsets, bottomClearance: CGFloat, height: CGFloat) -> Bool {
    safeArea.bottom + bottomClearance <= height * maximumMarginFraction
  }

  /// Margins that lift Apple's logo and legal link clear of the safe area and overlay chrome.
  /// Opposite sides match, because MapKit centers its camera within the margins.
  static func layoutMargins(safeArea: UIEdgeInsets, bottomClearance: CGFloat, height: CGFloat) -> UIEdgeInsets {
    let vertical = min(safeArea.bottom + bottomClearance, height * maximumMarginFraction)
    let horizontal = max(safeArea.left, safeArea.right)
    return UIEdgeInsets(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
  }

  /// Apple's legal link. MapKit has no API for it, so this goes by size: only the link and Apple's logo
  /// are this small in a map without annotations or controls, and the link is the lower of the two.
  var legalLink: UIView? {
    mapView.subviews
      .filter { view in
        !view.isHidden && view.bounds.width > 1 && view.bounds.height > 1
          && view.bounds.height <= Self.maximumLegalLinkHeight && view.bounds.width < mapView.bounds.width / 2
      }
      .min { $0.bounds.height < $1.bounds.height }
  }

  /// The part of Apple's map to send a touch to when `point` is on the legal link, the one place where the
  /// basemap takes touches. The link does not take them itself; MapKit's own map handles the tap.
  func legalLinkTarget(at point: CGPoint, in host: UIView, with event: UIEvent?) -> UIView? {
    guard let legalLink else { return nil }
    let slop = Self.legalLinkTouchSlop
    guard legalLink.bounds.insetBy(dx: -slop, dy: -slop).contains(host.convert(point, to: legalLink)) else { return nil }
    return mapView.hitTest(host.convert(point, to: mapView), with: event)
  }

  // MARK: - Camera

  /// Moves MapKit to the MapLibre camera. Cheap when the camera has not changed, so it can run every frame.
  /// - Parameter isSettled: Pass true once the camera rests, to check the scale against the real map again.
  func align(with map: MLNMapView, isSettled: Bool = false) {
    guard map.bounds.width > 1, map.bounds.height > 1, eyeDistanceInPoints > 0,
          let viewport = Self.viewport(of: map) else { return }
    let didMove = viewport != lastViewport
    if didMove {
      lastViewport = viewport
      apply(viewport)
    }
    if isSettled {
      calibrate(viewport, against: map)
    } else if !isCalibrated, calibrationAttempts < Calibration.maximumAttempts {
      calibrationAttempts += 1
      calibrate(viewport, against: map)
    }
    if didMove || isSettled {
      matchRotation(viewport, against: map)
    }
  }

  private static func viewport(of map: MLNMapView) -> Viewport? {
    // Converting the middle of the view ignores MapLibre's content inset, which shifts `centerCoordinate`.
    let center = map.convert(CGPoint(x: map.bounds.midX, y: map.bounds.midY), toCoordinateFrom: map)
    guard CLLocationCoordinate2DIsValid(center), map.zoomLevel.isFinite else { return nil }
    return Viewport(
      latitude: center.latitude,
      longitude: center.longitude,
      heading: map.direction,
      zoom: map.zoomLevel
    )
  }

  private func apply(_ viewport: Viewport) {
    let metersPerPoint = viewport.mapPointsPerPoint * MKMetersPerMapPointAtLatitude(viewport.latitude)
    let camera = MKMapCamera(
      lookingAtCenter: viewport.center,
      fromDistance: eyeDistanceInPoints * metersPerPoint,
      pitch: 0,
      heading: viewport.heading
    )
    mapView.setCamera(camera, animated: false)
  }

  /// Turns the whole view by whatever part of the heading MapKit did not take, so pins stay on their
  /// places while the user rotates a map that is zoomed far out.
  private func matchRotation(_ viewport: Viewport, against map: MLNMapView) {
    let rotation = viewport.heading == 0 ? 0 : measure(viewport, against: map)?.rotation ?? 0
    isFacingNorthOnly = abs(rotation) > Calibration.rotationTolerance
    let transform = isFacingNorthOnly ? CGAffineTransform(rotationAngle: rotation) : .identity
    if mapView.transform != transform {
      mapView.transform = transform
    }
  }

  /// Corrects `eyeDistanceInPoints` from what MapKit actually shows. A correction that does not bring the
  /// maps closer is undone, so a camera MapKit refuses or has not applied yet cannot skew later frames.
  private func calibrate(_ viewport: Viewport, against map: MLNMapView) {
    guard let scale = measure(viewport, against: map)?.scale else { return }
    guard abs(scale - 1) > Calibration.scaleTolerance else {
      isCalibrated = true
      return
    }
    let previous = eyeDistanceInPoints
    eyeDistanceInPoints *= scale
    apply(viewport)

    if let corrected = measure(viewport, against: map)?.scale, abs(corrected - 1) < abs(scale - 1) {
      isCalibrated = abs(corrected - 1) <= Calibration.scaleTolerance
    } else {
      eyeDistanceInPoints = previous
      apply(viewport)
    }
  }

  /// Compares what both maps show around the center. Nil when either map cannot be measured yet.
  private func measure(_ viewport: Viewport, against map: MLNMapView) -> Sample? {
    let offsetInPoints = Double(min(map.bounds.width, map.bounds.height)) * Calibration.sampleOffset
    let offset = offsetInPoints * viewport.mapPointsPerPoint
    let center = MKMapPoint(viewport.center)
    // Both points share the center's longitude so neither can wrap around the antimeridian.
    let north = MKMapPoint(x: center.x, y: center.y - offset).coordinate
    let south = MKMapPoint(x: center.x, y: center.y + offset).coordinate
    guard CLLocationCoordinate2DIsValid(north), CLLocationCoordinate2DIsValid(south) else { return nil }

    let sample = Sample(
      expected: Self.line(map.convert(north, toPointTo: map), map.convert(south, toPointTo: map)),
      measured: Self.line(mapView.convert(north, toPointTo: mapView), mapView.convert(south, toPointTo: mapView))
    )
    guard sample.scale.isFinite, sample.scale > 0, sample.rotation.isFinite else { return nil }
    return sample
  }

  private static func line(_ start: CGPoint, _ end: CGPoint) -> CGVector {
    CGVector(dx: end.x - start.x, dy: end.y - start.y)
  }
}
