import Foundation

/// Names for synced things that mean the same on every device. Row ids and radio ids are minted
/// per install, so keys use the radio's and contact's public keys and the channel's secret instead.
enum DeviceSyncKey {
  static let separator = "|"
  static let settingPrefix = "setting|"
  static let devicePrefix = "device|"

  /// Enough of a public key to tell radios and contacts apart, short enough to repeat in every message key.
  private static let shortKeyBytes = 8

  static func radio(_ publicKey: Data) -> String {
    publicKey.prefix(shortKeyBytes).uppercaseHexString()
  }

  static func sender(_ publicKey: Data) -> String {
    publicKey.prefix(shortKeyBytes).uppercaseHexString()
  }

  private static let messageKind = "message"
  private static let roomMessageKind = "room"

  static func message(radio: String, id: String) -> String {
    record(messageKind, radio: radio, id: id)
  }

  static func roomMessage(radio: String, id: UUID) -> String {
    record(roomMessageKind, radio: radio, id: id.uuidString)
  }

  static func isMessage(_ record: String) -> Bool {
    record.hasPrefix(messageKind + separator) || record.hasPrefix(roomMessageKind + separator)
  }

  static func device(radio: String) -> String {
    devicePrefix + radio
  }

  /// The radio a record belongs to, as that radio's own record key.
  static func device(ofRecord record: String) -> String {
    let parts = record.split(separator: Character(separator), maxSplits: 2)
    return parts.count < 2 ? record : device(radio: String(parts[1]))
  }

  /// Names one time a radio was erased, so that sync can tell it from the same radio being erased again.
  static func erasure(ofRadio publicKey: Data) -> String {
    radio(publicKey) + separator + UUID().uuidString
  }

  /// The record key of the radio that was erased.
  static func device(ofErasure erasure: String) -> String {
    device(radio: erasure.components(separatedBy: separator)[0])
  }

  static func record(_ kind: String, radio: String, id: String) -> String {
    [kind, radio, id].joined(separator: separator)
  }

  static func register(_ field: DeviceSyncField, of row: String) -> String {
    row + separator + field.rawValue
  }

  /// A channel is its secret. Without one (an all-zero secret), it is its slot.
  static func channel(secret: Data, index: UInt8) -> String {
    secret.allSatisfy { $0 == 0 } ? "slot\(index)" : secret.uppercaseHexString()
  }
}

/// A conversation whose settings and read state sync field by field.
struct DeviceSyncRow: Hashable, Sendable {
  enum Kind: String, Sendable {
    case contact
    case channel
    case session
  }

  let kind: Kind
  let radio: String
  let id: String

  var key: String {
    DeviceSyncKey.record(kind.rawValue, radio: radio, id: id)
  }

  func registerKey(_ field: DeviceSyncField) -> String {
    DeviceSyncKey.register(field, of: key)
  }

  static func contact(radio: String, publicKey: Data) -> DeviceSyncRow {
    DeviceSyncRow(kind: .contact, radio: radio, id: publicKey.uppercaseHexString())
  }

  static func channel(radio: String, secret: Data, index: UInt8) -> DeviceSyncRow {
    DeviceSyncRow(kind: .channel, radio: radio, id: DeviceSyncKey.channel(secret: secret, index: index))
  }

  static func session(radio: String, publicKey: Data) -> DeviceSyncRow {
    DeviceSyncRow(kind: .session, radio: radio, id: publicKey.uppercaseHexString())
  }

  /// Splits a register key back into its conversation and field. Nil for settings and unknown fields.
  static func parse(registerKey: String) -> (row: DeviceSyncRow, field: DeviceSyncField)? {
    let parts = registerKey.components(separatedBy: DeviceSyncKey.separator)
    guard parts.count == 4, let kind = Kind(rawValue: parts[0]), let field = DeviceSyncField(rawValue: parts[3]) else {
      return nil
    }
    return (DeviceSyncRow(kind: kind, radio: parts[1], id: parts[2]), field)
  }
}

enum DeviceSyncField: String, CaseIterable, Sendable {
  case nickname
  case isBlocked
  case isMuted
  case isFavorite
  case isPinned
  case isMyNode
  case notificationLevel
  case floodScope
  /// The part of the unread count that stands for no message, like a chat marked as unread.
  case unreadReminder
  /// Worked out on each device from its messages, never synced as a number.
  case unreadCount
  case unreadMentionCount

  /// What a conversation holds before anyone changes it.
  var defaultValue: String {
    switch self {
    case .nickname: ""
    case .isBlocked, .isMuted, .isFavorite, .isPinned, .isMyNode: DeviceSyncValue.encode(false)
    case .notificationLevel: String(NotificationLevel.all.rawValue)
    case .floodScope: DeviceSyncValue.encode(ChannelFloodScope.inherit)
    case .unreadReminder, .unreadCount, .unreadMentionCount: "0"
    }
  }
}

/// Text form of the field values, shared by every device.
enum DeviceSyncValue {
  private static let regionPrefix = "region:"
  private static let allRegions = "allRegions"
  private static let inherit = "inherit"

  static func encode(_ value: Bool) -> String {
    value ? "1" : "0"
  }

  static func bool(_ text: String) -> Bool {
    text == "1"
  }

  static func encode(_ scope: ChannelFloodScope) -> String {
    switch scope {
    case .inherit: inherit
    case .allRegions: allRegions
    case let .region(name): regionPrefix + name
    }
  }

  static func floodScope(_ text: String) -> ChannelFloodScope {
    if text.hasPrefix(regionPrefix) { return .region(String(text.dropFirst(regionPrefix.count))) }
    return text == allRegions ? .allRegions : .inherit
  }
}
