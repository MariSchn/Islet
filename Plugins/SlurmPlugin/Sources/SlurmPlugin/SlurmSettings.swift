import IsletCore
import SwiftUI

struct SlurmSettings: View {
    @Bindable var controller: SlurmController
    @State private var otherHost = ""

    private var hostsToAdd: [String] {
        controller.knownHosts.filter { !controller.hosts.contains($0) }
    }

    var body: some View {
        Section {
            ForEach(controller.clusters) { cluster in
                ClusterRow(cluster: cluster) { controller.remove(cluster.host) }
            }
            if !hostsToAdd.isEmpty {
                LabeledContent("Add from your SSH config") {
                    Menu("Choose a Host") {
                        ForEach(hostsToAdd, id: \.self) { host in
                            Button(host) { controller.add(host) }
                        }
                    }
                    .fixedSize()
                }
            }
            LabeledContent("Add another host") {
                HStack {
                    TextField("Host", text: $otherHost, prompt: Text("user@host"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(addOtherHost)
                    Button("Add", action: addOtherHost)
                        .disabled(otherHost.isEmpty)
                }
            }
        } header: {
            SettingLabel("Clusters", info: "Islet logs in with ssh, which has to work without a password prompt, and keeps one connection per cluster open. It only runs squeue and sacct there.")
        }
        .onAppear { controller.reloadKnownHosts() }

        Section {
            IntervalField(title: "While you use your Mac", unit: "seconds", unitLength: 1, seconds: $controller.activeInterval)
            IntervalField(title: "While you are away", unit: "minutes", unitLength: 60, seconds: $controller.awayInterval)
        } header: {
            SettingLabel("Time Between Checks", info: "You are away after five minutes without using the mouse or keyboard. When you come back, Islet checks right away. Each check asks the cluster's scheduler once, so very short times put more load on it.")
        }

        Section {
            Toggle(isOn: $controller.showsPill) {
                SettingLabel("Show your jobs in the collapsed notch", info: "A ring with your running and queued jobs, and with finished and failed ones until you have seen them. It turns orange when a job fails, and shows a warning sign while Islet can't reach a cluster with active jobs.")
            }
            Toggle("Announce when jobs start, finish or fail", isOn: $controller.announcesChanges)
        } header: {
            Text("Collapsed Notch")
        }

        Section {
            Toggle("Show when your jobs were last updated", isOn: $controller.showsLastUpdate)
        } header: {
            SettingLabel("Job List", info: "Results stay at the top until you have looked at them, and then move to “Earlier”. They leave after a day, when you clear them, or when you submit a job with the same name again.")
        }
    }

    private func addOtherHost() {
        let host = otherHost.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty else { return }
        controller.add(host)
        otherHost = ""
    }
}

private struct ClusterRow: View {
    let cluster: ClusterMonitor
    let remove: () -> Void

    private var isConnected: Bool {
        cluster.rows != nil && cluster.error == nil
    }

    var body: some View {
        LabeledContent {
            Button("Remove", action: remove)
        } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(isConnected ? Color.green : Color.secondary.opacity(0.4))
                    .frame(width: 8, height: 8)
                    .accessibilityLabel(isConnected ? "Connected" : "Not connected")
                Text(cluster.host)
            }
        }
        if let error = cluster.error {
            Label(error, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        }
    }
}

private struct IntervalField: View {
    let title: String
    let unit: String
    let unitLength: TimeInterval
    @Binding var seconds: TimeInterval

    var body: some View {
        LabeledContent(title) {
            HStack {
                TextField(title, value: value, format: .number)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 60)
                Text(unit)
            }
        }
    }

    private var value: Binding<Double> {
        Binding(
            get: { seconds / unitLength },
            // Called on every key press, so any limit here would get in the way of typing "0.5".
            set: { if $0.isFinite, $0 >= 0 { seconds = $0 * unitLength } }
        )
    }
}
