import AppKit
import IsletCore
import SwiftUI

struct NotchSettings: View {
    @Bindable var settings: AppSettings
    @State private var displays = NotchDisplay.connected()
    @State private var isShortcutUsedByMacOS = false

    private var placementOptions: [NotchDisplayPlacement] {
        var options: [NotchDisplayPlacement] = [.builtIn, .primary, .all]
        options += displays.map { display in
            if case .display(let id, _) = settings.displayPlacement, id == display.persistentID {
                return settings.displayPlacement
            }
            return .display(id: display.persistentID, name: display.name)
        }
        if case .display(let id, _) = settings.displayPlacement, !displays.contains(where: { $0.persistentID == id }) {
            options.append(settings.displayPlacement)
        }
        return options
    }

    private func label(for placement: NotchDisplayPlacement) -> String {
        guard case .display(let id, let storedName) = placement else { return placement.displayName }
        guard let display = displays.first(where: { $0.persistentID == id }) else { return storedName }
        let namesakes = displays.filter { $0.name == display.name }
        guard namesakes.count > 1, let index = namesakes.firstIndex(of: display) else { return display.name }
        return "\(display.name) (\(index + 1))"
    }

    /// Where the notch is while the chosen display is disconnected.
    private var fallbackDisplay: NotchDisplay? {
        guard case .display(let id, _) = settings.displayPlacement, !displays.contains(where: { $0.persistentID == id }) else { return nil }
        return settings.displayPlacement.displays(among: displays).first
    }

    var body: some View {
        Section {
            Picker("Size", selection: $settings.notchSize) {
                ForEach(NotchSize.allCases) { size in
                    Text(size.displayName).tag(size)
                }
            }
            .pickerStyle(.segmented)
            Toggle(isOn: $settings.drawsIdleNotchShape) {
                SettingLabel("Always draw the notch shape", info: "Avoids a brief flash when you switch Spaces.")
            }
        } header: {
            Text("Appearance")
        }
        Section {
            Picker("Open on", selection: $settings.openTrigger) {
                ForEach(NotchOpenTrigger.allCases) { trigger in
                    Text(trigger.displayName).tag(trigger)
                }
            }
            .pickerStyle(.segmented)
            Picker(selection: $settings.openShortcut) {
                ForEach(NotchShortcut.allCases) { shortcut in
                    Text(shortcut.displayName).tag(shortcut)
                }
            } label: {
                SettingLabel("Keyboard shortcut", info: "Opens the notch on the display with the pointer. Use ← and → to switch plugins and Esc to close it.")
            }
            if isShortcutUsedByMacOS {
                Label("macOS uses this shortcut too. If it doesn't open the notch, choose a different one, or turn it off in System Settings under Keyboard › Keyboard Shortcuts.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            Toggle(isOn: $settings.opensAnnouncingPlugin) {
                SettingLabel("Open the plugin whose announcement is showing", info: "While an announcement like \"Agent finished\" shows below the notch, opening it shows the plugin that made it, unless something more important needs you.")
            }
        } header: {
            Text("Opening")
        }
        Section {
            Picker(selection: $settings.pillSelection) {
                ForEach(PillSelection.allCases) { selection in
                    Text(selection.displayName).tag(selection)
                }
            } label: {
                SettingLabel("Show", info: "\(settings.pillSelection.summary) Anything that needs you, like a permission request, is always shown.")
            }
            Picker(selection: $settings.pillSplit) {
                ForEach(PillSplit.allCases) { split in
                    Text(split.displayName).tag(split)
                }
            } label: {
                SettingLabel("Other activities", info: "Up to three of them split off into circles on the side you choose.")
            }
            .pickerStyle(.segmented)
        } header: {
            Text("Collapsed Notch")
        }
        Section {
            Picker(selection: $settings.displayPlacement) {
                ForEach(placementOptions, id: \.self) { placement in
                    Text(label(for: placement)).tag(placement)
                }
            } label: {
                SettingLabel("Show on", info: "Displays without a notch get a virtual one. A chosen display falls back to the built-in display while it is disconnected.")
            }
        } header: {
            Text("Displays")
        } footer: {
            if let fallbackDisplay {
                Text("Shown on \(fallbackDisplay.name) until the chosen display is connected again.")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            displays = NotchDisplay.connected()
        }
        .onChange(of: settings.openShortcut, initial: true) { isShortcutUsedByMacOS = settings.openShortcut.isUsedByMacOS }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            isShortcutUsedByMacOS = settings.openShortcut.isUsedByMacOS
        }
    }
}

struct AnimationSettings: View {
    @Bindable var settings: AppSettings
    @State private var lastDamping = 0.7

    private var isSpring: Binding<Bool> {
        Binding(
            get: { if case .spring = settings.animation.curve { true } else { false } },
            set: { settings.animation.curve = $0 ? .spring(dampingFraction: lastDamping) : .easeOut }
        )
    }

    private var bounciness: Binding<Double> {
        Binding(
            get: { if case .spring(let damping) = settings.animation.curve { 1 - damping } else { 1 - lastDamping } },
            set: {
                lastDamping = 1 - $0
                settings.animation.curve = .spring(dampingFraction: lastDamping)
            }
        )
    }

    var body: some View {
        Section {
            Picker("Curve", selection: isSpring) {
                Text("Ease out").tag(false)
                Text("Spring").tag(true)
            }
            .pickerStyle(.segmented)
            if isSpring.wrappedValue {
                LabeledSlider("Bounciness", value: bounciness, in: 0...0.7, format: .number.precision(.fractionLength(2)))
            }
            LabeledSlider("Expand in", value: $settings.animation.expandDuration, in: 0.1...1.2, format: .number.precision(.fractionLength(2)), unit: "s")
            LabeledSlider("Collapse in", value: $settings.animation.collapseDuration, in: 0.1...1.2, format: .number.precision(.fractionLength(2)), unit: "s")
            LabeledSlider("Wait before expanding", value: milliseconds($settings.animation.expandDelay), in: 0...500, format: .number.precision(.fractionLength(0)), unit: "ms")
            LabeledSlider("Wait before collapsing", value: milliseconds($settings.animation.collapseDelay), in: 0...1000, format: .number.precision(.fractionLength(0)), unit: "ms")
            LabeledContent("Animation") {
                Button("Restore Defaults") { settings.resetAnimation() }
            }
        } header: {
            Text("Animation")
        }
    }

    private func milliseconds(_ duration: Binding<Duration>) -> Binding<Double> {
        Binding(
            get: { duration.wrappedValue.milliseconds },
            set: { duration.wrappedValue = .milliseconds($0.rounded()) }
        )
    }
}

private struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let format: FloatingPointFormatStyle<Double>
    var unit: String = ""

    init(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, format: FloatingPointFormatStyle<Double>, unit: String = "") {
        self.title = title
        self._value = value
        self.range = range
        self.format = format
        self.unit = unit
    }

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 10) {
                Slider(value: $value, in: range)
                    .labelsHidden()
                    .frame(width: 160)
                    .accessibilityLabel(title)
                Text("\(value.formatted(format))\(unit.isEmpty ? "" : " \(unit)")")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 56, alignment: .trailing)
            }
        }
    }
}
