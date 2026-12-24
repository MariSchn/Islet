import AppKit
import SwiftUI

struct GeneralSettings: View {
    @Bindable var settings: AppSettings
    let loginItem: LoginItem
    let updater: (any AppUpdater)?
    @State private var confirmsReset = false

    private var opensAtLogin: Bool {
        loginItem.isEnabled || loginItem.requiresApproval
    }

    var body: some View {
        Section {
            Toggle("Open Islet at login", isOn: Binding(
                get: { opensAtLogin },
                set: { loginItem.setEnabled($0) }
            ))
            if loginItem.requiresApproval {
                LabeledContent("macOS needs your approval first.") {
                    Button("Open Login Items") { loginItem.openSystemSettings() }
                }
                .foregroundStyle(.secondary)
            }
            if let error = loginItem.error {
                Text(error).foregroundStyle(.red)
            }
            Toggle("Show Islet in the menu bar", isOn: $settings.showsMenuBarIcon)
        } header: {
            Text("Startup and Menu Bar")
        } footer: {
            Text("Without the menu bar icon, open the settings from the gear in the notch, or open Islet again from Finder or Spotlight.")
        }
        Section {
            Toggle("Switch to a plugin that accepts what you drag", isOn: $settings.switchesToDropTargetOnDrag)
        } header: {
            Text("Drag and Drop")
        } footer: {
            Text("Drag files, links or text over the notch and the Shelf opens to take them.")
        }
        if let updater {
            UpdateSettings(updater: updater)
        }
        Section {
            LabeledContent("Notch and general settings") {
                Button("Reset…") { confirmsReset = true }
            }
        } footer: {
            Text("Plugin settings are kept.")
        }
        .onAppear { loginItem.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginItem.refresh()
        }
        .confirmationDialog("Reset the notch and general settings?", isPresented: $confirmsReset) {
            Button("Reset", role: .destructive) { reset() }
        } message: {
            Text("This restores the settings on the General and Notch pages to their defaults.")
        }
    }

    func reset() {
        settings.resetAll()
        if opensAtLogin {
            loginItem.setEnabled(false)
        }
        updater?.automaticallyChecksForUpdates = true
    }
}

private struct UpdateSettings: View {
    let updater: any AppUpdater

    var body: some View {
        Section {
            Toggle("Check for updates automatically", isOn: Binding(
                get: { updater.automaticallyChecksForUpdates },
                set: { updater.automaticallyChecksForUpdates = $0 }
            ))
            LabeledContent("Islet checks once a day.") {
                Button("Check Now") { updater.checkForUpdates() }
                    .disabled(!updater.canCheckForUpdates)
            }
            .foregroundStyle(.secondary)
        } header: {
            Text("Updates")
        }
    }
}
