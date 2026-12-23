import IsletCore
import SwiftUI

struct PluginPage: View {
    let entry: PluginEntry
    let registry: PluginRegistry

    private var isEnabled: Binding<Bool> {
        Binding(
            get: { registry.isEnabled(entry.id) },
            set: { enabled in Task { await registry.setEnabled(enabled, for: entry.id) } }
        )
    }

    var body: some View {
        SettingsPage(entry.manifest.displayName, systemImage: entry.manifest.systemImage, tint: entry.manifest.settingsTint, summary: entry.manifest.summary ?? "") {
            Section {
                Toggle("Show \(entry.manifest.displayName) in the notch", isOn: isEnabled)
                if case .failed(let error) = entry.state, registry.isEnabled(entry.id) {
                    Label("\(entry.manifest.displayName) could not start: \(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            } footer: {
                if !registry.isEnabled(entry.id) {
                    Text("\(entry.manifest.displayName) is turned off and doesn't run.")
                }
            }
            if registry.isEnabled(entry.id), let view = entry.settingsView {
                view
            }
        }
    }
}
