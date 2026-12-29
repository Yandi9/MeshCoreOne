import Foundation

/// A sync file with this device's messages and keys that may still be in a folder it no longer uses.
struct DeviceSyncLeftover: Codable, Equatable {
  let folderBookmark: Data?
  let fileName: String
  /// False when it could also belong to the phone this one was set up from, which must keep it.
  let isOwn: Bool
}
