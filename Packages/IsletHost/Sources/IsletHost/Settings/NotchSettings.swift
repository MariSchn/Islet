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

    private var placementSummary: String {
        let shown = settings.displayPlacement.displays(among: displays)
        switch shown.count {
        case 0: return "No display is connected."
        case 1: return "Shown on \(shown[0].name)."
        default: return "Shown on \(shown.count) displays."
        }
    }

    var body: some View {
        Section {
            Picker("Size", selection: $settings.notchSize) {
                ForEach(NotchSize.allCases) { size in
                    Text(size.displayName).tag(size)
                }
            }
            .pickerStyle(.segmented)
            Toggle("Always draw the notch shape", isOn: $settings.drawsIdleNotchShape)
        } header: {
            Text("Appearance")
        } footer: {
            Text("Larger sizes also enlarge the plugins. Drawing the shape all the time avoids a brief flash when you switch Spaces.")
        }
        Section {
            Picker("Open on", selection: $settings.openTrigger) {
                ForEach(NotchOpenTrigger.allCases) { trigger in
                    Text(trigger.displayName).tag(trigger)
                }
            }
            .pickerStyle(.segmented)
            Picker("Keyboard shortcut", selection: $settings.openShortcut) {
                ForEach(NotchShortcut.allCases) { shortcut in
                    Text(shortcut.displayName).tag(shortcut)
                }
            }
            if isShortcutUsedByMacOS {
                Label("macOS uses this shortcut too. If it doesn't open the notch, choose a different one, or turn it off in System Settings under Keyboard › Keyboard Shortcuts.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            Toggle("Open the plugin whose announcement is showing", isOn: $settings.opensAnnouncingPlugin)
        } header: {
            Text("Opening")
        } footer: {
            Text("The shortcut opens the notch on the display with the pointer. Use ← and → to switch plugins and Esc to close it. While an announcement like \"Agent finished\" shows below the notch, opening it shows the plugin that made it, unless something more important needs you.")
        }
        Section {
            Picker("Show", selection: $settings.pillSelection) {
                ForEach(PillSelection.allCases) { selection in
                    Text(selection.displayName).tag(selection)
                }
            }
            Picker("Other activities", selection: $settings.pillSplit) {
                ForEach(PillSplit.allCases) { split in
                    Text(split.displayName).tag(split)
                }
            }
            .pickerStyle(.segmented)
        } header: {
            Text("Collapsed Notch")
        } footer: {
            Text("\(settings.pillSelection.summary) Anything that needs you, like a permission request, is always shown. Up to three of the other activities split off into circles on the side you choose.")
        }
        Section {
            Picker("Show on", selection: $settings.displayPlacement) {
                ForEach(placementOptions, id: \.self) { placement in
                    Text(label(for: placement)).tag(placement)
                }
            }
        } header: {
            Text("Displays")
        } footer: {
            Text("\(placementSummary) Displays without a notch get a virtual one. A chosen display falls back to the built-in display while it is disconnected.")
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

    private var damping: Binding<Double> {
        Binding(
            get: { if case .spring(let d) = settings.animation.curve { d } else { lastDamping } },
            set: {
                lastDamping = $0
                settings.animation.curve = .spring(dampingFraction: $0)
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
                LabeledSlider("Bounciness", value: damping, in: 0.3...1, format: .number.precision(.fractionLength(2)))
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
        } footer: {
            Text("A lower bounciness makes the spring wobble more. The waits are how long the pointer has to rest on or leave the notch.")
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
