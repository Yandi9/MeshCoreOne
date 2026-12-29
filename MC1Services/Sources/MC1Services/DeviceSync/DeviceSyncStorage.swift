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
  /// Works out the plan and saves it in one step.
  func mergeDeviceSync(_ merge: DeviceSyncMerge) async throws -> DeviceSyncMergeResult
}
