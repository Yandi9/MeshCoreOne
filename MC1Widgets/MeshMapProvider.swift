import UIKit
import WidgetKit

struct MeshMapEntry: TimelineEntry {
  let date: Date
  /// Nil until the app has saved a radio's nodes.
  let snapshot: MeshMapSnapshot?
  let picture: MeshMapPicture?
}

/// The map behind the marks, and where the marks go.
struct MeshMapPicture: Sendable {
  let size: CGSize
  /// In the order of `MeshMapSnapshot.positions`.
  var points: [CGPoint]
  /// Nil when the map couldn't be drawn, such as offline. The marks then show on a plain background.
  var lightMap: UIImage?
  var darkMap: UIImage?
}

struct MeshMapProvider: TimelineProvider {
  /// The app reloads the widget when the mesh changes. This only lets nodes that went quiet dim.
  private static let refreshInterval: TimeInterval = 6 * 60 * 60
  private static let missingMapRetryInterval: TimeInterval = 30 * 60

  func placeholder(in context: Context) -> MeshMapEntry {
    let size = MeshMapLayout.mapSize(in: context.displaySize)
    let picture = MeshMapViewport(fitting: MeshMapSnapshot.sample.positions, in: size).map { viewport in
      MeshMapPicture(size: size, points: MeshMapSnapshot.sample.positions.map(viewport.point))
    }
    return MeshMapEntry(date: .now, snapshot: .sample, picture: picture)
  }

  func getSnapshot(in context: Context, completion: @escaping @Sendable (MeshMapEntry) -> Void) {
    let saved = MeshMapSnapshotStore.appGroup?.read()
    let snapshot = saved ?? (context.isPreview ? .sample : nil)
    let size = MeshMapLayout.mapSize(in: context.displaySize)
    let scale = Self.scale(for: context)
    Task {
      await completion(Self.entry(for: snapshot, size: size, scale: scale))
    }
  }

  func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<MeshMapEntry>) -> Void) {
    let snapshot = MeshMapSnapshotStore.appGroup?.read()
    let size = MeshMapLayout.mapSize(in: context.displaySize)
    let scale = Self.scale(for: context)
    Task {
      let entry = await Self.entry(for: snapshot, size: size, scale: scale)
      let isMissingMap = entry.picture.map { $0.lightMap == nil || $0.darkMap == nil } ?? false
      let interval = isMissingMap ? Self.missingMapRetryInterval : Self.refreshInterval
      completion(Timeline(entries: [entry], policy: .after(entry.date + interval)))
    }
  }

  private static func entry(for snapshot: MeshMapSnapshot?, size: CGSize, scale: CGFloat) async -> MeshMapEntry {
    var picture: MeshMapPicture?
    if let snapshot, !snapshot.nodes.isEmpty {
      picture = await MeshMapRenderer.picture(of: snapshot.positions, size: size, scale: scale)
    }
    return MeshMapEntry(date: .now, snapshot: snapshot, picture: picture)
  }

  private static func scale(for context: Context) -> CGFloat {
    context.environmentVariants.displayScale?.max() ?? 2
  }
}

extension MeshMapSnapshot {
  /// Stands in for real nodes in the widget gallery.
  static let sample = MeshMapSnapshot(
    radioID: UUID(),
    radioName: "MeshCore One",
    ownPosition: Position(latitude: 37.7749, longitude: -122.4194),
    isPhonePosition: false,
    candidates: [
      Node(kind: .repeater, position: Position(latitude: 37.7544, longitude: -122.4477), lastHeard: .now),
      Node(kind: .repeater, position: Position(latitude: 37.8021, longitude: -122.4058), lastHeard: .now),
      Node(kind: .person, position: Position(latitude: 37.7694, longitude: -122.4862), lastHeard: .now),
      Node(kind: .person, position: Position(latitude: 37.7880, longitude: -122.4324), lastHeard: .now),
      Node(kind: .room, position: Position(latitude: 37.7599, longitude: -122.4148), lastHeard: .now)
    ]
  )
}
