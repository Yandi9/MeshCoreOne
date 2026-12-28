import MapLibre
import UIKit

extension MC1MapView.Coordinator {
  private enum MapLibreDefaults {
    static let minimumZoom = 0.0
    static let maximumZoom = 22.0
    static let maximumPitch: CGFloat = 60
  }

  var appleBasemap: AppleMapsBasemap? {
    idleMapView.appleBasemap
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

  func updateMinimumZoom() {
    mapView.minimumZoomLevel = appleBasemap == nil
      ? MapLibreDefaults.minimumZoom
      : AppleMapsBasemap.Limits.minimumZoom(for: mapView.bounds.size)
  }
}
