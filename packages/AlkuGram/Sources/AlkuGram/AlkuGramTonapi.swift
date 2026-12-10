import Foundation
import SwiftSignalKit

/// AlkuGram: the wallet's tokens and NFT transfers from tonapi.io (as on iOS: the Assets tab and the NFT history that
/// Telegram's own wallet history leaves out).
public struct AlkuGramJetton: Equatable {
    public let address: String
    public let symbol: String
    public let name: String
    public let amount: Double
    public let usdValue: Double?
    public let imageUrl: String?

    public var amountText: String {
        return AlkuGramTonapi.formatAmount(self.amount)
    }
}

public struct AlkuGramNftTransfer: Equatable {
    public let transactionHash: String
    public let timestamp: Int32
    public let incoming: Bool
    /// User-friendly form of the other side.
    public let counterparty: String
    public let counterpartyName: String?
    public let nftName: String
    public let collectionName: String
    public let nftAddress: String
}

public enum AlkuGramTonapi {
    private static func get(_ path: String, completion: @escaping ([String: Any]?) -> Void) -> URLSessionDataTask? {
        guard let url = URL(string: "https://tonapi.io/v2" + path) else {
            completion(nil)
            return nil
        }
        let task = URLSession.shared.dataTask(with: url, completionHandler: { data, _, _ in
            completion(data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        })
        task.resume()
        return task
    }

    private static func escaped(_ address: String) -> String {
        return address.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? address
    }

    /// Token balances other than GRAM, most valuable first; scam-listed tokens and zero balances left out.
    public static func jettons(address: String) -> Signal<[AlkuGramJetton], NoError> {
        return Signal { subscriber in
            let task = get("/accounts/\(escaped(address))/jettons?currencies=usd") { json in
                var result: [AlkuGramJetton] = []
                for item in json?["balances"] as? [[String: Any]] ?? [] {
                    guard let jetton = item["jetton"] as? [String: Any], let rawBalance = item["balance"] as? String else { continue }
                    if (jetton["verification"] as? String) == "blacklist" { continue }
                    let decimals = (jetton["decimals"] as? NSNumber)?.intValue ?? 9
                    let amount = (Double(rawBalance) ?? 0.0) / pow(10.0, Double(decimals))
                    guard amount > 0.0 else { continue }
                    var usdValue: Double?
                    if let price = item["price"] as? [String: Any], let prices = price["prices"] as? [String: Any], let usd = (prices["USD"] as? NSNumber)?.doubleValue {
                        usdValue = usd * amount
                    }
                    result.append(AlkuGramJetton(address: jetton["address"] as? String ?? "", symbol: jetton["symbol"] as? String ?? "?",
                                                 name: jetton["name"] as? String ?? "", amount: amount, usdValue: usdValue, imageUrl: jetton["image"] as? String))
                }
                result.sort { ($0.usdValue ?? 0.0) > ($1.usdValue ?? 0.0) }
                subscriber.putNext(result)
                subscriber.putCompletion()
            }
            return ActionDisposable { task?.cancel() }
        }
    }

    /// The wallet's NFT transfers, newest first (mints show the collection as the sender).
    public static func nftHistory(address: String) -> Signal<[AlkuGramNftTransfer], NoError> {
        return Signal { subscriber in
            let own = AlkuGramNftOwner.raw(address)?.lowercased()
            let task = get("/accounts/\(escaped(address))/nfts/history?limit=100") { json in
                var result: [AlkuGramNftTransfer] = []
                for operation in json?["operations"] as? [[String: Any]] ?? [] {
                    guard let hash = operation["transaction_hash"] as? String, let item = operation["item"] as? [String: Any] else { continue }
                    let metadata = item["metadata"] as? [String: Any]
                    let collection = item["collection"] as? [String: Any]
                    let name = metadata?["name"] as? String ?? "NFT"
                    let collectionName = collection?["name"] as? String ?? ""
                    let source = operation["source"] as? [String: Any]
                    let destination = operation["destination"] as? [String: Any]
                    let sourceAddress = (source?["address"] as? String)?.lowercased()
                    let destinationAddress = (destination?["address"] as? String)?.lowercased()
                    let incoming: Bool
                    let counterparty: [String: Any]?
                    if destinationAddress == own, sourceAddress != own {
                        incoming = true
                        counterparty = source
                    } else if sourceAddress == own, destinationAddress != nil {
                        incoming = false
                        counterparty = destination
                    } else {
                        continue
                    }
                    let rawCounterparty = (counterparty?["address"] as? String) ?? (collection?["address"] as? String) ?? ""
                    var counterpartyName = counterparty?["name"] as? String
                    if counterparty == nil, !collectionName.isEmpty {
                        counterpartyName = collectionName
                    }
                    result.append(AlkuGramNftTransfer(
                        transactionHash: hash,
                        timestamp: Int32(clamping: (operation["utime"] as? NSNumber)?.int64Value ?? 0),
                        incoming: incoming,
                        counterparty: AlkuGramNftOwner.friendly(raw: rawCounterparty) ?? rawCounterparty,
                        counterpartyName: counterpartyName,
                        nftName: name,
                        collectionName: collectionName,
                        nftAddress: item["address"] as? String ?? ""
                    ))
                }
                subscriber.putNext(result)
                subscriber.putCompletion()
            }
            return ActionDisposable { task?.cancel() }
        }
    }

    /// Up to 5 significant digits, like the GRAM amounts.
    public static func formatAmount(_ value: Double) -> String {
        let integerDigits = value >= 1.0 ? Int(log10(value)) + 1 : 0
        var decimals = max(0, 5 - integerDigits)
        if value > 0.0 && value < 1.0 {
            decimals = min(9, Int(-floor(log10(value))) - 1 + 5)
        }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = decimals
        formatter.groupingSeparator = " "
        formatter.decimalSeparator = "."
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    public static func shortAddress(_ address: String) -> String {
        return address.count > 12 ? "\(address.prefix(6))…\(address.suffix(6))" : address
    }
}
