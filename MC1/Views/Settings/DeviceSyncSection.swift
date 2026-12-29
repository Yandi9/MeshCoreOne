import MC1Services
import SwiftUI
import UniformTypeIdentifiers

/// Setup and status for syncing this device with the user's other ones.
struct DeviceSyncSection: View {
  private typealias Strings = L10n.Settings.Settings.Backup.Sync

  @Environment(\.appState) private var appState
  @Environment(\.appTheme) private var theme
  @State private var isChoosingFolder = false

  private var sync: DeviceSyncController {
    appState.deviceSync
  }

  var body: some View {
    Section {
      folderRow
        .task { await sync.checkLeftovers() }
      if sync.isEnabled {
        LabeledContent(Strings.otherDevices, value: peerNames)
        lastSyncedRow
        Button(Strings.syncNow) {
          Task { await sync.syncNow() }
        }
        .disabled(sync.isSyncing)
        Button(Strings.stop, role: .destructive) {
          Task { await sync.stop() }
        }
        .disabled(sync.isSyncing)
      }
      if !sync.leftovers.isEmpty {
        Label(Strings.Error.fileLeftBehind, systemImage: "exclamationmark.triangle")
        Button(Strings.hideWarning) {
          sync.hideLeftoverWarning()
        }
      }
    } header: {
      Text(Strings.header)
    } footer: {
      VStack(alignment: .leading, spacing: 8) {
        if let problemText {
          Text(problemText)
            .foregroundStyle(.red)
        }
        if sync.hasWaitingMessages, appState.connectionState.isConnected {
          Text(Strings.waiting)
        }
        Text(sync.isEnabled ? Strings.footerOn : Strings.footerOff)
        Text(Strings.privacy)
      }
    }
    .themedRowBackground(theme)
  }

  private var folderRow: some View {
    Button {
      isChoosingFolder = true
    } label: {
      if sync.isEnabled {
        LabeledContent(Strings.folder, value: sync.folderName)
      } else {
        Label(Strings.chooseFolder, systemImage: "arrow.triangle.2.circlepath.icloud")
      }
    }
    .fileImporter(isPresented: $isChoosingFolder, allowedContentTypes: [.folder]) { result in
      guard case let .success(url) = result else { return }
      Task { await sync.useFolder(url) }
    }
  }

  private var lastSyncedRow: some View {
    LabeledContent(Strings.lastSynced) {
      if sync.isSyncing {
        HStack {
          ProgressView()
          Text(Strings.syncing)
        }
      } else if let date = sync.lastSyncDate {
        Text(date, format: .relative(presentation: .named))
      } else {
        Text(Strings.never)
      }
    }
  }

  private var peerNames: String {
    sync.peers.isEmpty ? Strings.noDevices : sync.peers.map(\.name).formatted(.list(type: .and))
  }

  private var problemText: String? {
    guard let problem = sync.problem else { return nil }
    switch problem as? DeviceSyncError {
    case .folderUnavailable: return Strings.Error.folderUnavailable
    case .newerVersion: return Strings.Error.newerVersion
    case .fileNotRemoved: return Strings.Error.fileNotRemoved
    case nil: return Strings.Error.failed(problem.userFacingMessage)
    }
  }
}

/// Covers the app while another device's data loads, so nothing changes under the user's hands.
struct DeviceSyncPreparingView: View {
  var body: some View {
    VStack(spacing: 16) {
      ProgressView()
        .controlSize(.large)
      Text(L10n.Settings.Settings.Backup.Sync.preparing)
        .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(.regularMaterial)
    .ignoresSafeArea()
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isModal)
  }
}
