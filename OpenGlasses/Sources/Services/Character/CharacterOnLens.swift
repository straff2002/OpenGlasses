import UIKit

/// Plan OJ P2: the wearer's own sticker over the Listening and Thinking cards on the glasses display.
///
/// Chosen as the session card chooses it (the mood's own, else Ready's, never the same one twice
/// running) and hidden at work and in Medical Compliance by the same rule. It goes to the glasses
/// and nowhere else: `HUDPicture.contentKey` names the sticker by its id only.
@MainActor
final class CharacterOnLens {
    private let store: CharacterStore
    private let pick: (Int) -> Int
    /// What each mood showed last, so the next turn shows another when there is one.
    private var last: [CharacterMood: UUID] = [:]

    init(store: CharacterStore? = nil, pick: @escaping (Int) -> Int = { Int.random(in: 0..<$0) }) {
        self.store = store ?? .shared
        self.pick = pick
    }

    func still(for mood: CharacterMood, fieldAssistOn: Bool, jobOpen: Bool, medical: Bool) -> HUDPicture? {
        store.loadIfNeeded()
        guard CharacterVisibility.shows(on: store.isOn, hasSticker: !store.character.isEmpty,
                                        fieldAssistOn: fieldAssistOn, jobOpen: jobOpen, medical: medical),
              let sticker = CharacterRotation.next(of: store.character.stickers(showing: mood), after: last[mood],
                                                   pick: pick) else { return nil }
        last[mood] = sticker.id
        return CharacterPictures.lensPicture(sticker, in: store)
    }
}

/// Draws a sticker for an additive display, where black is clear.
///
/// The bitmap is a strip as wide as the lens's column (`HUDAnswerThumbnail` says why: a picture is
/// always drawn across the column) with the sticker at its left edge, over the heading. A light edge
/// goes round it, because dark hair and outlines are clear on the lens and would leave no shape.
enum CharacterLensStill {
    static let canvas = CGSize(width: HUDAnswerThumbnail.stripWidth, height: 144)
    /// The light edge's width, in pixels.
    static let edge: CGFloat = 4

    static func contentKey(_ sticker: CharacterSticker) -> String { "oj.character:\(sticker.id.uuidString)" }

    static func picture(_ image: UIImage, of sticker: CharacterSticker) -> HUDPicture {
        HUDPicture(image: image, pixelSize: canvas, contentKey: contentKey(sticker), placement: .aboveTitle)
    }

    /// Where a sticker of `size` goes: as large as fits with room for its edge, at the left. A photo
    /// with its background is round, so it takes the whole square and is cropped to it.
    static func frame(for size: CGSize, seeThrough: Bool) -> CGRect? {
        guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite else { return nil }
        let room = CGRect(origin: .zero, size: canvas).insetBy(dx: edge, dy: edge)
        guard seeThrough else { return CGRect(x: room.minX, y: room.minY, width: room.height, height: room.height) }
        let scale = min(room.width / size.width, room.height / size.height)
        let fitted = CGSize(width: size.width * scale, height: size.height * scale)
        return CGRect(x: room.minX, y: room.midY - fitted.height / 2, width: fitted.width, height: fitted.height)
    }

    static func draw(_ sticker: UIImage, seeThrough: Bool) -> UIImage? {
        guard let frame = frame(for: sticker.size, seeThrough: seeThrough) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: canvas, format: format).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(origin: .zero, size: canvas))
            if seeThrough {
                let shape = silhouette(of: sticker, size: frame.size)
                for step in 0..<24 {
                    let angle = CGFloat(step) / 24 * 2 * .pi
                    shape.draw(in: frame.offsetBy(dx: cos(angle) * edge, dy: sin(angle) * edge))
                }
                // Black under the sticker, so its own soft or see-through parts stay clear.
                silhouette(of: sticker, size: frame.size, color: .black).draw(in: frame)
                sticker.draw(in: frame)
            } else {
                UIColor.white.setFill()
                UIBezierPath(ovalIn: frame.insetBy(dx: -edge, dy: -edge)).fill()
                UIBezierPath(ovalIn: frame).addClip()
                let scale = max(frame.width / sticker.size.width, frame.height / sticker.size.height)
                let size = CGSize(width: sticker.size.width * scale, height: sticker.size.height * scale)
                sticker.draw(in: CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2,
                                        width: size.width, height: size.height))
            }
        }
    }

    private static func silhouette(of sticker: UIImage, size: CGSize, color: UIColor = .white) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let all = CGRect(origin: .zero, size: size)
            sticker.draw(in: all)
            color.setFill()
            context.fill(all, blendMode: .sourceIn)
        }
    }
}
