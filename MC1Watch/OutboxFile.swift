import Foundation
import MC1WatchShared
import os

private let logger = Logger(subsystem: "com.mc1", category: "OutboxFile")

/// Keeps the outbox across launches: watchOS ends apps soon after the wrist goes down.
struct OutboxFile {
  var url = URL.applicationSupportDirectory.appending(path: "Outbox.json")

  func load() -> WatchOutbox {
    guard let data = try? Data(contentsOf: url),
          var outbox = try? JSONDecoder().decode(WatchOutbox.self, from: data) else { return WatchOutbox() }
    outbox.interrupt()
    return outbox
  }

  func save(_ outbox: WatchOutbox) {
    do {
      try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try JSONEncoder().encode(outbox).write(to: url, options: .atomic)
    } catch {
      logger.error("Failed to save the outbox: \(error.localizedDescription)")
    }
  }
}
