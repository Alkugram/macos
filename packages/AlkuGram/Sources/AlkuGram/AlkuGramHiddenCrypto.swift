import Foundation
import CryptoKit

/// AlkuGram hidden messages (the same format as iOS and Android, copied from the iOS module): a real text, encrypted for chosen devices, carried invisibly after an ordinary-looking
/// "cover" text. Any other client shows the cover; AlkuGram with one of the recipient keys shows the real text.
///
/// Carrier: every payload byte is one Unicode variation selector, which no client draws. Bytes 0–15 are
/// U+FE00–U+FE0F, bytes 16–255 are U+E0100–U+E01EF. The run is appended to the cover.
///
/// Payload (version 1), all of it before `nonce` is the AEAD's associated data:
///
///     magic 0xA1 0x6B | version 0x01 | flags | ephemeral X25519 public key (32) | recipient count n (1)
///     n × [ key id (4) = SHA-256(recipient public key)[0..<4] | wrapped content key (32) ]
///     nonce (12) | ChaCha20-Poly1305 ciphertext + tag (16) of the body
///
/// Wrapped key = content key XOR HKDF-SHA256(X25519(ephemeral, recipient), salt: ephemeral ‖ recipient,
/// info: "alkugram-hidden-v1 wrap"). The body is `kind (1) | content`; kind 1 is UTF-8 text. Flag bit 0: the body
/// after `kind` is zlib-deflated.
///
/// There is no lookup on receipt: a recipient needs only its own private key. The sender is the Telegram author of
/// the message that carries the payload.
@available(macOS 10.15, *)
public enum AlkuGramHiddenCrypto {
    public static let magic: [UInt8] = [0xA1, 0x6B]
    public static let version: UInt8 = 1
    public static let maxRecipients = 32

    public enum SealError: Error {
        case noRecipients
        case tooManyRecipients
        case badRecipientKey
        case encryptionFailed
    }

    // MARK: Carrier

    public static func invisibleString(_ bytes: [UInt8]) -> String {
        var scalars = String.UnicodeScalarView()
        for byte in bytes {
            let value: UInt32 = byte < 16 ? 0xFE00 + UInt32(byte) : 0xE0100 + UInt32(byte) - 16
            scalars.append(Unicode.Scalar(value)!)
        }
        return String(scalars)
    }

    private static func byte(of scalar: Unicode.Scalar) -> UInt8? {
        let value = scalar.value
        if value >= 0xFE00 && value <= 0xFE0F {
            return UInt8(value - 0xFE00)
        }
        if value >= 0xE0100 && value <= 0xE01EF {
            return UInt8(value - 0xE0100 + 16)
        }
        return nil
    }

    /// Splits a message text into its visible cover and the payload hidden at its end, when there is one. The
    /// cover's own variation selectors (an emoji's U+FE0F) are left in it: the payload starts at the magic.
    public static func split(_ text: String) -> (cover: String, payload: [UInt8])? {
        let scalars = Array(text.unicodeScalars)
        var start = scalars.count
        while start > 0, byte(of: scalars[start - 1]) != nil {
            start -= 1
        }
        if scalars.count - start < 2 + 2 + 32 + 1 + 12 + 16 {
            return nil
        }
        let bytes = scalars[start...].map { byte(of: $0)! }
        for offset in 0 ..< bytes.count - 1 where bytes[offset] == magic[0] && bytes[offset + 1] == magic[1] {
            var cover = String.UnicodeScalarView()
            cover.append(contentsOf: scalars[0 ..< start + offset])
            return (String(cover), Array(bytes[offset...]))
        }
        return nil
    }

    /// Whether the text carries a hidden payload at all, whoever it is for.
    public static func containsPayload(_ text: String) -> Bool {
        return split(text) != nil
    }

    /// The text with any trailing payload removed, for copying or quoting.
    public static func coverOnly(_ text: String) -> String {
        return split(text)?.cover ?? text
    }

    // MARK: Keys

    public static func keyId(_ publicKey: Data) -> Data {
        return Data(SHA256.hash(data: publicKey).prefix(4))
    }

    private static func wrappingKey(shared: SharedSecret, ephemeral: Data, recipient: Data) -> Data {
        let key = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: ephemeral + recipient, sharedInfo: Data("alkugram-hidden-v1 wrap".utf8), outputByteCount: 32)
        return key.withUnsafeBytes { Data($0) }
    }

    // MARK: Seal and open

    /// Encrypts `text` for the given recipient public keys (raw 32-byte X25519 keys; duplicates are dropped) and
    /// returns the payload bytes.
    public static func seal(text: String, recipients: [Data]) throws -> [UInt8] {
        var unique: [Data] = []
        for key in recipients where !unique.contains(key) {
            unique.append(key)
        }
        if unique.isEmpty {
            throw SealError.noRecipients
        }
        if unique.count > maxRecipients {
            throw SealError.tooManyRecipients
        }
        let ephemeral = Curve25519.KeyAgreement.PrivateKey()
        let ephemeralPublic = ephemeral.publicKey.rawRepresentation
        let contentKey = SymmetricKey(size: .bits256)
        let contentKeyBytes = contentKey.withUnsafeBytes { Data($0) }

        var flags: UInt8 = 0
        var content = Data(text.utf8)
        if content.count > 64, let compressed = try? (content as NSData).compressed(using: .zlib) as Data, compressed.count < content.count {
            content = compressed
            flags |= 1
        }

        var header = Data(magic)
        header.append(version)
        header.append(flags)
        header.append(ephemeralPublic)
        header.append(UInt8(unique.count))
        for recipient in unique {
            guard let publicKey = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: recipient) else {
                throw SealError.badRecipientKey
            }
            guard let shared = try? ephemeral.sharedSecretFromKeyAgreement(with: publicKey) else {
                throw SealError.badRecipientKey
            }
            let wrapping = wrappingKey(shared: shared, ephemeral: ephemeralPublic, recipient: recipient)
            header.append(keyId(recipient))
            header.append(Data(zip(contentKeyBytes, wrapping).map { $0 ^ $1 }))
        }

        var body = Data([1])
        body.append(content)
        guard let box = try? ChaChaPoly.seal(body, using: contentKey, authenticating: header) else {
            throw SealError.encryptionFailed
        }
        return Array(header) + Array(box.combined)
    }

    /// Decrypts a payload with whichever of `privateKeys` it was sealed for. Nil when it is for none of them, or
    /// was altered.
    public static func open(payload: [UInt8], privateKeys: [Curve25519.KeyAgreement.PrivateKey]) -> String? {
        let data = Data(payload)
        let fixed = 2 + 1 + 1 + 32 + 1
        guard data.count >= fixed + 12 + 16, Array(data.prefix(2)) == magic, data[data.startIndex + 2] == version else {
            return nil
        }
        let flags = data[data.startIndex + 3]
        let ephemeralPublic = data.subdata(in: 4 ..< 36)
        let count = Int(data[data.startIndex + 36])
        let headerLength = fixed + count * 36
        guard count > 0, data.count >= headerLength + 12 + 16, let ephemeral = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: ephemeralPublic) else {
            return nil
        }
        let header = data.subdata(in: 0 ..< headerLength)
        guard let box = try? ChaChaPoly.SealedBox(combined: data.subdata(in: headerLength ..< data.count)) else {
            return nil
        }
        for privateKey in privateKeys {
            let publicKey = privateKey.publicKey.rawRepresentation
            let id = keyId(publicKey)
            for index in 0 ..< count {
                let entry = fixed + index * 36
                guard data.subdata(in: entry ..< entry + 4) == id else {
                    continue
                }
                guard let shared = try? privateKey.sharedSecretFromKeyAgreement(with: ephemeral) else {
                    continue
                }
                let wrapping = wrappingKey(shared: shared, ephemeral: ephemeralPublic, recipient: publicKey)
                let wrapped = data.subdata(in: entry + 4 ..< entry + 36)
                let contentKey = SymmetricKey(data: Data(zip(wrapped, wrapping).map { $0 ^ $1 }))
                guard let body = try? ChaChaPoly.open(box, using: contentKey, authenticating: header), let kind = body.first, kind == 1 else {
                    continue
                }
                var content = body.dropFirst()
                if flags & 1 != 0 {
                    guard let decompressed = try? (Data(content) as NSData).decompressed(using: .zlib) as Data else {
                        return nil
                    }
                    content = decompressed[...]
                }
                return String(data: Data(content), encoding: .utf8)
            }
        }
        return nil
    }

    /// The message text to send: the cover with the sealed payload after it.
    public static func compose(cover: String, hiddenText: String, recipients: [Data]) throws -> String {
        return cover + invisibleString(try seal(text: hiddenText, recipients: recipients))
    }

    /// Opens a whole message text. Returns the cover and the hidden text when this device can read it.
    public static func reveal(_ text: String, privateKeys: [Curve25519.KeyAgreement.PrivateKey]) -> (cover: String, hidden: String)? {
        guard let (cover, payload) = split(text), let hidden = open(payload: payload, privateKeys: privateKeys) else {
            return nil
        }
        return (cover, hidden)
    }

    /// The UTF-16 length a message would take, to stay inside Telegram's limit.
    public static func composedLength(cover: String, hiddenText: String, recipientCount: Int) -> Int {
        var content = Data(hiddenText.utf8)
        if content.count > 64, let compressed = try? (content as NSData).compressed(using: .zlib) as Data, compressed.count < content.count {
            content = compressed
        }
        let bytes = 2 + 1 + 1 + 32 + 1 + recipientCount * 36 + 12 + 1 + content.count + 16
        // Almost every byte takes the two-unit range; 16 of 256 values take one unit.
        return (cover as NSString).length + bytes * 2
    }

    // MARK: Verification

    private static let fingerprintEmoji: [String] = [
        "😀", "😎", "🤖", "👻", "🐶", "🐱", "🦊", "🐼", "🐸", "🐵", "🦁", "🐯", "🐨", "🐷", "🐙", "🦄",
        "🐝", "🦋", "🐢", "🐬", "🐳", "🦀", "🌵", "🌲", "🌻", "🌹", "🍀", "🍁", "🍄", "🌈", "⭐", "🌙",
        "☀️", "⚡", "🔥", "❄️", "🌊", "🍎", "🍋", "🍉", "🍇", "🍓", "🍒", "🍕", "🍔", "🍩", "🍪", "🎂",
        "⚽", "🏀", "🎾", "🎲", "🎯", "🎸", "🎺", "🎧", "📷", "💡", "🔑", "🔔", "🎁", "🚀", "⛵", "🚲"
    ]

    /// Four emoji derived from both sides' keys. Two people see the same four only when nobody substituted a key.
    public static func fingerprint(_ first: [Data], _ second: [Data]) -> [String] {
        let a = first.sorted { $0.lexicographicallyPrecedes($1) }.reduce(Data(), +)
        let b = second.sorted { $0.lexicographicallyPrecedes($1) }.reduce(Data(), +)
        let pair = a.lexicographicallyPrecedes(b) ? a + b : b + a
        let digest = Array(SHA256.hash(data: Data("alkugram-hidden-v1 fingerprint".utf8) + pair))
        return (0 ..< 4).map { fingerprintEmoji[Int(digest[$0]) % fingerprintEmoji.count] }
    }
}
