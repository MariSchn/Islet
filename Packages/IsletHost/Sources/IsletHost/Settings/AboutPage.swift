import AppKit
import SwiftUI

public struct AppInfo: Sendable {
    public let name: String
    public let version: String
    public let build: String
    public let copyright: String
    public let sourceURL: URL
    public let issuesURL: URL
    public let licenseURL: URL
    public let acknowledgementsURL: URL

    public init(bundle: Bundle = .main, sourceURL: URL) {
        name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Islet"
        version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
        build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "–"
        copyright = bundle.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String ?? ""
        self.sourceURL = sourceURL
        issuesURL = sourceURL.appending(path: "issues")
        licenseURL = sourceURL.appending(path: "blob/main/LICENSE")
        acknowledgementsURL = sourceURL.appending(path: "blob/main/ACKNOWLEDGEMENTS.md")
    }
}

struct AboutPage: View {
    let info: AppInfo
    let updater: (any AppUpdater)?

    var body: some View {
        Form {
            Section {
                VStack(spacing: 6) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 96, height: 96)
                    Text(info.name)
                        .font(.title.weight(.semibold))
                    Text("Version \(info.version) (\(info.build))")
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Text("Your MacBook's notch, finally pulling its weight.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            if let updater {
                Section {
                    LabeledContent("Updates") {
                        Button("Check for Updates…") { updater.checkForUpdates() }
                            .disabled(!updater.canCheckForUpdates)
                    }
                }
            }
            Section {
                LinkRow(title: "Source code on GitHub", systemImage: "chevron.left.forwardslash.chevron.right", url: info.sourceURL)
                LinkRow(title: "Report an issue or request a feature", systemImage: "ladybug", url: info.issuesURL)
                LinkRow(title: "License", systemImage: "doc.text", url: info.licenseURL)
                LinkRow(title: "Acknowledgements", systemImage: "heart", url: info.acknowledgementsURL)
            } footer: {
                Text(info.copyright)
            }
            Section {
                LabeledContent("Quit Islet and remove the notch until you open it again.") {
                    Button("Quit Islet") { NSApp.terminate(nil) }
                }
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("About \(info.name)")
    }
}

private struct LinkRow: View {
    let title: String
    let systemImage: String
    let url: URL

    var body: some View {
        Button {
            NSWorkspace.shared.open(url)
        } label: {
            HStack {
                Label {
                    Text(title)
                } icon: {
                    Image(systemName: systemImage)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isLink)
    }
}
