import Foundation

/// Remembers by id which messages from the watch this iPhone took. The watch asks again when it got
/// no answer, and by then the message can be cleared from the chat and this app relaunched. Without
/// this record it would go out a second time.
struct WatchAcceptedSends {
  /// Long enough for a message left unconfirmed on the watch to be tried again.
  static let lifetime: TimeInterval = 60 * 24 * 60 * 60

  private static let key = "watchAcceptedSends"

  let defaults: UserDefaults

  func contains(_ id: UUID) -> Bool {
    dates[id.uuidString] != nil
  }

  /// Adds `id` and forgets what is older than `lifetime`.
  func insert(_ id: UUID, now: Date = .now) {
    var dates = dates.filter { now.timeIntervalSince($0.value) < Self.lifetime }
    dates[id.uuidString] = now
    defaults.set(dates, forKey: Self.key)
  }

  private var dates: [String: Date] {
    defaults.dictionary(forKey: Self.key) as? [String: Date] ?? [:]
  }
}
