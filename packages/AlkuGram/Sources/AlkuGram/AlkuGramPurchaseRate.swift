import Foundation

/// AlkuGram: the coin's (TON, now GRAM) price in USDT at the hour of a purchase, from KuCoin's public candles (its history
/// reaches back to 2022, unlike the free price APIs). Telegram's dollar figure for a collectible is the coin amount at
/// today's rate; this is the rate of the day it was bought. Kept in memory per hour, so a screen that rebuilds asks once.
public enum AlkuGramPurchaseRate {
    private static let lock = NSLock()
    private static var cache: [Int: Double] = [:]

    /// The rate already loaded for this hour, if any.
    public static func cached(timestamp: Int32) -> Double? {
        let start = Int(timestamp) - Int(timestamp) % 3600
        lock.lock()
        defer { lock.unlock() }
        return cache[start]
    }

    /// The opening price of the hour of `timestamp`, delivered on the main queue; nil when there is none.
    @discardableResult
    public static func load(timestamp: Int32, completion: @escaping (Double?) -> Void) -> URLSessionDataTask? {
        let start = Int(timestamp) - Int(timestamp) % 3600
        if let rate = cached(timestamp: timestamp) {
            DispatchQueue.main.async {
                completion(rate)
            }
            return nil
        }
        guard let url = URL(string: "https://api.kucoin.com/api/v1/market/candles?type=1hour&symbol=GRAM-USDT&startAt=\(start)&endAt=\(start + 3600)") else {
            completion(nil)
            return nil
        }
        let task = URLSession.shared.dataTask(with: url, completionHandler: { data, _, _ in
            var rate: Double?
            if let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let candles = json["data"] as? [[String]] {
                // Newest first: [time, open, close, high, low, volume, turnover].
                let candle = candles.first(where: { Int($0.first ?? "") == start }) ?? candles.last
                if let candle, candle.count > 1, let open = Double(candle[1]), open > 0.0 {
                    rate = open
                }
            }
            if let rate {
                lock.lock()
                cache[start] = rate
                lock.unlock()
            }
            DispatchQueue.main.async {
                completion(rate)
            }
        })
        task.resume()
        return task
    }
}
