import Foundation
import UIKit

/// `play_podcast` (Plan JF): "play the latest episode of The Daily" looks the show up in Apple's
/// public podcast directory, picks the episode, and opens it in the Podcasts app.
///
/// Apple offers no API that plays a podcast inside another app's player, so the tool hands the
/// episode's podcasts.apple.com link to the system as a universal link, which the Podcasts app
/// claims. It cannot pause, skip, resume or say what's playing, and the description says so, so the
/// model never promises them. Asked to resume, it hands the temple taps back to the paused player if
/// Avenkin was holding them, and says what the wearer can do. Everything the tool depends on arrives
/// through `PodcastToolEnvironment`, so tests drive it with fakes.
struct PodcastTool: NativeTool {
    let name = "play_podcast"
    #if AVENKIN_PHONE_ONLY
    private static let resume = "which Avenkin cannot press play on: it says how to start it"
    #else
    private static let resume = "which Avenkin cannot press play on: it gives the wearer's temple taps back to the podcast and says how to start it"
    #endif
    let description = """
        Play a podcast by name in the Apple Podcasts app. Looks the show up in Apple's podcast directory and opens \
        the chosen episode in Podcasts, which plays it. Use for "play the latest episode of X", "put on the X podcast", \
        "play an episode of X about Y". Actions: play ('query' = the show; optional 'episode' = 'latest' or words \
        from the episode), search ('query' = words; lists matching shows), resume (no 'query'; "press play on my podcast", \
        "carry on the podcast": the one already loaded, \(Self.resume)). \
        It cannot pause, skip or say what Podcasts is playing. Music and Apple Music go to music_control, not here.
        """
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "action": [
                "type": "string",
                "description": "play (default), search or resume",
            ],
            "query": [
                "type": "string",
                "description": "The show's name as the wearer said it, e.g. 'The Daily', '99% Invisible'. Needed for play and search",
            ],
            "episode": [
                "type": "string",
                "description": "Optional: 'latest', or words from the episode the wearer wants ('the one about elevators')",
            ],
        ],
        "required": [] as [String],
    ]

    var makeEnvironment: @MainActor () -> PodcastToolEnvironment = { PodcastToolEnvironment.live() }

    func execute(args: [String: Any]) async throws -> String {
        ActivityToolReporting.title("Didn't open a podcast")
        let action = (args["action"] as? String)?.lowercased() ?? "play"
        let named = (args["query"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // A paused podcast with no show named. Nothing leaves the phone, so no egress check. With a
        // show named it is a play like any other.
        if ["resume", "continue", "unpause"].contains(action), named.isEmpty {
            // It only says how to start it: nothing is opened or played.
            ActivityToolReporting.noRow()
            let environment = await MainActor.run { makeEnvironment() }
            let tapsWereHeld = await environment.holdsTempleTaps()
            environment.playbackRequested()
            return PodcastPhraser.cannotResume(tapsHandedBack: tapsWereHeld)
        }
        guard MedicalEgressGuard.allows(.podcastDirectory) else { return MedicalEgressRefusal.userMessage }
        guard let query = args["query"] as? String, !query.trimmingCharacters(in: .whitespaces).isEmpty else {
            return PodcastPhraser.whichPodcast
        }
        let environment = await MainActor.run { makeEnvironment() }

        if action == "search" {
            ActivityToolReporting.noRow()
            let shows: [PodcastShow]
            do {
                shows = try await environment.directory.searchShows(matching: MusicRequestParser.spokenForm(query), limit: 5)
            } catch {
                return PodcastPhraser.directoryUnreachable
            }
            return PodcastPhraser.found(shows, for: query)
        }

        guard let request = PodcastRequestParser.parse(query: query, episode: args["episode"] as? String) else {
            return PodcastPhraser.whichPodcast
        }

        let shows: [PodcastShow]
        do {
            shows = try await environment.directory.searchShows(matching: request.show, limit: 5)
        } catch {
            return PodcastPhraser.directoryUnreachable
        }
        guard let show = PodcastRanker.bestShow(for: request, in: shows) else {
            return PodcastPhraser.noShow(request.show)
        }

        let episodes = (try? await environment.directory.episodes(ofShow: show.id, limit: 25)) ?? []
        guard let pick = PodcastRanker.pickEpisode(request.episode, from: episodes) else {
            // The directory listed no episodes: the show's own page is the best there is.
            guard let url = PodcastDeepLink.openable(show.pageURL) else { return PodcastPhraser.noLink(show.title) }
            environment.playbackRequested()
            guard await environment.open(url) else { return PodcastPhraser.podcastsAppMissing }
            ActivityToolReporting.title("Opened a podcast for you")
            return PodcastPhraser.openingShow(show)
        }
        guard let url = PodcastDeepLink.openable(pick.episode.pageURL) else { return PodcastPhraser.noLink(show.title) }
        environment.playbackRequested()
        guard await environment.open(url) else { return PodcastPhraser.podcastsAppMissing }
        ActivityToolReporting.title("Opened a podcast for you")
        return PodcastPhraser.opening(pick, of: show, asked: request.episode)
    }
}

/// What `play_podcast` needs from the world.
struct PodcastToolEnvironment {
    var directory: any PodcastDirectorySearching
    /// Hands a podcasts.apple.com link to the system as a universal link only; false when no app
    /// claims it, which on an iPhone means Podcasts is not installed.
    var open: @MainActor (URL) async -> Bool
    /// Tells the temple-tap trigger to stand down before another player takes Now Playing.
    var playbackRequested: () -> Void
    /// Whether the wearer has given Avenkin their temple taps. `playbackRequested` hands them back
    /// to the player until the glasses are next put on, so a tap is worth suggesting only then: with
    /// the setting off, what a tap does is the glasses' business and not ours to promise.
    var holdsTempleTaps: @MainActor () -> Bool = { false }

    @MainActor
    static func live() -> PodcastToolEnvironment {
        PodcastToolEnvironment(
            directory: AppleLookupPodcastDirectory(),
            open: { url in
                await withCheckedContinuation { continuation in
                    UIApplication.shared.open(url, options: [.universalLinksOnly: true]) {
                        continuation.resume(returning: $0)
                    }
                }
            },
            playbackRequested: {
                NotificationCenter.default.post(name: MediaTriggerService.userPlaybackRequested, object: nil)
            },
            holdsTempleTaps: {
                #if AVENKIN_PHONE_ONLY
                false
                #else
                Config.mediaTriggerEnabled
                #endif
            })
    }
}

/// The sentences `play_podcast` speaks. Pure.
enum PodcastPhraser {
    static let whichPodcast = "Which podcast would you like?"
    static let directoryUnreachable = "I couldn't reach the podcast directory just now."
    static let podcastsAppMissing = "The Podcasts app doesn't seem to be installed on this phone."

    /// No app can press play in Podcasts. "Should", because iOS picks which paused player a tap
    /// reaches once Avenkin has let go.
    static func cannotResume(tapsHandedBack: Bool) -> String {
        tapsHandedBack
            ? "I can't press play in Podcasts. I've let go of your temple taps until you next put your glasses on, so a tap should start it. Or name a show and I'll open its latest episode."
            : "I can't press play in Podcasts. You can start it from the Lock Screen, or name a show and I'll open its latest episode."
    }

    static func noShow(_ name: String) -> String {
        "I couldn't find a podcast called \(name)."
    }

    static func noLink(_ show: String) -> String {
        "I found \(show), but the directory gave no link I can open."
    }

    static func openingShow(_ show: PodcastShow) -> String {
        "Opening \(show.title) in Podcasts."
    }

    static func opening(_ pick: PodcastRanker.EpisodePick, of show: PodcastShow, asked: PodcastEpisodeHint) -> String {
        let episode = pick.episode.title
        switch asked {
        case .unspecified, .latest:
            return "Opening the latest episode of \(show.title) in Podcasts: \(episode)."
        case .about where pick.matchedTopic:
            return "Opening \(episode), from \(show.title), in Podcasts."
        case .about(let topic):
            return "I couldn't find an episode of \(show.title) about \(topic), so I'm opening the latest one in Podcasts: \(episode)."
        }
    }

    static func found(_ shows: [PodcastShow], for query: String) -> String {
        guard !shows.isEmpty else { return "I couldn't find any podcasts matching \(query)." }
        let list = shows.prefix(5).map { show -> String in
            if let author = show.author, !author.isEmpty { return "\(show.title) by \(author)" }
            return show.title
        }.joined(separator: "; ")
        return "Podcasts matching \(query): \(list). Say which one to play."
    }
}
