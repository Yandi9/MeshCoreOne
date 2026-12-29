import MC1WatchShared

/// Supplies what the Apple Watch app shows. `AppState` is the live one.
@MainActor
protocol WatchDataSource: AnyObject {
  /// The radio status and chat list as they are now. Throws when they cannot be read.
  func makeWatchSnapshot() async throws -> WatchSnapshot
}

extension AppState: WatchDataSource {}
