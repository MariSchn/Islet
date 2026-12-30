import IsletCore
import SwiftUI

struct TimerScreen: View {
    @Bindable var store: TimerStore
    @State private var customMinutes = 15

    var body: some View {
        VStack(spacing: TimerPlugin.sectionSpacing) {
            ModePicker(selection: $store.mode)
                .frame(height: TimerPlugin.pickerHeight)
            switch store.mode {
            case .timers:
                TimersSection(store: store, customMinutes: $customMinutes)
            case .pomodoro:
                PomodoroSection(store: store)
            case .stopwatch:
                StopwatchSection(store: store)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

private struct ModePicker: View {
    @Binding var selection: TimerMode
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 0) {
            ForEach(TimerMode.allCases) { mode in
                Button {
                    withAnimation(.smooth(duration: 0.25)) { selection = mode }
                } label: {
                    Text(mode.rawValue)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(mode == selection ? .primary : .secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .background {
                    if mode == selection {
                        Capsule()
                            .fill(.white.opacity(0.16))
                            .matchedGeometryEffect(id: "selection", in: namespace)
                    }
                }
                .accessibilityAddTraits(mode == selection ? .isSelected : [])
            }
        }
        .padding(2)
        .background(.white.opacity(0.06), in: Capsule())
    }
}

private struct RoundButtonStyle: ButtonStyle {
    let size: CGFloat
    var tint = Color.primary
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: size * 0.38, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(tint.opacity(configuration.isPressed ? 0.3 : 0.16), in: Circle())
            .contentShape(Circle())
            .opacity(isEnabled ? 1 : 0.4)
    }
}

private struct TimersSection: View {
    let store: TimerStore
    @Binding var customMinutes: Int
    @Environment(\.notchAnimation) private var animation

    var body: some View {
        VStack(spacing: TimerPlugin.sectionSpacing) {
            HStack(spacing: 8) {
                ForEach(TimerPlugin.presetMinutes, id: \.self) { minutes in
                    Button { store.startTimer(minutes: minutes) } label: {
                        VStack(spacing: -1) {
                            Text("\(minutes)")
                                .font(.system(size: 16, weight: .semibold, design: .rounded))
                            Text("min")
                                .font(.system(size: 9, weight: .medium))
                                .opacity(0.8)
                        }
                    }
                    .buttonStyle(RoundButtonStyle(size: TimerPlugin.newTimerHeight, tint: Color(TimerStore.remainingTint)))
                    .accessibilityLabel("Start a \(minutes)-minute timer")
                }
                HStack(spacing: 0) {
                    Button { customMinutes = max(customMinutes - 1, 1) } label: { Image(systemName: "minus") }
                        .buttonStyle(RoundButtonStyle(size: 24))
                        .buttonRepeatBehavior(.enabled)
                        .accessibilityLabel("One minute less")
                    Text("\(customMinutes) min")
                        .font(.system(size: 13, weight: .medium, design: .rounded).monospacedDigit())
                        .fixedSize()
                        .frame(maxWidth: .infinity)
                    Button { customMinutes = min(customMinutes + 1, 180) } label: { Image(systemName: "plus") }
                        .buttonStyle(RoundButtonStyle(size: 24))
                        .buttonRepeatBehavior(.enabled)
                        .accessibilityLabel("One minute more")
                    Button { store.startTimer(minutes: customMinutes) } label: { Image(systemName: "play.fill") }
                        .buttonStyle(RoundButtonStyle(size: 32, tint: Color(TimerStore.remainingTint)))
                        .help("Start timer")
                        .accessibilityLabel("Start a \(customMinutes)-minute timer")
                        .padding(.leading, 10)
                }
                .padding(.leading, 10)
                .padding(.trailing, 6)
                .frame(maxHeight: .infinity)
                .background(.white.opacity(0.06), in: Capsule())
            }
            .frame(height: TimerPlugin.newTimerHeight)
            if !store.timers.isEmpty {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(store.timers) { timer in
                            TimerRow(timer: timer, store: store)
                                .frame(height: TimerPlugin.timerRowHeight)
                                .overlay(alignment: .top) {
                                    if timer.id != store.timers.first?.id {
                                        CardDivider()
                                            .padding(.leading, 58)
                                    }
                                }
                        }
                    }
                }
                .scrollIndicators(.never)
                .frame(height: TimerPlugin.timerListHeight(timerCount: store.timers.count))
                .card()
                .transition(.opacity)
            }
        }
        .animation(animation, value: store.timers.map(\.id))
    }
}

private struct TimerRow: View {
    let timer: CountdownTimer
    let store: TimerStore

    var body: some View {
        HStack(spacing: 12) {
            Button {
                timer.isRunning ? store.pause(timer.id) : store.resume(timer.id)
            } label: {
                CountdownRing(remaining: timer.remaining(at: store.now), duration: timer.duration, tint: timer.isRunning ? Color(TimerStore.remainingTint) : .secondary, lineWidth: 3) {
                    Image(systemName: timer.isRunning ? "pause.fill" : "play.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color(TimerStore.remainingTint))
                }
                .frame(width: 34, height: 34)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(timer.isRunning ? "Pause" : "Resume")
            .accessibilityLabel(timer.isRunning ? "Pause \(timer.label)" : "Resume \(timer.label)")
            VStack(alignment: .leading, spacing: 0) {
                remaining
                    .font(.system(size: 20, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(timer.isRunning ? .primary : .secondary)
                Text([timer.label, timer.endDate.map { "ends at \($0.formatted(date: .omitted, time: .shortened))" } ?? "paused"].joined(separator: " · "))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            Button {
                store.cancel(timer.id)
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(RoundButtonStyle(size: 24, tint: .secondary))
            .help("Cancel")
            .accessibilityLabel("Cancel \(timer.label)")
        }
        .padding(.horizontal, 12)
    }

    @ViewBuilder private var remaining: some View {
        if let endDate = timer.endDate {
            Text(timerInterval: endDate.addingTimeInterval(-max(timer.duration, 0))...endDate, countsDown: true)
        } else {
            Text(TimerFormat.countdown(timer.remaining(at: .now)))
        }
    }
}

/// A ring that empties as the time runs out.
private struct CountdownRing<Content: View>: View {
    let remaining: TimeInterval
    let duration: TimeInterval
    let tint: Color
    let lineWidth: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        ProgressRing(progress: duration > 0 ? remaining / duration : 0, tint: tint, lineWidth: lineWidth) { content }
            .animation(.linear(duration: 1), value: remaining)
    }
}

/// A large ring between two buttons.
private struct Dial<Ring: View, Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: Leading
    @ViewBuilder let ring: Ring
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 34) {
            leading
            ring
                .frame(width: TimerPlugin.dialSize, height: TimerPlugin.dialSize)
            trailing
        }
        .frame(maxWidth: .infinity)
        .frame(height: TimerPlugin.dialSize)
    }
}

private struct DialTime: View {
    let text: Text

    var body: some View {
        text
            .font(.system(size: 28, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.horizontal, 14)
    }
}

private struct StopwatchSection: View {
    let store: TimerStore

    private var isRunning: Bool {
        store.stopwatch.isRunning
    }

    var body: some View {
        Dial {
            Button {
                store.resetStopwatch()
            } label: {
                Image(systemName: "arrow.counterclockwise")
            }
            .buttonStyle(RoundButtonStyle(size: TimerPlugin.dialButtonSize))
            .help("Reset")
            .accessibilityLabel("Reset stopwatch")
            .disabled(!isRunning && store.stopwatch.accumulated == 0)
        } ring: {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !isRunning)) { timeline in
                let elapsed = store.stopwatch.elapsed(at: timeline.date)
                ProgressRing(progress: elapsed.truncatingRemainder(dividingBy: 60) / 60, tint: Color(TimerStore.remainingTint), lineWidth: TimerPlugin.dialLineWidth) {
                    DialTime(text: Text("\(TimerFormat.elapsed(elapsed))\(Text(TimerFormat.hundredths(elapsed)).font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundStyle(.secondary))"))
                }
            }
        } trailing: {
            Button {
                isRunning ? store.stopStopwatch() : store.startStopwatch()
            } label: {
                Image(systemName: isRunning ? "pause.fill" : "play.fill")
            }
            .buttonStyle(RoundButtonStyle(size: TimerPlugin.dialButtonSize, tint: Color(TimerStore.remainingTint)))
            .help(isRunning ? "Stop" : "Start")
            .accessibilityLabel(isRunning ? "Stop stopwatch" : "Start stopwatch")
        }
    }
}

private struct PomodoroSection: View {
    let store: TimerStore

    private var state: PomodoroState? {
        store.pomodoro
    }

    private var isRunning: Bool {
        state?.isRunning == true
    }

    private var phase: PomodoroPhase {
        state?.phase ?? .work
    }

    private var tint: Color {
        Color(phase.isBreak ? TimerStore.breakTint : TimerStore.workTint)
    }

    /// Before a phase starts, its length follows the settings.
    private var duration: TimeInterval {
        if let state, state.isRunning || state.remaining != nil { return state.duration }
        return store.pomodoroSettings.duration(for: phase)
    }

    var body: some View {
        Dial {
            Button {
                store.stopPomodoro()
            } label: {
                Image(systemName: "stop.fill")
            }
            .buttonStyle(RoundButtonStyle(size: TimerPlugin.dialButtonSize))
            .help("Stop")
            .accessibilityLabel("Stop Pomodoro")
            .disabled(state == nil)
        } ring: {
            CountdownRing(remaining: isRunning ? state!.remaining(at: store.now) : state?.remaining ?? duration, duration: duration, tint: tint, lineWidth: TimerPlugin.dialLineWidth) {
                VStack(spacing: 2) {
                    Text(phase.displayName)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(tint)
                    DialTime(text: remaining)
                    HStack(spacing: 5) {
                        ForEach(0..<PomodoroSettings.workPhasesPerLongBreak, id: \.self) { index in
                            Circle()
                                .fill(index < (state?.completedWorkPhases ?? 0) ? Color(TimerStore.workTint) : .white.opacity(0.2))
                                .frame(width: 5, height: 5)
                        }
                    }
                    .padding(.top, 2)
                }
            }
        } trailing: {
            Button {
                isRunning ? store.pausePomodoro() : store.startPomodoro()
            } label: {
                Image(systemName: isRunning ? "pause.fill" : "play.fill")
            }
            .buttonStyle(RoundButtonStyle(size: TimerPlugin.dialButtonSize, tint: tint))
            .help(isRunning ? "Pause" : "Start")
            .accessibilityLabel(isRunning ? "Pause Pomodoro" : "Start Pomodoro")
        }
    }

    private var remaining: Text {
        if let state, let endDate = state.endDate {
            Text(timerInterval: endDate.addingTimeInterval(-max(state.duration, 0))...endDate, countsDown: true)
        } else {
            Text(TimerFormat.countdown(state?.remaining ?? duration))
        }
    }
}
