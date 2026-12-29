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
  /// Adds another device's records and gives every conversation its newest values, in one save.
  func mergeDeviceSync(_ merge: DeviceSyncMerge) async throws -> DeviceSyncMergeResult
  /// - Parameter seen: The values `changes` was worked out from, by register key. A value that differs
  ///   by now is left alone, because the person or a new message changed it in between.
  func applyDeviceSync(_ changes: [DeviceSyncRow: [DeviceSyncField: String]], seen: [String: String]) async throws
}
