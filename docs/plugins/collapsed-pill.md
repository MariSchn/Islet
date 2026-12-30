# Collapsed pill and announcements

While the notch is closed, it can grow slightly sideways into a pill: an icon to the left of the notch and a short status to the right. When other plugins have a pill too, they split off into small circles beside the pill. Below the pill, a plugin can briefly show an announcement.

## Publishing a pill

Set `context.pillStatus` whenever your status changes, and set it to `nil` when there is nothing to show:

```swift
func increment() {
    let step: Int = context.settings.value(forKey: Self.stepKey) ?? 1
    count += step
    context.pillStatus = PillStatus(text: "Count \(count)", systemImage: "number", priority: .ambient)
}

func reset() {
    count = 0
    context.pillStatus = nil
}
```

Clearing the pill matters: a plugin that keeps a stale pill can keep the notch showing it and hide more relevant ones. The host clears `pillStatus` after `deactivate()`, and pills of disabled plugins are never shown.

When the status follows from observable state, derive it instead of setting it by hand. `MediaController` exposes the pill as a computed property, and `MediaPlugin` hands it to the context:

```swift
context.derive(\.pillStatus) { controller.pillStatus }
```

The host recomputes the pill whenever the state it reads changes and only publishes values that differ from the current one, so a pill that returns `nil` when there is nothing to show is cleared automatically. A derived pill takes precedence over values set directly while the plugin is active; without `derive`, `pillStatus` can be set from anywhere on the main actor.

## Layout

| Part | Source |
| --- | --- |
| Left of the notch (36 pt) | `systemImage` as an SF Symbol, or a small dot when it is `nil`. |
| Right of the notch | `ring` if set, otherwise `artwork` if set (a rounded thumbnail), otherwise `text`. Ring and artwork take a 36 point column; the ring is drawn at 18 points (`NotchGeometry.pillRingDiameter`) and the artwork at 20 points (`NotchGeometry.pillArtworkSide`). Text takes as much width as it needs, up to 220 points and at most the width of the navigation row's side column, and is truncated with "…". |
| Color | Orange for `.attention` and `.urgent`, otherwise `tint` if set, otherwise white. |

`text` is always used as the accessibility label, so fill it in even when you show a ring or artwork.

A ring shows proportions, for example how many agent sessions are in each state:

```swift
let ring = PillStatus.Ring(segments: [
    .init(value: 2, tint: Color.Resolved(red: 0.4, green: 0.65, blue: 1)),
    .init(value: 1, tint: Color.Resolved(red: 0.2, green: 0.78, blue: 0.35))
])
context.pillStatus = PillStatus(text: "3 jobs running", systemImage: "gearshape.2", priority: .info, ring: ring)
```

Each segment's arc is proportional to its `value`, and a very small segment still shows as a dot. Segments with a value of 0 are skipped, and a ring without positive values is drawn as a faint empty circle. Colors are `Color.Resolved` so that `PillStatus` stays `Sendable`.

## Priorities

`PillStatus.Priority`, from lowest to highest:

| Priority | Use for | Example |
| --- | --- | --- |
| `.ambient` | Background information that is nice to see. | Music playing, an agent that finished. |
| `.info` | Something in progress the user started, or a heads-up. This is the default. | An agent working, a running timer or download, an event that starts soon. |
| `.attention` | Something that needs the user. Always shown, in orange. | An agent waiting for a permission decision. |
| `.urgent` | Like `.attention`, but wins over it. | |

Use `.attention` and `.urgent` sparingly: they override the user's choice of which pill to show.

## Which plugin's pill is shown

The host considers every enabled plugin with a non-nil `pillStatus`:

1. If any pill has priority `.attention` or higher, the most important one is shown.
2. Otherwise the user's choice under Settings › Notch › Collapsed Notch (`PillSelection`) decides:
   - **Last viewed plugin** (`lastViewed`, the default): the plugin that was open when the notch collapsed. If it has no pill, the most important pill is shown instead, and the notch keeps showing that plugin until its pill becomes `nil` or the notch is opened again.
   - **Latest activity** (`latestActivity`): the plugin with the most recent activity.
   - **Most important** (`mostImportant`): the most important pill.

The most important pill is the one with the highest priority. Among pills with the same priority, the one with the most recent activity wins.

A plugin's activity is the last time its pill went from `nil` to a value, its priority went up, or the user closed the notch on its screen or switched away from it. So the plugin the user looked at last stays in front of others with the same priority until one of them starts something new. Changing the text does not count as activity. Lowering the priority moves the pill behind all others with its new priority, so an agent that finished gives way to music that is still playing. So:

- To come back to the front, clear the pill when an activity ends and set it again when a new one starts.
- When an activity ends with a result the user should look at, lower the priority instead of clearing the pill, and clear it once the user has seen it (`context.isScreenVisible` became `true`) rather than after a fixed time, as `AgentsPlugin` does for finished agents.

When the user opens the notch, the host selects the plugin whose pill was shown, so the expanded notch continues where the pill left off. While an announcement is showing, it selects the plugin that made the announcement instead, unless the pill has a higher priority than the announcement or the user turned this off in the settings.

## Other pills

When more than one plugin has a pill, up to three of the others show as small circles beside the pill, most important first (by the same order: priority, then activity). The first splits off from the pill, and the others rest as a stack behind it that fans out into a row while the pointer is over it. When a pill ends, the circles after it move up and the last one slides back in. When the first circle's plugin becomes the main pill, the stack merges into the pill and splits off again with the most important of the remaining pills in front. The user chooses the side, or turns the circles off, under Settings › Notch › Collapsed Notch (`PillSplit`).

A circle has no room for text, so it shows:

- `ring` around `systemImage`, if set.
- Otherwise `gauge` around `systemImage`, if set: a value from 0 to 1 drawn as a ring in the pill's color, for example the battery level or the time left until an event. Only circles show `gauge`.
- Otherwise `artwork`, filling the circle.
- Otherwise `systemImage` alone, or a dot without one, in the pill's color.

Set `gauge` when the pill reports a level and has no ring, so the circle shows that level, not only which plugin it is. Clicking a circle opens its plugin.

The circles are hidden while the notch is open and while an announcement is showing.

## Announcements

An announcement is a one-line message shown below the pill for 4 seconds, for events the user should notice in passing:

```swift
if count >= 100 {
    context.announce(PillAnnouncement(text: "Counter reached 100", systemImage: "flag.checkered", priority: .info))
}
```

- Announcements appear only while the notch is closed. One made while the notch is open is dropped, not queued, and opening the notch dismisses the current one.
- Clicking an announcement opens the notch. Hovering over it doesn't, as it can appear right under the pointer.
- Each announcement is shown once, identified by its `id`. `PillAnnouncement.init` generates a new `id` by default, so create a new value for each event.
- If several plugins announce at the same time, the highest `priority` wins. A new announcement does not replace one of higher priority that is still visible.
- Put the important part of the text first: line breaks become spaces, and the notch grows to at most 420 points, so longer text is cut off at the end.
- `systemImage` is tinted with `tint` (white when `nil`); the text is white.
- A plugin holds only its latest announcement. The host clears it when the plugin is disabled.

Announcements are shown in addition to the pill, not instead of it. Avoid announcing something the user just did themselves, and consider making announcements optional in your settings, as `AgentsPlugin` does.
