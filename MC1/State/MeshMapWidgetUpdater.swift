import Foundation
import OSLog

/// Keeps the Mesh Map widget's file current while the app runs.
///
/// Contact changes come in bursts, also with the app in the background, and WidgetKit budgets
/// background reloads. So changes are gathered and spaced out, and the widget reloads only when
/// it would look different.
@MainActor
final class MeshMapWidgetUpdater {
  static let gatheringDelay: Duration = .seconds(2)
  static let foregroundInterval: Duration = .seconds(60)
  static let backgroundInterval: Duration = .seconds(300)

  private let logger = Logger(subsystem: "com.mc1", category: "MeshMapWidget")
  private let store: MeshMapSnapshotStore
  private let clock: any Clock<Duration>
  private let isInForeground: @MainActor () -> Bool
  /// Takes the last published snapshot. Returns nil without a radio, and throws when
  /// the data can't be read, which leaves the widget as it is.
  private let makeSnapshot: @MainActor (MeshMapSnapshot?) async throws -> MeshMapSnapshot?
  private let reloadWidget: @MainActor () -> Void

  private var published: MeshMapSnapshot?
  private var needsUpdate = false
  private var isUpdating = false
  private var updateTask: Task<Void, Never>?

  init(
    store: MeshMapSnapshotStore,
    clock: (any Clock<Duration>)? = nil,
    isInForeground: @escaping @MainActor () -> Bool,
    makeSnapshot: @escaping @MainActor (MeshMapSnapshot?) async throws -> MeshMapSnapshot?,
    reloadWidget: @escaping @MainActor () -> Void
  ) {
    self.store = store
    self.clock = clock ?? ContinuousClock()
    self.isInForeground = isInForeground
    self.makeSnapshot = makeSnapshot
    self.reloadWidget = reloadWidget
    published = store.read()
  }

  /// Publishes shortly, or once the interval since the last update has passed.
  func setNeedsUpdate() {
    needsUpdate = true
    guard updateTask == nil else { return }
    updateTask = Task {
      try? await clock.sleep(for: Self.gatheringDelay)
      while needsUpdate {
        await updateNow()
        try? await clock.sleep(for: isInForeground() ? Self.foregroundInterval : Self.backgroundInterval)
      }
      updateTask = nil
    }
  }

  /// Publishes without waiting, for when the user leaves the app and may look at the widget next.
  func updateNow() async {
    guard !isUpdating else { return }
    isUpdating = true
    defer { isUpdating = false }
    needsUpdate = false
    do {
      let snapshot = try await makeSnapshot(published)
      guard snapshot != published else { return }
      let looksSame = MeshMapSnapshot.looksSame(snapshot, published, at: .now)
      try store.write(snapshot)
      published = snapshot
      if !looksSame { reloadWidget() }
    } catch {
      logger.debug("Mesh Map widget not updated: \(error.localizedDescription, privacy: .public)")
    }
  }
}
