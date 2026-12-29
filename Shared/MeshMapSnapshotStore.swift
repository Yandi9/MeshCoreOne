import Foundation

/// The names the app and the Mesh Map widget share.
enum MeshMapWidgetInfo {
  static let kind = "io.pocketmesh.app.MeshMap"
  /// Opens the Map tab.
  static let url = URL(string: "meshcoreone://map")
}

/// The Mesh Map widget's file in the App Group container. The app writes it, the widget reads it.
struct MeshMapSnapshotStore: Sendable {
  /// Nil in a build without the App Group, such as an unsigned sideload.
  static let appGroup = MeshMapSnapshotStore(
    groupIdentifier: Bundle.main.object(forInfoDictionaryKey: "MC1AppGroupIdentifier") as? String
  )

  private let fileURL: URL

  init(directory: URL) {
    fileURL = directory.appending(path: "mesh-map-widget.json")
  }

  init?(groupIdentifier: String?) {
    guard let groupIdentifier,
          let directory = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupIdentifier) else {
      return nil
    }
    self.init(directory: directory)
  }

  /// Nil before the app's first write, or when an older build wrote something else.
  func read() -> MeshMapSnapshot? {
    guard let data = try? Data(contentsOf: fileURL) else { return nil }
    return try? JSONDecoder().decode(MeshMapSnapshot.self, from: data)
  }

  /// Nil removes the file, so a forgotten radio's positions don't stay behind.
  func write(_ snapshot: MeshMapSnapshot?) throws {
    if let snapshot {
      // The widget also redraws while the phone is locked.
      try JSONEncoder().encode(snapshot)
        .write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
      // The app can always write it again. Each atomic write makes a new file, so this can't be set once.
      var file = fileURL
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try? file.setResourceValues(values)
    } else if FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false)) {
      try FileManager.default.removeItem(at: fileURL)
    }
  }
}
