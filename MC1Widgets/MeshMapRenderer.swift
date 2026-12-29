import MapKit
import UIKit

/// Draws the Mesh Map widget's background with Apple's map snapshotter, whose attribution stays in the picture.
@MainActor
enum MeshMapRenderer {
  private struct RenderedMap: Sendable {
    let image: UIImage
    let points: [CGPoint]
  }

  /// WidgetKit ends an extension that keeps it waiting, and a snapshot may not come back on a weak connection.
  private static let timeout: Duration = .seconds(8)

  /// Renders light and dark one after the other, which keeps peak memory to a single map.
  static func picture(of positions: [MeshMapSnapshot.Position], size: CGSize, scale: CGFloat) async -> MeshMapPicture? {
    guard let viewport = MeshMapViewport(fitting: positions, in: size) else { return nil }
    var picture = MeshMapPicture(size: size, points: positions.map(viewport.point))
    guard let light = await map(of: positions, in: viewport, style: .light, scale: scale) else { return picture }
    picture.lightMap = light.image
    picture.points = light.points
    picture.darkMap = await map(of: positions, in: viewport, style: .dark, scale: scale)?.image
    return picture
  }

  private static func map(
    of positions: [MeshMapSnapshot.Position],
    in viewport: MeshMapViewport,
    style: UIUserInterfaceStyle,
    scale: CGFloat
  ) async -> RenderedMap? {
    let snapshotter = MKMapSnapshotter(options: options(for: viewport, style: style, scale: scale))
    let results = AsyncStream<RenderedMap> { continuation in
      snapshotter.start { snapshot, _ in
        if let snapshot {
          continuation.yield(RenderedMap(
            image: snapshot.image,
            points: positions.map { point(for: $0, in: snapshot, viewport: viewport) }
          ))
        }
        continuation.finish()
      }
      let timer = Task {
        try await Task.sleep(for: timeout)
        continuation.finish()
      }
      continuation.onTermination = { _ in timer.cancel() }
    }
    var rendered: RenderedMap?
    for await map in results {
      rendered = map
      break
    }
    snapshotter.cancel()
    return rendered
  }

  private static func options(
    for viewport: MeshMapViewport,
    style: UIUserInterfaceStyle,
    scale: CGFloat
  ) -> MKMapSnapshotter.Options {
    let configuration = MKStandardMapConfiguration(emphasisStyle: .muted)
    configuration.pointOfInterestFilter = .excludingAll
    let options = MKMapSnapshotter.Options()
    options.preferredConfiguration = configuration
    options.size = viewport.size
    options.traitCollection = UITraitCollection { traits in
      traits.userInterfaceStyle = style
      traits.displayScale = scale
    }
    let world = MKMapSize.world
    options.mapRect = MKMapRect(
      x: viewport.worldRect.minX * world.width,
      y: viewport.worldRect.minY * world.height,
      width: viewport.worldRect.width * world.width,
      height: viewport.worldRect.height * world.height
    )
    return options
  }

  /// The viewport's own point stands in when the snapshot puts a position outside the picture,
  /// as it might for a mesh that straddles the 180th meridian.
  private nonisolated static func point(
    for position: MeshMapSnapshot.Position,
    in snapshot: MKMapSnapshotter.Snapshot,
    viewport: MeshMapViewport
  ) -> CGPoint {
    let point = snapshot.point(for: CLLocationCoordinate2D(latitude: position.latitude, longitude: position.longitude))
    return CGRect(origin: .zero, size: viewport.size).contains(point) ? point : viewport.point(for: position)
  }
}
