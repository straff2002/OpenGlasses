import SwiftUI
import UIKit

/// The pictures behind the stickers, decoded once at the size a screen draws.
@MainActor
enum CharacterPictures {
    private static let cache = NSCache<NSString, UIImage>()
    /// The longest side drawn anywhere, in pixels: the Character screen's preview on a 3× phone.
    private static let drawnSide: CGFloat = 480

    static func picture(_ sticker: CharacterSticker, in store: CharacterStore) -> UIImage? {
        let url = store.pictureURL(sticker)
        let key = url.path as NSString
        if let kept = cache.object(forKey: key) { return kept }
        guard let data = try? Data(contentsOf: url), let full = UIImage(data: data) else { return nil }
        let longest = max(full.size.width * full.scale, full.size.height * full.scale)
        let share = min(1, drawnSide / max(1, longest))
        let size = CGSize(width: full.size.width * full.scale * share, height: full.size.height * full.scale * share)
        let picture = full.preparingThumbnail(of: size) ?? full
        cache.setObject(picture, forKey: key)
        return picture
    }

    /// The same sticker drawn for the glasses display, or nil when its file can't be read.
    static func lensPicture(_ sticker: CharacterSticker, in store: CharacterStore) -> HUDPicture? {
        let key = store.pictureURL(sticker).path as NSString
        let drawn: UIImage
        if let kept = lensCache.object(forKey: key) {
            drawn = kept
        } else {
            guard let full = picture(sticker, in: store),
                  let made = CharacterLensStill.draw(full, seeThrough: sticker.seeThrough) else { return nil }
            lensCache.setObject(made, forKey: key)
            drawn = made
        }
        return CharacterLensStill.picture(drawn, of: sticker)
    }

    private static let lensCache = NSCache<NSString, UIImage>()

    static func forget() {
        cache.removeAllObjects()
        lensCache.removeAllObjects()
    }
}

/// One sticker, still.
struct CharacterPicture: View {
    let sticker: CharacterSticker
    let picture: UIImage

    var body: some View {
        if sticker.seeThrough {
            Image(uiImage: picture).resizable().scaledToFit()
        } else {
            // A photo with its background: round, like every other picture in the app's tiles.
            Image(uiImage: picture).resizable().scaledToFill()
                .clipShape(.circle)
        }
    }
}

/// The character in one mood, moving the way the wearer chose. Decoration: the words beside it carry
/// the state, so it is hidden from VoiceOver and takes no touches. With no picture it draws `symbol`.
struct CharacterMark<Symbol: View>: View {
    let mood: CharacterMood
    let side: CGFloat
    @ObservedObject var store: CharacterStore
    @ObservedObject var activity: PlaybackActivityMonitor
    @ViewBuilder var symbol: Symbol

    @State private var shown: CharacterSticker?
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        // The one chosen when the mood began, unless the wearer has since removed it.
        let offered = store.character.stickers(showing: mood)
        let current = shown.flatMap { offered.contains($0) ? $0 : nil } ?? offered.first
        Group {
            if let current, let picture = CharacterPictures.picture(current, in: store) {
                moving(CharacterPicture(sticker: current, picture: picture))
                    .frame(width: side, height: side)
            } else {
                symbol
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
        .onChange(of: mood, initial: true) { _, mood in
            shown = CharacterRotation.next(of: store.character.stickers(showing: mood), after: shown?.id)
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
            .receive(on: RunLoop.main)) { _ in
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
    }

    @ViewBuilder
    private func moving(_ picture: CharacterPicture) -> some View {
        let strength = store.character.strength
        let movement = CharacterMotion.movement(
            for: mood, chosen: store.character.choice(for: mood).movement, strength: strength,
            reduceMotion: reduceMotion, lowPower: lowPower)
        if movement == .still || scenePhase != .active {
            picture
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                let frame = CharacterMotion.frame(movement, strength: strength,
                                                  at: context.date.timeIntervalSinceReferenceDate,
                                                  level: mood == .speaking ? activity.activity : nil)
                picture
                    .scaleEffect(x: frame.scaleX, y: frame.scaleY, anchor: .bottom)
                    .rotationEffect(.degrees(frame.degrees), anchor: .bottom)
                    .offset(y: -frame.rise * side)
            }
        }
    }
}

/// The session card's character. It watches the signals the card itself doesn't, so a confirmation
/// or a lost connection redraws this and not the whole card.
struct CharacterStatusMark<Symbol: View>: View {
    /// What the card already knows: the turn, the mic and any problem it reports.
    let card: CharacterSignals
    let side: CGFloat
    /// The chosen model answers with no connection.
    let answersOffline: Bool
    @ObservedObject var store: CharacterStore
    @ObservedObject var confirmations: ToolConfirmationCoordinator
    @ObservedObject var reachability: Reachability
    @ObservedObject var walking: WalkingRouteService
    let activity: PlaybackActivityMonitor
    @ViewBuilder var symbol: Symbol

    @AppStorage("characterFirstUseToday") private var firstUse: Double = 0
    @State private var greeting = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        CharacterMark(mood: CharacterMoodResolver.mood(signals, isAdded: store.character.isAdded),
                      side: side, store: store, activity: activity) { symbol }
            .task(id: scenePhase) { await greetWhileItIsMorning() }
    }

    private var signals: CharacterSignals {
        var now = card
        now.needsOK = confirmations.pending != nil
        now.cannotAnswer = !reachability.isOnline && !answersOffline
        if case .guiding = walking.state { now.walking = true }
        now.greeting = greeting
        return now
    }

    private func greetWhileItIsMorning() async {
        guard scenePhase == .active else { return }
        let now = Date()
        let noted = firstUse > 0 ? Date(timeIntervalSince1970: firstUse) : nil
        let first = CharacterGreeting.firstUse(noted: noted, now: now, calendar: .current)
        if first != noted { firstUse = first.timeIntervalSince1970 }
        greeting = CharacterGreeting.shows(firstUse: first, now: now, calendar: .current)
        guard greeting else { return }
        try? await Task.sleep(for: .seconds(CharacterGreeting.length - now.timeIntervalSince(first)))
        if !Task.isCancelled { greeting = false }
    }
}
