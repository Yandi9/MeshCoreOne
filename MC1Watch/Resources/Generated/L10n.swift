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
    internal enum NotSent {
      /// Location: UnsentMessage.swift - Shown when that list is empty
      internal static let empty = L10n.tr("Watch", "watch.notSent.empty", fallback: "No unsent messages")
      /// Location: UnsentMessage.swift - Why a message was not sent: it is too long
      internal static let messageTooLong = L10n.tr("Watch", "watch.notSent.messageTooLong", fallback: "The message is too long to send.")
      /// Location: UnsentMessage.swift - The iPhone did not confirm a message in time
      internal static let noAnswer = L10n.tr("Watch", "watch.notSent.noAnswer", fallback: "No answer from the iPhone, so this may or may not be sent. Trying again never sends it twice.")
      /// Location: UnsentMessage.swift - Why a message was not sent: the iPhone could not store it
      internal static let notQueued = L10n.tr("Watch", "watch.notSent.notQueued", fallback: "The message couldn't be queued to send. Try again.")
      /// Location: UnsentMessage.swift - Why a message was not sent: the iPhone is out of reach
      internal static let phoneUnreachable = L10n.tr("Watch", "watch.notSent.phoneUnreachable", fallback: "Not sent. iPhone not reachable.")
      /// Location: UnsentMessage.swift - Why a message was not sent: the iPhone has no radio connected
      internal static let radioNotConnected = L10n.tr("Watch", "watch.notSent.radioNotConnected", fallback: "No radio is connected. Connect a radio in MeshCore One, then try again.")
      /// Location: ContentView.swift, UnsentMessage.swift - Home screen row and title of the list of messages that were not sent
      internal static let title = L10n.tr("Watch", "watch.notSent.title", fallback: "Not Sent")
    }
    internal enum Reply {
      /// Location: UnsentMessage.swift - Button to give up on a message that was not sent
      internal static let delete = L10n.tr("Watch", "watch.reply.delete", fallback: "Delete")
      /// Location: ConversationView.swift - Placeholder where the message is written
      internal static let prompt = L10n.tr("Watch", "watch.reply.prompt", fallback: "Message")
      /// Location: ConversationView.swift - Button that lists the user's quick messages from the iPhone
      internal static let quickMessages = L10n.tr("Watch", "watch.reply.quickMessages", fallback: "Quick Messages")
      /// Location: ConversationView.swift - Shown in rooms instead of the reply button
      internal static let roomsReadOnly = L10n.tr("Watch", "watch.reply.roomsReadOnly", fallback: "Rooms can only be read on Apple Watch.")
      /// Location: UnsentMessage.swift - Button to send a message that was not sent
      internal static let tryAgain = L10n.tr("Watch", "watch.reply.tryAgain", fallback: "Try Again")
      /// Location: ConversationView.swift - Button that opens dictation, Scribble, or the keyboard
      internal static let write = L10n.tr("Watch", "watch.reply.write", fallback: "Reply")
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
