import Foundation

/// A folder the user picked in Files, normally in iCloud Drive.
///
/// Access through the folder picker needs no iCloud entitlement, so it also works in sideloaded
/// builds. File coordination makes iCloud download a newer version before a read.
public struct DeviceSyncFolder: DeviceSyncStorage {
  private let url: URL
  private let timeout: DispatchTimeInterval

  private static let placeholderPrefix = "."
  private static let placeholderSuffix = ".icloud"
  private static let queue = DispatchQueue(label: "com.mc1.device-sync", qos: .userInitiated, attributes: .concurrent)

  /// - Parameter timeoutSeconds: Longest wait for one file, for a download that cannot finish offline.
  public init(url: URL, timeoutSeconds: Int) {
    self.url = url
    timeout = .seconds(timeoutSeconds)
  }

  public func fileNames() async throws -> [String] {
    try await withAccess { folder in
      let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
      return Array(Set(names.map(Self.downloadedName)))
    }
  }

  public func read(_ name: String) async throws -> Data {
    try await withCoordinator { folder, coordinator in
      let file = folder.appendingPathComponent(name)
      try? FileManager.default.startDownloadingUbiquitousItem(at: file)
      return try Self.coordinate { error, body in
        coordinator.coordinate(readingItemAt: file, options: [], error: &error) { url in
          body { try Data(contentsOf: url) }
        }
      }
    }
  }

  public func write(_ data: Data, to name: String) async throws {
    try await withCoordinator { folder, coordinator in
      let file = folder.appendingPathComponent(name)
      try Self.coordinate { error, body in
        coordinator.coordinate(writingItemAt: file, options: .forReplacing, error: &error) { url in
          body { try data.write(to: url, options: .atomic) }
        }
      }
    }
  }

  public func remove(_ name: String) async throws {
    try await withCoordinator { folder, coordinator in
      let file = folder.appendingPathComponent(name)
      try Self.coordinate { error, body in
        coordinator.coordinate(writingItemAt: file, options: .forDeleting, error: &error) { url in
          body { try FileManager.default.removeItem(at: url) }
        }
      }
    }
  }

  /// iCloud lists a file that is not on this device yet as `.name.icloud`.
  static func downloadedName(_ name: String) -> String {
    guard name.hasPrefix(placeholderPrefix), name.hasSuffix(placeholderSuffix) else { return name }
    return String(name.dropFirst(placeholderPrefix.count).dropLast(placeholderSuffix.count))
  }

  // MARK: - Access

  /// Runs `body` off the main thread with permission to use the picked folder.
  private func withAccess<T: Sendable>(_ body: @escaping @Sendable (URL) throws -> T) async throws -> T {
    let folder = url
    return try await withCheckedThrowingContinuation { continuation in
      Self.queue.async {
        let isScoped = folder.startAccessingSecurityScopedResource()
        defer {
          if isScoped { folder.stopAccessingSecurityScopedResource() }
        }
        guard (try? folder.checkResourceIsReachable()) == true else {
          continuation.resume(throwing: DeviceSyncError.folderUnavailable)
          return
        }
        continuation.resume(with: Result { try body(folder) })
      }
    }
  }

  private func withCoordinator<T: Sendable>(
    _ body: @escaping @Sendable (URL, NSFileCoordinator) throws -> T
  ) async throws -> T {
    let timeout = timeout
    return try await withAccess { folder in
      let coordinator = CancellableCoordinator()
      let expiry = DispatchWorkItem { coordinator.value.cancel() }
      Self.queue.asyncAfter(deadline: .now() + timeout, execute: expiry)
      defer { expiry.cancel() }
      return try body(folder, coordinator.value)
    }
  }

  /// Turns a coordinated access, which reports through an error variable and a closure, into a throwing call.
  private static func coordinate<T>(
    _ access: (inout NSError?, (() throws -> T) -> Void) -> Void
  ) throws -> T {
    var coordinationError: NSError?
    var result: Result<T, any Error>?
    access(&coordinationError) { body in
      result = Result { try body() }
    }
    if let result { return try result.get() }
    throw coordinationError ?? CocoaError(.fileReadUnknown)
  }
}

/// `NSFileCoordinator.cancel()` is documented as safe to call from any thread.
private final class CancellableCoordinator: @unchecked Sendable {
  let value = NSFileCoordinator(filePresenter: nil)
}
