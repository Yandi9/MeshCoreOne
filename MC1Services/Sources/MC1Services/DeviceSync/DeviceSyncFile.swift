import CryptoKit
import Foundation

/// What one device saves to the shared folder. Each device writes only its own file,
/// so two devices never edit the same one.
struct DeviceSyncFile: Codable, Sendable {
  static let currentVersion = 1
  static let fileExtension = "mc1sync"
  private static let namePrefix = "MC1-"

  let formatVersion: Int
  let deviceID: UUID
  let deviceName: String
  let savedAt: Date
  /// Compressed `[String: DeviceSyncRegister]`.
  let registers: Data
  /// The same format as a `.mc1backup` file.
  let backup: Data

  static func name(for deviceID: UUID) -> String {
    "\(namePrefix)\(deviceID.uuidString).\(fileExtension)"
  }

  static func isSyncFile(_ name: String) -> Bool {
    name.hasPrefix(namePrefix) && name.hasSuffix(".\(fileExtension)")
  }

  init(
    deviceID: UUID,
    deviceName: String,
    savedAt: Date,
    registers: [String: DeviceSyncRegister],
    envelope: AppBackupEnvelope
  ) throws {
    formatVersion = Self.currentVersion
    self.deviceID = deviceID
    self.deviceName = deviceName
    self.savedAt = savedAt
    let encoder = makeBackupJSONEncoder()
    self.registers = try encoder.encode(registers).zlibCompressed()
    backup = try encoder.encode(envelope).zlibCompressed()
  }

  /// Fingerprint of the synced content, without the save date, to skip uploads that change nothing.
  var digest: Data {
    var hasher = SHA256()
    hasher.update(data: registers)
    hasher.update(data: backup)
    return Data(hasher.finalize())
  }

  func decodedRegisters() throws -> [String: DeviceSyncRegister] {
    let json = try registers.zlibDecompressed(maxUncompressedBytes: maxBackupUncompressedBytes)
    return try makeBackupJSONDecoder().decode([String: DeviceSyncRegister].self, from: json)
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
  /// This device's file may still be in a folder it no longer uses.
  case fileLeftBehind
}
