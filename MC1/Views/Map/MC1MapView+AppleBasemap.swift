import MapLibre
import UIKit

extension MC1MapView.Coordinator {
  private enum MapLibreDefaults {
    static let minimumZoom = 0.0
    static let maximumZoom = 22.0
    static let maximumPitch: CGFloat = 60
  }

  struct BasemapRequest {
    let style: MapStyleSelection
    let isDarkMode: Bool
    let isOffline: Bool
    let legalBottomClearance: CGFloat?
  }

  var appleBasemap: AppleMapsBasemap? {
    idleMapView.appleBasemap
  }

  /// Shows the requested style. Standard stands in for Apple Maps while a panel leaves no room for
  /// Apple's logo and legal link, because those must not stay covered.
  func applyBasemap() {
    guard let request = requestedBasemap else { return }
    // There is no size to judge by before the first layout, which calls this again.
    let hasRoom = mapView.bounds.height <= 1 || AppleMapsBasemap.canShowLegalLink(
      safeArea: mapView.safeAreaInsets,
      bottomClearance: request.legalBottomClearance ?? 0,
      height: mapView.bounds.height
    )
    let style = request.style == .apple && !hasRoom ? .standard : request.style
    syncAppleBasemap(
      isActive: style.usesAppleBasemap(isOffline: request.isOffline),
      isDarkMode: request.isDarkMode,
      legalBottomClearance: request.legalBottomClearance
    )

    // Style URL change — compare against our tracked value, not mapView.styleURL
    // which MapLibre may transiently nil during layout/rotation.
    let newStyleURL = style.styleURL(isDarkMode: request.isDarkMode, isOffline: request.isOffline)
    if lastAppliedStyleURL != newStyleURL {
      lastAppliedStyleURL = newStyleURL
      isStyleLoaded = false
      wakeFrameRate()
      mapView.styleURL = newStyleURL
    }
  }

  /// Shows or removes the Apple map behind MapLibre, and limits MapLibre to cameras MapKit can match.
  func syncAppleBasemap(isActive: Bool, isDarkMode: Bool, legalBottomClearance: CGFloat?) {
    if isActive != (appleBasemap != nil) {
      wakeFrameRate()
      idleMapView.appleBasemap = isActive ? AppleMapsBasemap() : nil
      mapView.maximumPitch = isActive ? AppleMapsBasemap.Limits.maximumPitch : MapLibreDefaults.maximumPitch
      mapView.maximumZoomLevel = isActive ? AppleMapsBasemap.Limits.maximumZoom : MapLibreDefaults.maximumZoom
      // MapKit shows its own logo and legal link, and no MapLibre-hosted tiles are visible to credit.
      mapView.showsLogoView = !isActive
      mapView.showsAttributionButton = !isActive
      updateMinimumZoom()
    }
    guard let appleBasemap else { return }
    if appleBasemap.isDarkMode != isDarkMode {
      appleBasemap.isDarkMode = isDarkMode
    }
    appleBasemap.legalBottomClearance = legalBottomClearance ?? 0
  }

  /// Checks both maps against each other once the camera rests. If Apple's map did not take the heading,
  /// turns back to north the way Apple's Maps app does, instead of leaving its labels tilted.
  func settleAppleBasemap() {
    guard let appleBasemap else { return }
    appleBasemap.align(with: mapView, isSettled: true)
    guard appleBasemap.isFacingNorthOnly, !isReturningToNorth else { return }
    isReturningToNorth = true
    // Never from inside a camera callback: `setDirection` first cancels the running animation, and MapLibre
    // reports that cancellation through the same callback before clearing the animation, without end.
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      defer { isReturningToNorth = false }
      // A gesture or another animation settles by itself when it ends, so leave it alone.
      guard !isDismantled, isCameraAtRest, self.appleBasemap?.isFacingNorthOnly == true else { return }
      wakeFrameRate()
      mapView.setDirection(0, animated: true)
    }
  }

  func updateMinimumZoom() {
    mapView.minimumZoomLevel = appleBasemap == nil
      ? MapLibreDefaults.minimumZoom
      : AppleMapsBasemap.Limits.minimumZoom(for: mapView.bounds.size)
  }
}
