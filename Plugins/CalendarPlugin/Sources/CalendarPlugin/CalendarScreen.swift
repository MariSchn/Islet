import AppKit
import IsletCore
import SwiftUI

struct CalendarScreen: View {
    let controller: CalendarController

    var body: some View {
        if controller.authorization == .fullAccess {
            AgendaView(agenda: controller.agenda, now: controller.referenceDate)
        } else {
            CalendarAccessView(controller: controller)
        }
    }
}

private struct AgendaView: View {
    let agenda: CalendarAgenda
    let now: Date
    @Environment(\.notchAnimation) private var animation

    var body: some View {
        if agenda == .empty {
            VStack(spacing: 4) {
                Text("Nothing planned")
                    .font(.system(size: 13, weight: .medium))
                Text("No more events today or tomorrow.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(spacing: CalendarPlugin.sectionSpacing) {
                    if let event = agenda.highlight {
                        HighlightView(event: event, now: now)
                    }
                    ForEach(agenda.sections) { section in
                        VStack(alignment: .leading, spacing: 0) {
                            if agenda.showsHeader(of: section) {
                                Text(section.day.title)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.leading, 12)
                                    .frame(height: CalendarPlugin.headerHeight)
                            }
                            EventList(section: section, moreCount: section.id == agenda.sections.last?.id ? agenda.moreCount : 0, now: now)
                        }
                    }
                }
                .animation(animation, value: agenda)
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

/// The event that runs now or starts next.
private struct HighlightView: View {
    let event: CalendarEvent
    let now: Date

    var body: some View {
        let isInProgress = event.isInProgress(at: now)
        HStack(spacing: 12) {
            ProgressRing(progress: event.remainingFraction(at: now), tint: Color(event.color), lineWidth: 4) {
                CountdownLabel(countdown: event.countdown(at: now))
            }
            .frame(width: 46, height: 46)
            .accessibilityElement()
            .accessibilityLabel(event.countdownText(at: now))
            VStack(alignment: .leading, spacing: 3) {
                Text(event.displayTitle)
                    .font(.system(size: 15, weight: .semibold))
                HStack(spacing: 5) {
                    Text(isInProgress ? "Now" : "Next")
                        .fontWeight(.semibold)
                    Text([isInProgress ? "until \(event.end.shortTime)" : "\(event.start.shortTime) – \(event.end.shortTime)", event.place].compactMap(\.self).joined(separator: " · "))
                        .foregroundStyle(.secondary)
                }
                .font(.system(size: 11))
                .monospacedDigit()
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if event.showsJoin(at: now), let url = event.meetingURL {
                JoinButton(url: url)
                    .foregroundStyle(.black)
                    .background(.white, in: Capsule())
            }
        }
        .padding(.horizontal, 12)
        .frame(height: CalendarPlugin.highlightHeight)
        .background(Color(event.color).opacity(0.16))
        .card()
    }
}

/// The minutes, or the hours above the minutes.
private struct CountdownLabel: View {
    let countdown: Duration

    var body: some View {
        let minutes = Int(countdown.components.seconds / 60)
        VStack(spacing: -2) {
            if minutes < 60 {
                Text("\(minutes)")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                Text("min")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.secondary)
            } else if minutes < 24 * 60 {
                Text("\(minutes / 60)h")
                Text("\(minutes % 60)m")
            } else {
                Text("\(minutes / (24 * 60))d")
            }
        }
        .font(.system(size: 12, weight: .bold, design: .rounded))
        .monospacedDigit()
    }
}

private struct JoinButton: View {
    let url: URL

    var body: some View {
        Button {
            NSWorkspace.shared.open(url)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "video.fill")
                Text("Join")
            }
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 11)
            .frame(height: 26)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct EventList: View {
    let section: CalendarAgenda.Section
    let moreCount: Int
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(section.events) { event in
                EventRow(event: event, now: now, showsCountdown: section.day == .today)
                    .frame(height: CalendarPlugin.rowHeight)
                    .overlay(alignment: .top) {
                        if event.id != section.events.first?.id {
                            CardDivider()
                                .padding(.leading, 12)
                        }
                    }
            }
            if moreCount > 0 {
                Text("+\(moreCount) more")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: CalendarPlugin.moreLineHeight)
                    .overlay(alignment: .top) { CardDivider() }
                    .padding(.leading, 12)
            }
        }
        .card()
    }
}

private struct EventRow: View {
    let event: CalendarEvent
    let now: Date
    let showsCountdown: Bool

    var body: some View {
        HStack(spacing: 10) {
            times
            Capsule()
                .fill(Color(event.color))
                .frame(width: 3, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.displayTitle)
                    .font(.system(size: 13, weight: .medium))
                if let place = event.place {
                    Text(place)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if event.showsJoin(at: now), let url = event.meetingURL {
                JoinButton(url: url)
                    .background(.white.opacity(0.14), in: Capsule())
            } else if showsCountdown, !event.isAllDay {
                Text(event.countdownText(at: now))
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .fixedSize()
            }
        }
        .padding(.horizontal, 12)
    }

    private var times: some View {
        // The widest time keeps the columns of all rows aligned.
        Text(Self.widestTime)
            .fontWeight(.medium)
            .hidden()
            .accessibilityHidden(true)
            .overlay(alignment: .leading) {
                VStack(alignment: .leading, spacing: 1) {
                    if event.isAllDay {
                        Text("all day")
                            .foregroundStyle(.secondary)
                    } else {
                        Text(event.start.shortTime)
                            .fontWeight(.medium)
                        Text(event.end.shortTime)
                            .foregroundStyle(.secondary)
                    }
                }
                .fixedSize()
            }
            .font(.system(size: 11))
            .monospacedDigit()
    }

    private static let widestTime = Calendar.current.startOfDay(for: .now).addingTimeInterval(22 * 3600).shortTime
}

struct CalendarAccessView: View {
    let controller: CalendarController

    var body: some View {
        VStack(spacing: 10) {
            Text("Islet can't read your calendar")
                .font(.system(size: 13, weight: .medium))
            if controller.authorization == .notDetermined {
                Button("Allow Calendar Access") { Task { await controller.requestAccess() } }
            } else {
                Button("Open Privacy Settings") { EventKitSource.openPrivacySettings() }
            }
        }
        .buttonStyle(.bordered)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private extension Date {
    var shortTime: String { formatted(date: .omitted, time: .shortened) }
}
