import AppKit
import IsletCore
import SwiftUI

struct MediaScreen: View {
    let controller: MediaController
    let outputs: AudioOutputs

    var body: some View {
        VStack(spacing: MediaPlugin.browserSpacing) {
            Group {
                if let nowPlaying = controller.nowPlaying {
                    NowPlayingView(nowPlaying: nowPlaying, controller: controller, outputs: outputs)
                } else {
                    NothingPlayingView(controller: controller)
                }
            }
            .frame(height: MediaPlugin.nowPlayingHeight)
            if controller.isBrowsingPlaylists {
                PlaylistBrowser(controller: controller)
                    .frame(height: MediaPlugin.browserHeight(playlistCount: controller.playlists.count), alignment: .top)
                    .transition(.opacity)
            }
        }
    }
}

private struct NothingPlayingView: View {
    let controller: MediaController

    var body: some View {
        if let source = controller.source {
            if !controller.isSourceRunning {
                HStack(spacing: 8) {
                    ForEach(controller.sources, id: \.bundleIdentifier) { source in
                        Button { controller.launch(source) } label: {
                            PlayerTile(source: source, title: source.displayName, detail: "Open")
                        }
                    }
                }
                .buttonStyle(TileButtonStyle())
            } else if let error = controller.errorMessage {
                PlayerTile(source: source, title: "Can't control \(source.displayName)", detail: error, detailColor: .orange)
                    .card()
            } else if controller.capabilities.canBrowsePlaylists {
                Button { Task { await controller.togglePlaylists() } } label: {
                    PlayerTile(source: source, title: "Nothing playing", detail: controller.isBrowsingPlaylists ? "Hide playlists" : "Browse playlists")
                }
                .buttonStyle(TileButtonStyle())
            } else {
                Button { controller.launch(source) } label: {
                    PlayerTile(source: source, title: "Nothing playing", detail: "Open \(source.displayName)")
                }
                .buttonStyle(TileButtonStyle())
            }
        } else {
            PlayerTile(source: nil, title: "No player installed", detail: "Islet controls Spotify and Apple Music")
                .card()
        }
    }
}

private struct PlayerTile: View {
    let source: (any MediaSource)?
    let title: String
    let detail: String
    var detailColor = Color.secondary

    var body: some View {
        VStack(spacing: 6) {
            if let source, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: source.bundleIdentifier) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                    .resizable()
                    .frame(width: 52, height: 52)
            }
            VStack(spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(detailColor)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct TileButtonStyle: ButtonStyle {
    @State private var isHovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(.white.opacity(configuration.isPressed ? 0.08 : isHovering ? 0.04 : 0))
            .card()
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
    }
}

private struct NowPlayingView: View {
    let nowPlaying: NowPlaying
    let controller: MediaController
    let outputs: AudioOutputs
    @State private var showsVolume = false

    private var tint: Color {
        controller.tint.map(Color.init) ?? .white
    }

    private var capabilities: MediaCapabilities {
        controller.capabilities
    }

    var body: some View {
        HStack(spacing: 14) {
            ArtworkView(image: controller.artwork)
                .frame(width: MediaPlugin.nowPlayingHeight, height: MediaPlugin.nowPlayingHeight)
                .scaleEffect(nowPlaying.isPlaying ? 1 : 0.92)
            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(nowPlaying.title)
                            .font(.system(size: 15, weight: .semibold))
                        Text(nowPlaying.artist)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                    if capabilities.canFavorite {
                        ToggleButton(systemImage: nowPlaying.isFavorite ? "heart.fill" : "heart", isOn: nowPlaying.isFavorite, tint: tint, help: "Favorite") {
                            await controller.toggleFavorite()
                        }
                        .padding(.top, -3)
                        .padding(.trailing, -6)
                    }
                }
                Spacer(minLength: 0)
                transport
                Spacer(minLength: 0)
                ZStack(alignment: .bottom) {
                    if showsVolume, capabilities.canSetVolume {
                        VolumeSlider(volume: nowPlaying.volume, tint: tint) { volume in
                            await controller.setVolume(volume)
                        }
                    } else {
                        Timeline(nowPlaying: nowPlaying, fetchedAt: controller.nowPlayingDate, tint: tint) { position in
                            await controller.seek(to: position)
                        }
                    }
                    extras
                }
            }
        }
        .background {
            if let glow = controller.glow {
                Image(decorative: glow, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .mask { EllipticalGradient(colors: [.black, .clear], center: UnitPoint(x: 0.4, y: 0.5)) }
                    .opacity(nowPlaying.isPlaying ? 0.6 : 0.25)
                    .padding(-MediaPlugin.contentPadding)
            }
        }
        .animation(.smooth(duration: 0.35), value: nowPlaying.isPlaying)
    }

    private var transport: some View {
        HStack(spacing: 0) {
            if capabilities.canShuffle {
                ToggleButton(systemImage: "shuffle", isOn: nowPlaying.isShuffling, tint: tint, help: "Shuffle") {
                    await controller.toggleShuffle()
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 14) {
                TransportButton(systemImage: "backward.fill", size: 16, label: "Previous track") { await controller.previousTrack() }
                TransportButton(systemImage: nowPlaying.isPlaying ? "pause.fill" : "play.fill", size: 22, label: nowPlaying.isPlaying ? "Pause" : "Play") { await controller.playPause() }
                TransportButton(systemImage: "forward.fill", size: 16, label: "Next track") { await controller.nextTrack() }
            }
            Spacer(minLength: 0)
            if capabilities.canRepeat {
                ToggleButton(systemImage: nowPlaying.repeatMode == .one ? "repeat.1" : "repeat", isOn: nowPlaying.repeatMode != .off, tint: tint, help: "Repeat") {
                    await controller.cycleRepeatMode()
                }
            }
        }
        .padding(.horizontal, -6)
    }

    /// Sits between the two times.
    private var extras: some View {
        HStack(spacing: 6) {
            if !outputs.devices.isEmpty {
                OutputMenu(outputs: outputs)
            }
            if capabilities.canSetVolume {
                ToggleButton(systemImage: "speaker.wave.2.fill", isOn: showsVolume, tint: tint, help: "Volume") {
                    showsVolume.toggle()
                }
            }
            if capabilities.canBrowsePlaylists {
                ToggleButton(systemImage: "music.note.list", isOn: controller.isBrowsingPlaylists, tint: tint, help: "Playlists") {
                    await controller.togglePlaylists()
                }
            }
        }
        .frame(height: MediaPlugin.labelHeight)
    }
}

private struct OutputMenu: View {
    let outputs: AudioOutputs

    var body: some View {
        Menu {
            ForEach(outputs.devices) { device in
                Button {
                    outputs.select(device)
                } label: {
                    if device.id == outputs.currentID {
                        Label(device.name, systemImage: "checkmark")
                    } else {
                        Text(device.name)
                    }
                }
            }
        } label: {
            Image(systemName: "hifispeaker.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.45))
        }
        .menuStyle(.button)
        .buttonStyle(RoundHighlightStyle(size: 28))
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Output Device")
        .accessibilityLabel("Output Device")
    }
}

private struct ArtworkView: View {
    let image: CGImage?

    var body: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(.white.opacity(0.1))
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "music.note")
                        .font(.system(size: 28))
                        .foregroundStyle(.secondary)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private struct Timeline: View {
    let nowPlaying: NowPlaying
    let fetchedAt: Date?
    let tint: Color
    let onSeek: (TimeInterval) async -> Void
    @State private var isHovering = false
    @State private var scrubFraction: Double?
    @State private var seekTask: Task<Void, Never>?

    private var isActive: Bool { isHovering || scrubFraction != nil }

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.25, paused: !nowPlaying.isPlaying)) { context in
            let played = self.fraction(at: context.date)
            VStack(spacing: 0) {
                GeometryReader { proxy in
                    let width = proxy.size.width
                    let knobX = width * played
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.25)).frame(height: 4)
                        Capsule().fill(isActive ? tint : .white).frame(width: knobX, height: 4)
                        if isActive {
                            Circle()
                                .fill(.white)
                                .frame(width: 12, height: 12)
                                .offset(x: knobX - 6)
                        }
                        if let scrubFraction {
                            Text(timestamp(scrubFraction * nowPlaying.duration))
                                .font(.caption.monospacedDigit().weight(.medium))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                .fixedSize()
                                .offset(x: min(max(knobX - 24, 0), width - 48), y: -26)
                        }
                    }
                    .frame(height: proxy.size.height)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in scrubFraction = fraction(at: value.location.x, in: width) }
                            .onEnded { value in
                                let target = fraction(at: value.location.x, in: width)
                                scrubFraction = target
                                seekTask?.cancel()
                                seekTask = Task {
                                    await onSeek(target * nowPlaying.duration)
                                    guard !Task.isCancelled else { return }
                                    scrubFraction = nil
                                }
                            }
                    )
                }
                .frame(height: 14)
                .onHover { isHovering = $0 }
                .accessibilityElement()
                .accessibilityLabel("Position")
                .accessibilityValue("\(timestamp(played * nowPlaying.duration)) of \(timestamp(nowPlaying.duration))")
                .accessibilityAdjustableAction { direction in
                    let step: TimeInterval = direction == .increment ? 10 : -10
                    let target = min(max(played * nowPlaying.duration + step, 0), nowPlaying.duration)
                    seekTask?.cancel()
                    seekTask = Task { await onSeek(target) }
                }
                HStack {
                    Text(timestamp(played * nowPlaying.duration))
                    Spacer()
                    Text(timestamp(nowPlaying.duration))
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(height: MediaPlugin.labelHeight)
            }
            .animation(.easeOut(duration: 0.15), value: isActive)
        }
    }

    private func fraction(at date: Date) -> Double {
        if let scrubFraction { return scrubFraction }
        let position = fetchedAt.map { nowPlaying.position(at: date, fetchedAt: $0) } ?? nowPlaying.position
        guard nowPlaying.duration > 0 else { return 0 }
        return min(max(position / nowPlaying.duration, 0), 1)
    }

    private func fraction(at x: CGFloat, in width: CGFloat) -> Double {
        guard width > 0 else { return nowPlaying.progress }
        return min(max(x / width, 0), 1)
    }

    private func timestamp(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond))
    }
}

private struct VolumeSlider: View {
    let volume: Int
    let tint: Color
    let onChange: (Int) async -> Void
    @State private var dragged: Double?
    @State private var isDragging = false
    @State private var lastSent = Date.distantPast
    @State private var sendChain: Task<Void, Never>?

    private var displayed: Double { dragged ?? Double(volume) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "speaker.fill")
                GeometryReader { proxy in
                    let width = proxy.size.width
                    let fraction = min(max(displayed / 100, 0), 1)
                    let knobX = width * fraction
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.25)).frame(height: 4)
                        Capsule().fill(tint).frame(width: knobX, height: 4)
                        Circle()
                            .fill(.white)
                            .frame(width: 12, height: 12)
                            .offset(x: knobX - 6)
                    }
                    .frame(height: proxy.size.height)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                guard width > 0 else { return }
                                isDragging = true
                                let next = min(max(value.location.x / width, 0), 1) * 100
                                dragged = next
                                send(Int(next.rounded()), force: false)
                            }
                            .onEnded { value in
                                guard width > 0 else { return }
                                let next = min(max(value.location.x / width, 0), 1) * 100
                                dragged = next
                                isDragging = false
                                send(Int(next.rounded()), force: true)
                            }
                    )
                }
                .frame(height: 14)
                .accessibilityElement()
                .accessibilityLabel("Volume")
                .accessibilityValue("\(Int(displayed.rounded()))%")
                .accessibilityAdjustableAction { direction in
                    send(min(max(Int(displayed.rounded()) + (direction == .increment ? 10 : -10), 0), 100), force: true)
                }
                Image(systemName: "speaker.wave.3.fill")
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            Text("\(Int(displayed.rounded()))%")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: MediaPlugin.labelHeight)
        }
    }

    private func send(_ volume: Int, force: Bool) {
        let now = Date()
        guard force || now.timeIntervalSince(lastSent) >= 0.1 else { return }
        lastSent = now
        let previous = sendChain
        let finishesDrag = force
        sendChain = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            await onChange(volume)
            if finishesDrag, !isDragging {
                dragged = nil
            }
        }
    }
}

private struct RoundHighlightStyle: ButtonStyle {
    let size: CGFloat
    @State private var isHovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: size, height: size)
            .background(.white.opacity(configuration.isPressed ? 0.2 : isHovering ? 0.1 : 0), in: Circle())
            .contentShape(Circle())
            .onHover { isHovering = $0 }
    }
}

private struct TransportButton: View {
    let systemImage: String
    let size: CGFloat
    let label: String
    let action: () async -> Void

    var body: some View {
        Button {
            Task { await action() }
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: size, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(RoundHighlightStyle(size: size * 2))
        .accessibilityLabel(label)
    }
}

private struct ToggleButton: View {
    let systemImage: String
    let isOn: Bool
    let tint: Color
    let help: String
    let action: () async -> Void

    var body: some View {
        Button {
            Task { await action() }
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isOn ? tint : .white.opacity(0.45))
        }
        .buttonStyle(RoundHighlightStyle(size: 28))
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct PlaylistBrowser: View {
    let controller: MediaController

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                if let error = controller.playlistError, !controller.playlists.isEmpty {
                    Text(error)
                        .foregroundStyle(.orange)
                } else {
                    Text("Playlists")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    controller.hidePlaylists()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(RoundHighlightStyle(size: 18))
                .accessibilityLabel("Close Playlists")
            }
            .font(.system(size: 11, weight: .semibold))
            .lineLimit(1)
            .padding(.leading, 4)
            .frame(height: MediaPlugin.browserHeaderHeight, alignment: .top)
            list
                .card()
        }
    }

    @ViewBuilder private var list: some View {
        if controller.isLoadingPlaylists {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity)
                .frame(height: MediaPlugin.playlistRowHeight)
        } else if controller.playlists.isEmpty {
            Text(controller.playlistError ?? "No playlists")
                .font(.system(size: 11))
                .foregroundStyle(controller.playlistError == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: MediaPlugin.playlistRowHeight)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(controller.playlists) { playlist in
                        PlaylistRow(playlist: playlist) { await controller.play(playlist) }
                            .overlay(alignment: .bottom) {
                                if playlist.id != controller.playlists.last?.id {
                                    CardDivider().padding(.leading, 12)
                                }
                            }
                    }
                }
            }
            .scrollIndicators(.never)
        }
    }
}

private struct PlaylistRow: View {
    let playlist: MediaPlaylist
    let action: () async -> Void
    @State private var isHovering = false

    var body: some View {
        Button {
            Task { await action() }
        } label: {
            HStack(spacing: 8) {
                Text(playlist.name)
                    .font(.system(size: 13))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "play.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .opacity(isHovering ? 1 : 0)
            }
            .padding(.horizontal, 12)
            .frame(height: MediaPlugin.playlistRowHeight)
            .background(.white.opacity(isHovering ? 0.04 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}
