import Foundation

/// The north-up window of the Web Mercator world that shows a set of positions in a small picture.
struct MeshMapViewport: Equatable, Sendable {
  /// Room for the marks themselves and, at the bottom, for the attribution Apple draws on its maps.
  private static let topMargin: CGFloat = 12
  private static let sideMargin: CGFloat = 12
  private static let bottomMargin: CGFloat = 22

  /// Keeps a single node, or several at one place, from zooming in to a street corner.
  private static let minimumWidthMeters = 2000.0
  private static let equatorMeters = 40_075_017.0
  /// Where Web Mercator ends.
  private static let maximumLatitude = 85.05

  let size: CGSize
  /// In units of the whole world's width, from its top-left corner. Crosses 1 past the 180th meridian.
  let worldRect: CGRect

  /// Nil when there is nothing to fit or no room to fit it in.
  init?(fitting positions: [MeshMapSnapshot.Position], in size: CGSize) {
    let innerWidth = size.width - 2 * Self.sideMargin
    let innerHeight = size.height - Self.topMargin - Self.bottomMargin
    guard innerWidth > 0, innerHeight > 0, let first = positions.first else { return nil }

    // Taking every longitude the short way round from the first keeps a mesh that
    // straddles the 180th meridian together.
    let origin = Self.project(first)
    var (minX, maxX, minY, maxY) = (origin.x, origin.x, origin.y, origin.y)
    for position in positions {
      let point = Self.wrap(Self.project(position), near: origin.x)
      (minX, maxX) = (min(minX, point.x), max(maxX, point.x))
      (minY, maxY) = (min(minY, point.y), max(maxY, point.y))
    }

    let metersPerWorld = Self.equatorMeters * cos(Self.radians(first.latitude))
    let worldPerPoint = max(
      (maxX - minX) / innerWidth,
      (maxY - minY) / innerHeight,
      Self.minimumWidthMeters / metersPerWorld / innerWidth
    )
    let left = (minX + maxX) / 2 - size.width / 2 * worldPerPoint
    let top = (minY + maxY) / 2 - (Self.topMargin + innerHeight / 2) * worldPerPoint
    self.size = size
    worldRect = CGRect(
      x: left - left.rounded(.down),
      y: top,
      width: size.width * worldPerPoint,
      height: size.height * worldPerPoint
    )
  }

  /// Where a position lands in the picture, from its top-left corner.
  func point(for position: MeshMapSnapshot.Position) -> CGPoint {
    let world = Self.wrap(Self.project(position), near: worldRect.midX)
    return CGPoint(
      x: (world.x - worldRect.minX) / worldRect.width * size.width,
      y: (world.y - worldRect.minY) / worldRect.height * size.height
    )
  }

  private static func project(_ position: MeshMapSnapshot.Position) -> CGPoint {
    CGPoint(
      x: (position.longitude + 180) / 360,
      y: 0.5 - asinh(tan(radians(position.latitude))) / (2 * .pi)
    )
  }

  private static func wrap(_ point: CGPoint, near x: CGFloat) -> CGPoint {
    CGPoint(x: point.x - (point.x - x).rounded(), y: point.y)
  }

  private static func radians(_ latitude: Double) -> Double {
    min(maximumLatitude, max(-maximumLatitude, latitude)) * .pi / 180
  }
}
