import AppKit
import SwiftUI

/// Now Playing, with transport controls.
///
/// Spotify and Music both post a distributed notification on every track and
/// play-state change, with the metadata already in `userInfo` — so track, artist
/// and play state cost nothing to keep current. The progress bar is interpolated
/// from the last reported position rather than polled, so watching a song play
/// is arithmetic, not a stream of Apple Events.
@Observable
@MainActor
final class NowPlayingModel: WidgetModel {
    var track = ""
    var artist = ""
    var album = ""
    var playing = false
    var source = ""
    var artwork: NSImage?
    var duration: Double = 0

    /// Ticked so the progress bar advances. Nothing is fetched.
    var now = Date()

    private var positionAtUpdate: Double = 0
    private var positionStamp = Date()
    private var lastAdopt = Date.distantPast
    /// Which track the current artwork belongs to, so a periodic re-read doesn't
    /// throw away a perfectly good image and fetch it again — that blank gap was
    /// the flicker every 30 seconds.
    private var artworkKey = ""
    private var tokens: [NSObjectProtocol] = []
    private var confirmation: Task<Void, Never>?

    /// One second while something is playing, so the elapsed time counts in real
    /// time rather than jumping in steps. Paused, it drops to `.never` and stops
    /// waking the shared timer entirely — a paused player has nothing to advance.
    ///
    /// This is the app's only one-second cadence, and it is deliberately the
    /// exception: it exists solely while music plays *and* the desktop is
    /// visible, and the tick itself is a single `Date()` assignment. Everything
    /// else on screen keeps its own slower cadence and is unaffected.
    override var refresh: Refresh { playing ? .seconds(1) : .never }

    var elapsed: Double {
        let value = playing
            ? positionAtUpdate + now.timeIntervalSince(positionStamp)
            : positionAtUpdate
        return min(max(0, value), duration > 0 ? duration : value)
    }

    var progress: Double { duration > 0 ? elapsed / duration : 0 }
    var hasTrack: Bool { !track.isEmpty }

    override func tick() async {
        guard playing else { return }
        // Quitting Spotify mid-song posts no "paused" notification, so without
        // this the widget would count seconds at 1 Hz for the rest of the day.
        guard runningPlayer() != nil else {
            setPlaying(false)
            return
        }
        now = Date()
        // Notifications get missed — a seek, a queue change, or simply Spotify
        // not posting. Re-reading twice a minute while playing keeps the bar
        // honest instead of letting it drift from a stale snapshot.
        if now.timeIntervalSince(lastAdopt) > 30 { adoptCurrentTrack() }
    }

    override func start() {
        let center = DistributedNotificationCenter.default()
        let feeds: [(String, String)] = [
            ("com.spotify.client.PlaybackStateChanged", "Spotify"),
            ("com.apple.iTunes.playerInfo", "Music"),
        ]
        for (name, label) in feeds {
            let token = center.addObserver(forName: .init(name), object: nil, queue: .main) { note in
                MainActor.assumeIsolated { self.apply(note.userInfo, from: label) }
            }
            tokens.append(token)
        }
        // Notifications only fire on *change*, so music already playing when the
        // app launches would otherwise show as "Nothing playing" until the next
        // track. One query at startup closes that gap; after this it's all push.
        adoptCurrentTrack()
    }

    /// Which player is already open. Checked via running applications rather
    /// than AppleScript so we never launch an app just to ask it a question.
    private func runningPlayer() -> String? {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        if running.contains("com.spotify.client") { return "Spotify" }
        if running.contains("com.apple.Music") { return "Music" }
        return nil
    }

    private func adoptCurrentTrack() {
        guard let app = runningPlayer() else { return }
        lastAdopt = Date()
        // Spotify reports track duration in milliseconds, Music in seconds.
        let divisor = app == "Spotify" ? 1000.0 : 1.0

        // Returns a list, not one joined string. Numbers then come back as typed
        // descriptors — string-formatting them would use the user's locale and a
        // decimal comma parses back as nil, silently zeroing the timings.
        let script = """
        tell application "\(app)"
            set t to current track
            return {name of t, artist of t, album of t, duration of t, \
                    player position, (player state as text)}
        end tell
        """

        Task.detached(priority: .utility) {
            guard let apple = NSAppleScript(source: script) else { return }
            var error: NSDictionary?
            let list = apple.executeAndReturnError(&error)
            // Permission refused or nothing loaded: leave the empty state alone.
            guard error == nil, list.numberOfItems >= 6,
                  let name = list.atIndex(1)?.stringValue, !name.isEmpty else { return }

            let artist = list.atIndex(2)?.stringValue ?? ""
            let album = list.atIndex(3)?.stringValue ?? ""
            let rawDuration = list.atIndex(4)?.doubleValue ?? 0
            let position = list.atIndex(5)?.doubleValue ?? 0
            let state = list.atIndex(6)?.stringValue ?? ""

            await MainActor.run {
                self.assign(\.track, name)
                self.assign(\.artist, artist)
                self.assign(\.album, album)
                self.assign(\.duration, rawDuration / divisor)
                self.positionAtUpdate = position
                self.positionStamp = Date()
                self.now = self.positionStamp
                self.setPlaying(state.lowercased().contains("playing"))
                self.assign(\.source, app)
                self.loadArtwork(for: app, key: "\(app)|\(name)")
            }
        }
    }

    override func stop() {
        tokens.forEach(DistributedNotificationCenter.default().removeObserver)
        tokens.removeAll()
        confirmation?.cancel()
        confirmation = nil
    }

    // MARK: - Controls

    func playPause() {
        setPlaying(!playing)      // optimistic; `confirm()` settles it
        positionAtUpdate = elapsed
        positionStamp = Date()
        send("playpause")
    }

    func next() { skip("next track") }
    func previous() { skip("previous track") }

    /// Zero the bar immediately so it doesn't briefly show the previous track's
    /// progress against the new track's length.
    private func skip(_ command: String) {
        positionAtUpdate = 0
        positionStamp = Date()
        now = positionStamp
        send(command)
    }

    /// Assign only on a real change. Writing an identical value to an
    /// `@Observable` property still invalidates the view.
    private func assign<T: Equatable>(_ path: ReferenceWritableKeyPath<NowPlayingModel, T>,
                                      _ value: T) {
        if self[keyPath: path] != value { self[keyPath: path] = value }
    }

    /// Changing play state changes our cadence, so the scheduler is told.
    private func setPlaying(_ value: Bool) {
        guard value != playing else { return }
        playing = value
        Scheduler.shared.reschedule(self)
    }

    private func send(_ command: String) {
        // Whichever player is actually open. `source` is empty until a track has
        // been read once, and defaulting that to Spotify sent an Apple Music
        // listener's clicks to an app they weren't using — launching it, even.
        guard let app = source.isEmpty ? runningPlayer() : source else { return }

        Task.detached(priority: .userInitiated) {
            // Discarded explicitly: the descriptor it returns isn't Sendable, and
            // letting it be the closure's result makes the Task carry it out.
            _ = NSAppleScript(source: "tell application \"\(app)\" to \(command)")?
                .executeAndReturnError(nil)
        }
        confirm()
    }

    /// Read the player's real state back after a command instead of trusting it.
    ///
    /// Both players are unreliable here in different ways: a skip notification
    /// often carries the track that just *ended* rather than the one starting,
    /// and a pause notification is sometimes not posted at all. Neither is
    /// self-correcting, because pausing drops the widget to `.never` and no tick
    /// ever comes to notice. Two reads: one for the quick case, one after the
    /// player has settled on the new track.
    private func confirm() {
        confirmation?.cancel()
        confirmation = Task { @MainActor [weak self] in
            for delay in [250, 800] {
                try? await Task.sleep(for: .milliseconds(delay))
                guard !Task.isCancelled, let self else { return }
                self.adoptCurrentTrack()
            }
        }
    }

    // MARK: - Incoming state

    private func apply(_ info: [AnyHashable: Any]?, from label: String) {
        guard let info else { return }
        let newTrack = info["Name"] as? String ?? ""

        assign(\.track, newTrack)
        assign(\.artist, info["Artist"] as? String ?? "")
        assign(\.album, info["Album"] as? String ?? "")
        setPlaying((info["Player State"] as? String) == "Playing")
        assign(\.source, label)

        // Spotify reports milliseconds as "Duration"; Music uses "Total Time".
        let millis = (info["Duration"] as? Double) ?? (info["Total Time"] as? Double) ?? 0
        assign(\.duration, millis > 0 ? millis / 1000 : 0)
        positionAtUpdate = info["Playback Position"] as? Double ?? 0
        positionStamp = Date()
        now = positionStamp

        // Artwork isn't in the payload, so ask the app for it. The key check
        // inside means an unchanged track keeps the image it already has.
        loadArtwork(for: label, key: "\(label)|\(newTrack)")
    }

    private func loadArtwork(for label: String, key: String) {
        guard key != artworkKey else { return }   // same track: keep what we have
        artworkKey = key
        artwork = nil
        // Only Spotify exposes a plain URL; Music returns raw image data that is
        // awkward over AppleScript, so it falls back to the placeholder glyph.
        guard label == "Spotify" else { return }

        Task.detached(priority: .utility) {
            let script = "tell application \"Spotify\" to return artwork url of current track"
            guard let apple = NSAppleScript(source: script) else { return }
            var error: NSDictionary?
            let result = apple.executeAndReturnError(&error)
            guard error == nil,
                  let string = result.stringValue,
                  let url = URL(string: string),
                  let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = NSImage(data: data) else { return }
            await MainActor.run { self.artwork = image }
        }
    }
}

enum NowPlayingWidget {
    static let kind = WidgetKind.of(
        "nowplaying", "Now Playing", icon: "music.note",
        detail: "Current track from Spotify or Music, with play, skip and a progress bar.",
        cadence: "Live while music plays", category: "Media",
        size: CGSize(width: 300, height: 152),
        interactive: true,
        model: { NowPlayingModel() }
    ) { model in
        NowPlayingView(model: model)
    }
}

/// Split into four subviews on purpose, and this is the app's clearest example
/// of why that matters.
///
/// `@Observable` rebuilds a view when a property *that view's own body read*
/// changes. As one body, the elapsed second rebuilt the artwork, the titles and
/// the transport buttons sixty times a minute — the app's most expensive habit.
/// Only `Elapsed` reads the ticking clock, so only `Elapsed` is invalidated by it.
struct NowPlayingView: View {
    let model: NowPlayingModel

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 12) {
                Artwork(model: model)
                Titles(model: model)
                Spacer(minLength: 0)
            }

            // `duration` changes once per track, so reading it here is fine.
            if model.duration > 0 { Elapsed(model: model) }

            Spacer(minLength: 0)

            // Full width and centred, sitting under the progress bar rather than
            // tucked beside the artwork.
            Controls(model: model).frame(maxWidth: .infinity)
        }
    }
}

private struct Artwork: View {
    let model: NowPlayingModel

    var body: some View {
        Group {
            if let art = model.artwork {
                Image(nsImage: art).resizable().scaledToFill()
            } else {
                RoundedRectangle(cornerRadius: 9)
                    .fill(.quaternary)
                    .overlay {
                        Image(systemName: "music.note")
                            .font(.system(size: 20)).foregroundStyle(Theme.secondary)
                    }
            }
        }
        .frame(width: 62, height: 62)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

private struct Titles: View {
    let model: NowPlayingModel

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if model.hasTrack {
                Text(model.track)
                    .font(.system(size: 15, weight: .semibold))
                    .clamped()
                Text(model.artist)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondary)
                    .clamped()
            } else {
                Text("Nothing playing")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.secondary)
                Text("Open Spotify or Music")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.tertiary)
            }
        }
    }
}

/// The only part that changes every second, and so the only part rebuilt by it.
private struct Elapsed: View {
    let model: NowPlayingModel

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(.primary.opacity(0.75))
                        .frame(width: max(2, geometry.size.width * model.progress))
                }
            }
            .frame(height: 4)

            HStack {
                Text(clock(model.elapsed))
                Spacer()
                Text(clock(model.duration))
            }
            .font(.system(size: 10)).foregroundStyle(Theme.secondary).monospacedDigit()
        }
    }

    private func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

private struct Controls: View {
    let model: NowPlayingModel

    var body: some View {
        HStack(spacing: 26) {
            button("backward.end.fill", size: 15) { model.previous() }
            button(model.playing ? "pause.fill" : "play.fill", size: 21) { model.playPause() }
            button("forward.end.fill", size: 15) { model.next() }
        }
        .disabled(!model.hasTrack)
        .opacity(model.hasTrack ? 1 : 0.35)
    }

    private func button(_ symbol: String, size: CGFloat,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size))
                .frame(width: 30, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
