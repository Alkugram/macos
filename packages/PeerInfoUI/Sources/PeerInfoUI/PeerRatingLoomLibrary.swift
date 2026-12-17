import Cocoa
import TGUIKit
import TelegramCore
import TelegramTheme
import LoomCore
import LoomUI
import AlkuGram


enum PeerRatingLoomLibrary {
    static let barWidth: CGFloat = 300

    static func state(peer: EnginePeer, own: Bool, rating: TelegramStarRating, pendingRating: TelegramStarPendingRating?,
                      badgeInk: NSColor, badgeText: LoomHostText, badgeArt: PeerRatingBadgeArt) -> Value {
        let formattedStars = rating.stars.prettyNumber
        let formattedNextLevelStars = rating.nextLevelStars.map { $0.prettyNumber }
        return .record([
            "own": .bool(own),
            "peer": peerRecord(peer),
            "level": .int(Int(rating.level)),
            "stars": .int(Int(rating.stars)),
            "nextLevelStars": rating.nextLevelStars.map { .int(Int($0)) } ?? .null,
            "pendingStars": pendingRating.map { .int(Int($0.rating.stars)) } ?? .null,
            "alkuDetails": .string(alkuGramRatingDetails(rating: rating, pendingRating: pendingRating)),
            "formattedStars": .string(formattedStars),
            "formattedNextLevelStars": formattedNextLevelStars.map { .string($0) } ?? .null,
            "badge": badge(rating: rating, own: own, formattedStars: formattedStars, formattedNextLevelStars: formattedNextLevelStars,
                           badgeInk: badgeInk, badgeText: badgeText, badgeArt: badgeArt),
        ])
    }

    private static func peerRecord(_ peer: EnginePeer) -> Value {
        let title: String?
        switch peer {
        case let .user(user):
            return .record([
                "user": .bool(true),
                "anonymous": .bool(user.id.isAnonymousSavedMessages),
                "firstName": user.firstName.map { .string($0) } ?? .null,
                "lastName": user.lastName.map { .string($0) } ?? .null,
                "phone": user.phone.map { .string($0) } ?? .null,
            ])
        case let .legacyGroup(group):
            title = group.title
        case let .channel(channel):
            title = channel.title
        case let .community(community):
            title = community.title
        case .secretChat:
            title = nil
        }
        return .record(["title": title.map { .string($0) } ?? .null])
    }

    private static func badge(rating: TelegramStarRating, own: Bool, formattedStars: String, formattedNextLevelStars: String?,
                              badgeInk: NSColor, badgeText: LoomHostText, badgeArt: PeerRatingBadgeArt) -> Value {
        var progress: CGFloat
        if rating.stars < 0 {
            progress = 0.5
        } else if let nextLevelStars = rating.nextLevelStars {
            progress = CGFloat(rating.stars - rating.currentLevelStars) / CGFloat(nextLevelStars - rating.currentLevelStars)
        } else {
            progress = 1.0
        }
        progress = max(0, progress)

        let attr = NSMutableAttributedString()
        if rating.stars > 0 || own {
            attr.append(string: formattedStars, color: badgeInk, font: .medium(16))
        }
        if let formattedNextLevelStars {
            attr.append(string: " / " + formattedNextLevelStars, color: badgeInk.withAlphaComponent(0.6), font: .normal(14))
        }
        let textLayout = TextSystem.shapeAttributedText(attr, maxWidth: .greatestFiniteMagnitude, alignment: .natural, lineLimit: 1)
        let text: Value
        if let textLayout {
            let generation = badgeText.register("rating", textLayout.withFixedColors())
            text = .record([
                "spans": LoomHostText.spans(id: "rating", generation: generation, text: attr.string),
                "width": .double(Double(textLayout.size.width)),
                "height": .double(Double(textLayout.size.height)),
            ])
        } else {
            badgeText.unregister("rating")
            text = .null
        }
        let crown = TelegramThemeHooks.shared.image(rating.stars >= 0 ? .iconRatingCrown : .iconRatingAlert)
        let badgeWidth = crown.size.width + (textLayout?.size.width ?? 0) + 2 + 30

        let fillX = 20 + floorToScreenPixels(progress * barWidth)
        let badgeX = max(20, min(20 + barWidth - badgeWidth, floorToScreenPixels(fillX - badgeWidth / 2)))

        badgeArt.update(crown: crown, ink: badgeInk, red: rating.stars <= 0, tailOffset: fillX - badgeX)
        return .record([
            "progress": .double(Double(progress)),
            "caption": text,
            "crownWidth": .double(Double(crown.size.width)),
            "x": .double(Double(badgeX)),
            "width": .double(Double(badgeWidth)),
        ])
    }

    static func makeImages() -> LoomImageSource {
        let icons = LoomImagePipeline()
        for (name, icon) in [("peerRating:gift", TelegramThemeImage.iconChannelGift), ("peerRating:stars", .iconGiftStars), ("peerRating:refund", .iconStarRefund)] {
            icons.register(name) { _, _, _, update in
                update(TelegramThemeHooks.shared.image(icon).precomposed(theme.colors.accent), true)
                return nil
            }
        }
        return icons
    }

}

final class PeerRatingBadgeArt {
    private(set) var crown: CGImage?
    private(set) var crownSize: CGSize = .zero
    private(set) var crownScale: CGFloat = 1
    private(set) var red = false
    private(set) var tailOffset: CGFloat = 0

    func update(crown: NSImage, ink: NSColor, red: Bool, tailOffset: CGFloat) {
        let scale = System.backingScale
        self.crown = crown.precomposed(ink, scale: scale)
        crownSize = crown.size
        crownScale = scale
        self.red = red
        self.tailOffset = tailOffset
    }

    func makeLayer(_ element: Element) -> LoomHostedLayer? {
        guard element.style.image == "peerRating:badge" else { return nil }
        return PeerRatingBadgeLayer(art: self)
    }
}

private final class PeerRatingBadgeLayer: LoomHostedLayer {
    private static let height: CGFloat = 30
    private let container = SimpleLayer()
    private let foreground = SimpleGradientLayer()
    private let mask = SimpleLayer()
    private let body = SimpleShapeLayer()
    private let tail = SimpleShapeLayer()
    private let crown = SimpleLayer()
    private let art: PeerRatingBadgeArt

    var layer: CALayer { container }

    init(art: PeerRatingBadgeArt) {
        self.art = art
        foreground.startPoint = CGPoint(x: 0, y: 0.5)
        foreground.endPoint = CGPoint(x: 1, y: 0.2)
        foreground.mask = mask
        foreground.masksToBounds = false
        body.fillColor = NSColor.red.cgColor
        tail.fillColor = NSColor.red.cgColor
        mask.addSublayer(body)
        mask.addSublayer(tail)
        mask.transform = CATransform3DMakeScale(1, -1, 1)
        crown.contentsGravity = .center
        crown.masksToBounds = true
        container.addSublayer(foreground)
        container.addSublayer(crown)
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        let color = art.red ? "red" : "accent"
        let ink = theme.color(.token(color), default: color)
        foreground.frame = CGRect(origin: .zero, size: size)
        foreground.colors = [ink, ink]
        let height = Self.height
        let badgeSize = CGSize(width: size.width, height: height)
        mask.frame = CGRect(x: 0, y: (size.height - height) / 2, width: size.width, height: height)
        body.frame = CGRect(origin: .zero, size: badgeSize)
        body.path = generateRoundedRectWithTailPath(rectSize: badgeSize, tailPosition: nil)

        let tailWidth = min(size.width, height + 28)
        if tailWidth > 0 {
            let tailX = max(0, min(size.width - tailWidth, art.tailOffset - tailWidth / 2))
            let tailPosition = max(0, min(1, (art.tailOffset - tailX) / tailWidth))
            tail.frame = CGRect(x: tailX, y: 0, width: tailWidth, height: height)
            tail.path = generateRoundedRectWithTailPath(rectSize: tail.bounds.size, tailPosition: tailPosition)
        } else {
            tail.path = nil
        }
        crown.contents = art.crown
        crown.contentsScale = art.crownScale
        crown.frame = CGRect(origin: CGPoint(x: 15, y: 3), size: art.crownSize)
    }
}

/// AlkuGram: stars needed to reach each rating level (index = level). The API reports only the thresholds around the
/// current level, so the rest come from this table (the same as iOS's rating screen).
private let alkuGramLevelThresholds: [Int64] = [
    0, 1, 5_000, 12_000, 19_000, 27_000, 36_000, 46_000, 57_000, 68_000, 81_000,
    94_000, 107_000, 120_000, 133_000, 146_000, 160_000, 173_000, 186_000, 199_000, 212_000,
    225_000, 238_000, 251_000, 265_000, 278_000, 291_000, 304_000, 317_000, 330_000, 343_000,
    356_000, 370_000, 383_000, 396_000, 409_000, 422_000, 435_000, 448_000, 461_000, 475_000,
    488_000, 501_000, 514_000, 527_000, 540_000, 553_000, 566_000, 580_000, 593_000, 606_000,
    619_000, 632_000, 645_000, 658_000, 671_000, 685_000, 698_000, 711_000, 724_000, 737_000,
    750_000, 763_000, 776_000, 790_000, 803_000, 816_000, 829_000, 842_000, 855_000, 868_000,
    881_000, 894_000, 908_000, 921_000, 934_000, 947_000, 960_000, 973_000, 986_000, 1_000_000,
    1_400_000, 1_960_000, 2_744_000, 3_842_000, 5_379_000, 7_531_000, 10_543_000, 14_760_000, 20_664_000, 28_930_000,
    40_502_000, 56_703_000, 79_384_000, 111_138_949, 155_596_417, 217_837_627, 304_976_379, 426_972_112, 597_768_211, 836_885_652
]

private func alkuGramFormatStars(_ value: Int64) -> String {
    let formatter = NumberFormatter()
    formatter.numberStyle = .decimal
    formatter.groupingSeparator = "\u{2009}"
    return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
}

/// AlkuGram: rating details under the level bar: when pending points are credited (exact date and time left) and
/// what the rating becomes then, plus the next levels with the stars each one needs and how many are missing.
func alkuGramRatingDetails(rating: TelegramStarRating, pendingRating: TelegramStarPendingRating?) -> String {
    guard rating.level >= 0 else { return "" }
    var lines: [String] = []
    let now = Int32(Date().timeIntervalSince1970)
    if let pending = pendingRating, pending.timestamp > now, pending.rating.stars != rating.stars {
        let points = pending.rating.stars - rating.stars
        let formatter = DateFormatter()
        let english = alkuL("ru", "en") == "en"
        formatter.locale = Locale(identifier: english ? "en_US" : "ru_RU")
        formatter.dateFormat = english ? "MMMM d, yyyy, HH:mm" : "d MMMM yyyy, HH:mm"
        let left = Int(pending.timestamp - now)
        let date = formatter.string(from: Date(timeIntervalSince1970: Double(pending.timestamp)))
        lines.append(alkuL("**Отложенные очки: \(points > 0 ? "+" : "")\(alkuGramFormatStars(points))**", "**Pending points: \(points > 0 ? "+" : "")\(alkuGramFormatStars(points))**"))
        lines.append(alkuL("Засчитаются \(date) — через \(left / 86400) дн. \((left % 86400) / 3600) ч.", "Credited on \(date), in \(left / 86400) d \((left % 86400) / 3600) h"))
        lines.append(alkuL("После этого: \(alkuGramFormatStars(pending.rating.stars)) ⭐️, уровень \(pending.rating.level)", "Then: \(alkuGramFormatStars(pending.rating.stars)) ⭐️, level \(pending.rating.level)"))
    }
    var thresholds = alkuGramLevelThresholds
    let level = Int(rating.level)
    if level > 0, level < thresholds.count {
        thresholds[level] = rating.currentLevelStars
    }
    if let next = rating.nextLevelStars, level + 1 < thresholds.count {
        thresholds[level + 1] = next
    }
    let upcoming = (level + 1 ..< min(level + 6, thresholds.count)).map { ($0, thresholds[$0]) }
    if !upcoming.isEmpty {
        if !lines.isEmpty { lines.append("") }
        lines.append(alkuL("**Следующие уровни**", "**Next levels**"))
        for (value, stars) in upcoming {
            let missing = max(0, stars - rating.stars)
            lines.append(alkuL("Уровень \(value): \(alkuGramFormatStars(stars)) ⭐️ — не хватает \(alkuGramFormatStars(missing))", "Level \(value): \(alkuGramFormatStars(stars)) ⭐️, \(alkuGramFormatStars(missing)) to go"))
        }
    }
    return lines.joined(separator: "\n")
}
