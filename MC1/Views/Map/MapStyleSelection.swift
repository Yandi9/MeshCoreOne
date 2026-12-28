import SwiftUI

/// Map style options for the Map tab
enum MapStyleSelection: String, CaseIterable, Hashable {
  case standard
  case apple
  case satellite
  case topo

  var label: String {
    switch self {
    case .standard: L10n.Map.Map.Style.standard
    case .apple: L10n.Map.Map.Style.apple
    case .satellite: L10n.Map.Map.Style.satellite
    case .topo: L10n.Map.Map.Style.topo
    }
  }

  var requiresNetwork: Bool {
    switch self {
    case .standard: false
    case .apple: true
    case .satellite: true
    case .topo: false
    }
  }

  var offlineMapLayer: OfflineMapLayer {
    switch self {
    case .standard: .base
    case .apple: .base
    case .satellite: .base
    case .topo: .topo
    }
  }

  func usesDarkBasemap(isDarkMode: Bool, isOffline: Bool) -> Bool {
    switch self {
    case .standard, .apple: isDarkMode && !isOffline
    case .satellite, .topo: false
    }
  }

  /// Whether MapKit draws the basemap. Offline falls back to the downloaded packs, which MapKit cannot read.
  func usesAppleBasemap(isOffline: Bool) -> Bool {
    self == .apple && !isOffline
  }

  /// Standard, satellite, and topo use the same base vector style; satellite/topo add raster overlays at runtime.
  /// Apple uses an empty, transparent style so the MapKit map behind MapLibre shows through.
  /// When offline, always returns Liberty — offline packs are downloaded against that style
  /// and MapLibre serves cached tiles only for the exact style URL used during download.
  func styleURL(isDarkMode: Bool, isOffline: Bool = false) -> URL {
    if usesAppleBasemap(isOffline: isOffline) {
      guard let overlay = Bundle.main.url(forResource: "apple-maps-overlay", withExtension: "json") else {
        fatalError("Missing bundled Apple Maps overlay style")
      }
      return overlay
    }
    let useDark = isDarkMode && !isOffline
    let url = useDark ? MapTileURLs.openFreeMapDark : MapTileURLs.openFreeMapLiberty
    guard let result = URL(string: url) else {
      fatalError("Invalid map tile URL constant: \(url)")
    }
    return result
  }
}
