import Foundation

extension BackupUserDefaults {
  /// Progress markers that belong to each device.
  private static let deviceLocalNames: Set<String> = ["hasCompletedOnboarding", "hasSeenRepeaterDragHint"]

  /// Each stored preference as a register, by property name. Unset preferences are left out.
  func deviceSyncValues() throws -> [String: String] {
    let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(self))
    guard let properties = json as? [String: Any] else { return [:] }
    var values: [String: String] = [:]
    for (name, value) in properties where !Self.deviceLocalNames.contains(name) {
      // An array wrapper lets plain numbers and strings be a valid JSON document.
      let data = try JSONSerialization.data(withJSONObject: [value], options: .sortedKeys)
      values[DeviceSyncKey.settingPrefix + name] = String(bytes: data, encoding: .utf8)
    }
    return values
  }

  /// Writes synced preferences over the current ones. A preference this version cannot read is
  /// skipped, so a newer app on another device cannot block the rest.
  static func applyDeviceSyncValues(_ values: [String: String], to defaults: UserDefaults) {
    for (key, text) in values where key.hasPrefix(DeviceSyncKey.settingPrefix) {
      let name = String(key.dropFirst(DeviceSyncKey.settingPrefix.count))
      guard !deviceLocalNames.contains(name),
            let wrapped = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [Any],
            let value = wrapped.first,
            let data = try? JSONSerialization.data(withJSONObject: [name: value]),
            let preference = try? JSONDecoder().decode(BackupUserDefaults.self, from: data) else { continue }
      preference.restore(to: defaults, overwriting: true)
    }
  }
}
