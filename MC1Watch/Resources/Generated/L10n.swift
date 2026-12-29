// swiftlint:disable all
// Generated using SwiftGen — https://github.com/SwiftGen/SwiftGen

import Foundation

// swiftlint:disable superfluous_disable_command file_length implicit_return prefer_self_in_static_references

// MARK: - Strings

// swiftlint:disable explicit_type_interface function_parameter_count identifier_name line_length
// swiftlint:disable nesting type_body_length type_name vertical_whitespace_opening_braces
internal enum L10n {
  internal enum Watch {
    internal enum Accessibility {
      /// Location: ContentView.swift - VoiceOver label for a channel conversation
      internal static let channel = L10n.tr("Watch", "watch.accessibility.channel", fallback: "Channel")
      /// Location: ContentView.swift - VoiceOver label for a direct message conversation
      internal static let directMessage = L10n.tr("Watch", "watch.accessibility.directMessage", fallback: "Direct Message")
      /// Location: ContentView.swift - VoiceOver label for a conversation that notifies on mentions only
      internal static let mentionsOnly = L10n.tr("Watch", "watch.accessibility.mentionsOnly", fallback: "Mentions Only")
      /// Location: ContentView.swift - VoiceOver label for a muted conversation
      internal static let muted = L10n.tr("Watch", "watch.accessibility.muted", fallback: "Muted")
      /// Location: ContentView.swift - VoiceOver label for a room conversation
      internal static let room = L10n.tr("Watch", "watch.accessibility.room", fallback: "Room")
      /// Location: ContentView.swift - VoiceOver label for the unread count badge. %d is the number of unread messages
      internal static func unreadCount(_ p1: Int) -> String {
        return L10n.tr("Watch", "watch.accessibility.unreadCount", p1, fallback: "%d unread")
      }
      /// Location: ContentView.swift - VoiceOver label for the @ badge
      internal static let unreadMention = L10n.tr("Watch", "watch.accessibility.unreadMention", fallback: "Unread mention")
    }
    internal enum Connection {
      /// Location: ContentView.swift - Radio status when the radio has no name
      internal static let connected = L10n.tr("Watch", "watch.connection.connected", fallback: "Connected")
      /// Location: ContentView.swift - Radio status while connecting
      internal static let connecting = L10n.tr("Watch", "watch.connection.connecting", fallback: "Connecting…")
      /// Location: ContentView.swift - Radio status when no radio is connected
      internal static let notConnected = L10n.tr("Watch", "watch.connection.notConnected", fallback: "Not Connected")
    }
    internal enum Conversation {
      /// Location: ConversationView.swift - Shown when a conversation has no messages
      internal static let empty = L10n.tr("Watch", "watch.conversation.empty", fallback: "No messages yet")
      /// Location: ConversationView.swift - Shown when the iPhone is in reach but could not give the messages
      internal static let notLoaded = L10n.tr("Watch", "watch.conversation.notLoaded", fallback: "The iPhone couldn't load the messages.")
      /// Location: ConversationView.swift - Shown when a conversation was deleted or blocked, or is not on the connected radio any more
      internal static let unavailable = L10n.tr("Watch", "watch.conversation.unavailable", fallback: "This conversation is no longer available.")
      /// Location: ConversationView.swift - Shown when the iPhone is out of reach, so the messages may be old or missing
      internal static let unreachable = L10n.tr("Watch", "watch.conversation.unreachable", fallback: "iPhone not reachable.")
    }
    internal enum Home {
      /// Location: ContentView.swift - Section header for the conversation list
      internal static let conversations = L10n.tr("Watch", "watch.home.conversations", fallback: "Conversations")
      /// Location: ContentView.swift - Shown when the iPhone has no conversations
      internal static let empty = L10n.tr("Watch", "watch.home.empty", fallback: "No Conversations")
      /// Location: ContentView.swift - Button asking the iPhone for fresh data
      internal static let refresh = L10n.tr("Watch", "watch.home.refresh", fallback: "Refresh")
      /// Location: ContentView.swift - Navigation title of the home screen, the app name
      internal static let title = L10n.tr("Watch", "watch.home.title", fallback: "MeshCore One")
      internal enum Footer {
        /// Location: ContentView.swift - Home footer before any data has arrived from the iPhone
        internal static let noData = L10n.tr("Watch", "watch.home.footer.noData", fallback: "Open MeshCore One on your iPhone to connect a radio.")
        /// Location: ContentView.swift - Home footer when the iPhone is out of reach
        internal static let unreachable = L10n.tr("Watch", "watch.home.footer.unreachable", fallback: "iPhone not reachable. Showing the last update.")
        /// Location: ContentView.swift - Age of what the home screen shows, when the iPhone has not answered. %@ is a relative time such as "5 minutes ago"
        internal static func updated(_ p1: Any) -> String {
          return L10n.tr("Watch", "watch.home.footer.updated", String(describing: p1), fallback: "Updated %@")
        }
      }
    }
    internal enum Message {
      /// Location: ConversationView.swift - Status of an own message the recipient confirmed
      internal static let delivered = L10n.tr("Watch", "watch.message.delivered", fallback: "Delivered")
      /// Location: ConversationView.swift - Status of an own message that could not be sent or was not confirmed
      internal static let failed = L10n.tr("Watch", "watch.message.failed", fallback: "Failed")
      /// Location: ConversationView.swift - Status of an own message that waits in the iPhone's queue for the radio
      internal static let queued = L10n.tr("Watch", "watch.message.queued", fallback: "Queued")
      /// Location: ConversationView.swift - Status of an own message being sent or retried
      internal static let sending = L10n.tr("Watch", "watch.message.sending", fallback: "Sending…")
      /// Location: ConversationView.swift - Status of an own message the radio has sent
      internal static let sent = L10n.tr("Watch", "watch.message.sent", fallback: "Sent")
    }
  }
}
// swiftlint:enable explicit_type_interface function_parameter_count identifier_name line_length
// swiftlint:enable nesting type_body_length type_name vertical_whitespace_opening_braces

// MARK: - Implementation Details

extension L10n {
  private static func tr(_ table: String, _ key: String, _ args: CVarArg..., fallback value: String) -> String {
    let format = BundleToken.bundle.localizedString(forKey: key, value: value, table: table)
    return String(format: format, locale: Locale.current, arguments: args)
  }
}

// swiftlint:disable convenience_type
private final class BundleToken {
  static let bundle: Bundle = {
    #if SWIFT_PACKAGE
    return Bundle.module
    #else
    return Bundle(for: BundleToken.self)
    #endif
  }()
}
// swiftlint:enable convenience_type
