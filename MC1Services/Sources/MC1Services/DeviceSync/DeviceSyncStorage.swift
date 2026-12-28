import Foundation

/// The shared place every device reads and writes its sync file.
public protocol DeviceSyncStorage: Sendable {
  func fileNames() async throws -> [String]
  func read(_ name: String) async throws -> Data
  func write(_ data: Data, to name: String) async throws
  func remove(_ name: String) async throws
}

/// The part of the message store that sync uses.
protocol DeviceSyncStore: Sendable {
  func deviceSyncEnvelope() async throws -> AppBackupEnvelope
  func importDeviceSyncEnvelope(_ envelope: AppBackupEnvelope) async throws -> ImportResult
  /// - Parameter seen: The values `changes` was worked out from, by register key. An unread count that
  ///   differs by now is left alone, because a message arrived in between.
  func applyDeviceSync(
    _ changes: [DeviceSyncRow: [DeviceSyncField: String]],
    seen: [String: String],
    deliveredMessageIDs: Set<UUID>
  ) async throws
}
