import Foundation
import SwiftSignalKit

/// AlkuGram: the real on-chain owner of a gift NFT. For some gifts on TON (seen on hosted ones) Telegram sends the
/// NFT's own address as `owner_address`, so the Owner row points at the gift itself; the owner is then read from
/// tonapi.io (`/v2/nfts/{address}`), the source AlkuGram's wallet already uses.
public enum AlkuGramNftOwner {
    /// "workchain:hash" of a user-friendly (base64url, 36 bytes) or raw TON address, for comparing two spellings.
    public static func raw(_ address: String) -> String? {
        let trimmed = address.trimmingCharacters(in: .whitespaces)
        if trimmed.contains(":") {
            let parts = trimmed.split(separator: ":")
            guard parts.count == 2 else { return nil }
            return "\(parts[0]):\(parts[1].lowercased())"
        }
        var base64 = trimmed.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64 += "=" }
        guard let data = Data(base64Encoded: base64), data.count == 36 else { return nil }
        let bytes = [UInt8](data)
        let workchain = Int8(bitPattern: bytes[1])
        let hash = bytes[2 ..< 34].map { String(format: "%02x", $0) }.joined()
        return "\(workchain):\(hash)"
    }

    public static func isSame(_ lhs: String, _ rhs: String) -> Bool {
        guard let a = raw(lhs), let b = raw(rhs) else { return lhs == rhs }
        return a == b
    }

    /// The user-friendly, non-bounceable form (UQ…) of a raw "workchain:hash" address, as wallets show it.
    public static func friendly(raw: String) -> String? {
        let parts = raw.split(separator: ":")
        guard parts.count == 2, let workchain = Int8(parts[0]), parts[1].count == 64 else { return nil }
        var bytes: [UInt8] = [0x51, UInt8(bitPattern: workchain)]
        var hex = Substring(parts[1])
        while !hex.isEmpty {
            guard let byte = UInt8(hex.prefix(2), radix: 16) else { return nil }
            bytes.append(byte)
            hex = hex.dropFirst(2)
        }
        var crc: UInt16 = 0
        for byte in bytes {
            crc ^= UInt16(byte) << 8
            for _ in 0 ..< 8 {
                crc = (crc & 0x8000) != 0 ? (crc << 1) ^ 0x1021 : crc << 1
            }
        }
        bytes.append(UInt8(crc >> 8))
        bytes.append(UInt8(crc & 0xff))
        return Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
    }

    /// The owner of the NFT at `nftAddress`, user-friendly; nil when tonapi doesn't answer.
    public static func owner(nftAddress: String) -> Signal<String?, NoError> {
        return Signal { subscriber in
            guard let escaped = nftAddress.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                  let url = URL(string: "https://tonapi.io/v2/nfts/\(escaped)") else {
                subscriber.putNext(nil)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            var request = URLRequest(url: url, timeoutInterval: 15)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let task = URLSession.shared.dataTask(with: request) { data, _, _ in
                var result: String?
                if let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let owner = json["owner"] as? [String: Any], let raw = owner["address"] as? String {
                    result = friendly(raw: raw) ?? raw
                }
                subscriber.putNext(result)
                subscriber.putCompletion()
            }
            task.resume()
            return ActionDisposable { task.cancel() }
        }
    }
}
