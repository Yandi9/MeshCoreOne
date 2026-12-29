import CryptoKit
import Foundation

/// What one device saves to the shared folder. Each device writes only its own file,
/// so two devices never edit the same one.
struct DeviceSyncFile: Codable, Sendable {
  /// 2 lists unread messages instead of counting them. 3 gives a message one name on every device.
  static let currentVersion = 3
  static let fileExtension = "mc1sync"
  private static let namePrefix = "MC1-"

  let formatVersion: Int
  let deviceID: UUID
  let deviceName: String
  let savedAt: Date
  /// Compressed `[String: DeviceSyncRegister]`.
  let registers: Data
  /// Compressed `[String: [String]]`: the messages nobody has read on this device, by conversation.
  let unread: Data?
  /// The same format as a `.mc1backup` file.
  let backup: Data

  static func name(for deviceID: UUID) -> String {
    "\(namePrefix)\(deviceID.uuidString).\(fileExtension)"
  }

  static func isSyncFile(_ name: String) -> Bool {
    name.hasPrefix(namePrefix) && name.hasSuffix(".\(fileExtension)")
  }

  init(
    deviceName: String,
    savedAt: Date,
    state: DeviceSyncState,
    envelope: AppBackupEnvelope
  ) throws {
    formatVersion = Self.currentVersion
    deviceID = state.deviceID
    self.deviceName = deviceName
    self.savedAt = savedAt
    let encoder = makeBackupJSONEncoder()
    registers = try encoder.encode(state.registers).zlibCompressed()
    unread = try encoder.encode(state.unread.mapValues { $0.messages.sorted() }.filter { !$0.value.isEmpty }).zlibCompressed()
    backup = try encoder.encode(envelope).zlibCompressed()
  }

  /// Fingerprint of the synced content, without the save date, to skip uploads that change nothing.
  var digest: Data {
    var hasher = SHA256()
    hasher.update(data: registers)
    hasher.update(data: unread ?? Data())
    hasher.update(data: backup)
    return Data(hasher.finalize())
  }

  func decodedRegisters() throws -> [String: DeviceSyncRegister] {
    try Self.decode([String: DeviceSyncRegister].self, from: registers)
  }

  /// - Parameter registers: The newest values from every file, not just this one. A value that was already
  ///   replaced elsewhere, like a block that was lifted, must not take effect on the way.
  func contents(withNewest registers: [String: DeviceSyncRegister]) throws -> DeviceSyncMerge.Peer {
    let envelope = try parseBackup(data: backup)
    return try DeviceSyncMerge.Peer(
      envelope: envelope,
      registers: registers,
      // Before version 3 only the counts can be used, which stand for the newest messages.
      unread: (formatVersion < Self.currentVersion ? nil : unread).map { try Self.decode([String: Set<String>].self, from: $0) }
        ?? envelope.deviceSyncSnapshot().conversations.mapValues {
          DeviceSyncUnread($0, after: nil, arrived: [], now: savedAt).messages
        }
    )
  }

  private static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
    try makeBackupJSONDecoder().decode(type, from: data.zlibDecompressed(maxUncompressedBytes: maxBackupUncompressedBytes))
  }

  func encoded() throws -> Data {
    let encoder = PropertyListEncoder()
    encoder.outputFormat = .binary
    return try encoder.encode(self)
  }

  static func decode(_ data: Data) throws -> DeviceSyncFile {
    let decoder = PropertyListDecoder()
    // Read the version alone first, so a newer layout reports as newer instead of unreadable.
    let version = try decoder.decode(Version.self, from: data).formatVersion
    guard version <= currentVersion else { throw DeviceSyncError.newerVersion }
    return try decoder.decode(DeviceSyncFile.self, from: data)
  }

  private struct Version: Decodable {
    let formatVersion: Int
  }
}

public enum DeviceSyncError: Error, Equatable, Sendable {
  /// The folder was moved, deleted, or is no longer shared with the app.
  case folderUnavailable
  /// Another device runs an app version with a newer sync format.
  case newerVersion
  /// This device's file could not be removed, so syncing stays on.
  case fileNotRemoved
}
