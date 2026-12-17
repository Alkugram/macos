import Foundation

/// AlkuGram: the colours of a collectible username's card, picked by the username the way Telegram for Android does:
/// Java's `String.hashCode` of the lowercased name, modulo 19 gift backdrops. Same table as iOS
/// (CollectibleItemInfoScreen/UsernameCardHeaderComponent.swift).
public struct AlkuGramUsernameCardPalette: Equatable {
    public let center: UInt32
    public let edge: UInt32
    public let pattern: UInt32
    public let text: UInt32

    private static let all: [AlkuGramUsernameCardPalette] = [
        .init(center: 0xc2af64, edge: 0x887e45, pattern: 0x594c04, text: 0xf5ebbc), // Light Olive
        .init(center: 0xdab345, edge: 0xb1802a, pattern: 0x7a3100, text: 0xffedc7), // Amber
        .init(center: 0x95b457, edge: 0x3d9755, pattern: 0x046b06, text: 0xc2efbe), // Malachite
        .init(center: 0x78c585, edge: 0x42a171, pattern: 0x006532, text: 0xb9f9d9), // Emerald
        .init(center: 0x5abea6, edge: 0x3d95ba, pattern: 0x02648d, text: 0xb6efff), // Pacific Cyan
        .init(center: 0x6c9edd, edge: 0x5c6ec9, pattern: 0x1239a2, text: 0xd3e1ff), // Navy Blue
        .init(center: 0xa980f3, edge: 0x5b62d8, pattern: 0x3722ab, text: 0xd8d8ff), // Electric Indigo
        .init(center: 0xca70c6, edge: 0x9662d4, pattern: 0x620fb4, text: 0xebceff), // Electric Purple
        .init(center: 0xe36692, edge: 0xc9497c, pattern: 0x750230, text: 0xffd6e6), // Mexican Pink
        .init(center: 0xf05f4f, edge: 0xc43949, pattern: 0x690009, text: 0xffb7a6), // Fire Engine
        .init(center: 0xa35e66, edge: 0x6d414a, pattern: 0x340307, text: 0xe7bcc0), // Burgundy
        .init(center: 0xda896b, edge: 0xc4654f, pattern: 0x891200, text: 0xffd9d2), // Coral Red
        .init(center: 0x97a2ac, edge: 0x63727c, pattern: 0x334552, text: 0xdfe4e8), // Steel Grey
        .init(center: 0x6ba97c, edge: 0x3e7970, pattern: 0x0b4833, text: 0xd8f5e5), // Pine Green
        .init(center: 0xa46e58, edge: 0x74443b, pattern: 0x3e0a02, text: 0xe4b6ac), // Chocolate
        .init(center: 0x363738, edge: 0x0e0f0f, pattern: 0x6c6868, text: 0x8c8f91), // Black
        .init(center: 0x537991, edge: 0x416479, pattern: 0x031b29, text: 0xc2dcee), // Indigo Dye
        .init(center: 0x7596f9, edge: 0x6862e4, pattern: 0x2828bc, text: 0xcfddff), // Neon Blue
        .init(center: 0x9d74c1, edge: 0x794da0, pattern: 0x3e0a6b, text: 0xe0bdfe) // Grape
    ]

    public static func palette(username: String) -> AlkuGramUsernameCardPalette {
        var hash: Int32 = 0
        for unit in username.lowercased().utf16 {
            hash = hash &* 31 &+ Int32(unit)
        }
        let count = Int32(all.count)
        return all[Int((hash % count + count) % count)]
    }

    /// "#RRGGBB" for Loom.
    public static func hex(_ value: UInt32) -> String {
        return String(format: "#%06X", value & 0xFFFFFF)
    }
}
