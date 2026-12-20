import Foundation
@preconcurrency import MusicKit

/// What the Music app has loaded, read through MusicKit, off the main thread and for a bounded time.
///
/// `MPMusicPlayerController.nowPlayingItem` froze the app twice (builds 802 and 858): it waits on
/// Apple's music service with no limit, and Apple allows that class only on the main thread, so the
/// wait was the whole app's. MusicKit's `SystemMusicPlayer` is the same player and carries no such
/// rule, so its answer can be waited for elsewhere and given up on. Nothing in the app reads
/// `nowPlayingItem` any more; `MusicPlayerFreezeTests` keeps it so.
enum MusicNowPlayingReader {

    /// One for the app: a read that is stuck is stuck for everybody who would ask next.
    @MainActor
    static let shared = BoundedBlockingRead<NowPlayingSummary?>(
        label: "music.nowPlaying", limit: .seconds(2),
        onStuck: { PrivacyLog.device(.nowPlaying, .readTimedOut) },
        work: { MusicNowPlayingReader.read() })

    /// Blocking. Only ever called on the reader's own queue.
    nonisolated private static func read() -> NowPlayingSummary? {
        // Without access there is nothing to see, and asking would put up a prompt nobody expects.
        guard MusicAuthorization.currentStatus == .authorized else { return nil }
        let player = SystemMusicPlayer.shared
        // The player may fill its queue in after it is first touched, so an empty one is asked again.
        var entry = player.queue.currentEntry
        for _ in 0..<4 where entry == nil {
            Thread.sleep(forTimeInterval: 0.1)
            entry = player.queue.currentEntry
        }
        guard let entry else { return nil }

        let elapsed = player.playbackTime
        var summary = NowPlayingSummary(title: entry.title, artist: entry.subtitle,
                                        state: state(player.state.playbackStatus),
                                        elapsed: elapsed.isFinite ? elapsed : nil,
                                        provider: .appleMusic)
        switch entry.item {
        case .song(let song):
            summary.title = song.title
            summary.artist = song.artistName
            summary.album = song.albumTitle
            summary.releaseYear = song.releaseDate.map { Calendar.current.component(.year, from: $0) }
            summary.duration = song.duration.flatMap { $0 > 0 ? $0 : nil }
            summary.catalogID = catalogID(song.id.rawValue)
        case .musicVideo(let video):
            summary.title = video.title
            summary.artist = video.artistName
            summary.album = video.albumTitle
            summary.duration = video.duration.flatMap { $0 > 0 ? $0 : nil }
        default:
            break
        }
        return summary
    }

    nonisolated private static func state(_ status: MusicPlayer.PlaybackStatus) -> NowPlayingSummary.State {
        switch status {
        case .playing, .seekingForward, .seekingBackward: return .playing
        case .paused, .interrupted: return .paused
        case .stopped: return .stopped
        @unknown default: return .paused
        }
    }

    /// A song from the wearer's library is identified by a library id ("i.…", or a long number), not
    /// a catalogue one. Only what can be a catalogue id is passed on, and whoever uses it still
    /// checks the song it names.
    nonisolated static func catalogID(_ raw: String) -> String? {
        guard !raw.isEmpty, raw != "0", raw.count <= 12, raw.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return raw
    }
}
