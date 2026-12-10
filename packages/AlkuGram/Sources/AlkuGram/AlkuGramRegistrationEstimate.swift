import Foundation
// Ported from the iOS app (PeerInfoScreen/AlkuGramRegistrationEstimate.swift); Chinese and Arabic month names dropped.

/// AlkuGram: a rough registration month for a Telegram user ID, shown next to the ID in a profile.
///
/// Telegram does not publish registration dates. User IDs are handed out in ranges that the registration servers
/// reserve and use up over time, so the ID only brackets the date: the estimate is a linear interpolation between
/// ID → date pairs of accounts whose creation date is publicly known (the community dataset of
/// github.com/jobians/telegram-id-age, 235 pairs from 2013-08 to 2026-09), made non-decreasing by pool-adjacent-violators
/// smoothing because neighbouring ranges overlap. Expect about ±1–2 months for IDs since 2022 and ±3–4 months
/// before that (IDs 805M…1.97B have only two anchors); never present it as exact.
public enum AlkuGramRegistrationEstimate {
    /// (user ID, days since 1970-01-01), ascending in both.
    private static let bundledAnchors: [(Int64, Int)] = [
        (0, 15931), (2768409, 16010), (7679610, 16070), (11538514, 16102),
        (15835244, 16121), (23646077, 16127), (38015510, 16130), (44634663, 16196),
        (46145305, 16205), (54845238, 16333), (63263518, 16370), (101260938, 16500),
        (101323197, 16507), (103204956, 16586), (110306839, 16600), (117335818, 16647),
        (124872445, 16664), (127929227, 16697), (133909606, 16715), (143445125, 16770),
        (152663903, 16792), (171295414, 16869), (181783990, 16901), (222021233, 16960),
        (225034354, 16970), (278941742, 17054), (285253072, 17092), (294851037, 17124),
        (297621225, 17151), (328594461, 17194), (337808429, 17218), (341546272, 17219),
        (352940995, 17221), (369669043, 17256), (400169472, 17378), (805158066, 18092),
        (1974255900, 18912), (5027173742, 18969), (5045293264, 19005), (5058656440, 19049),
        (5115611150, 19050), (5146957707, 19051), (5176979299, 19064), (5265465317, 19079),
        (5308260177, 19107), (5382328014, 19163), (5434011049, 19172), (5471161531, 19195),
        (5531055155, 19216), (5579299366, 19264), (5601951167, 19267), (5694304508, 19274),
        (5760910699, 19336), (5830579892, 19382), (5924114443, 19408), (6138563483, 19477),
        (6326011828, 19545), (6480882841, 19664), (6540611294, 19722), (6709035645, 19744),
        (6854829938, 19754), (6912423865, 19764), (7002435197, 19819), (7089384263, 19886),
        (7233152998, 19904), (7248991615, 19922), (7282395752, 19949), (7368140649, 19976),
        (7454492493, 19998), (7701002272, 20097), (7827228080, 20121), (7864120329, 20252),
        (8045693322, 20280), (8200159552, 20343), (8223980896, 20344), (8336577383, 20388),
        (8429898446, 20420), (8487527062, 20434), (8555016753, 20464), (8581974293, 20470),
        (8625334644, 20579), (8688956126, 20593), (8947299430, 20660), (8976922282, 20701),
    ]

    /// Months collected from AlkuGram users (collected by the iOS app; none on macOS yet): (ID, day, samples),
    /// refreshed from the AlkuGram service. Shared through UserDefaults because the collector lives in another module.
    static let communityAnchorsKey = "alkugram.regdates.anchors"
    static let communityAnchorsStampKey = "alkugram.regdates.anchorsStamp"

    private static let lock = NSLock()
    private static var cachedStamp: Double = -1.0
    private static var cachedAnchors: [(Int64, Int)] = []

    /// The bundled anchors merged with the collected ones (weighted by their sample count), deduplicated by ID and made
    /// non-decreasing with weighted pool-adjacent-violators.
    private static var anchors: [(Int64, Int)] {
        self.lock.lock()
        defer { self.lock.unlock() }
        let stamp = UserDefaults.standard.double(forKey: self.communityAnchorsStampKey)
        if stamp == self.cachedStamp, !self.cachedAnchors.isEmpty {
            return self.cachedAnchors
        }
        var points: [(id: Int64, day: Double, weight: Double)] = self.bundledAnchors.map { ($0.0, Double($0.1), 1.0) }
        if let stored = UserDefaults.standard.array(forKey: self.communityAnchorsKey) as? [[NSNumber]] {
            for item in stored where item.count >= 3 {
                let id = item[0].int64Value
                let day = item[1].doubleValue
                let weight = min(30.0, max(1.0, item[2].doubleValue))
                if id > 0 && day > 15000 && day < 40000 {
                    points.append((id, day, weight))
                }
            }
        }
        points.sort(by: { $0.id < $1.id })
        // Merge equal IDs, so interpolation never divides by zero.
        var merged: [(id: Int64, day: Double, weight: Double)] = []
        for point in points {
            if let last = merged.last, last.id == point.id {
                let weight = last.weight + point.weight
                merged[merged.count - 1] = (last.id, (last.day * last.weight + point.day * point.weight) / weight, weight)
            } else {
                merged.append(point)
            }
        }
        // Weighted PAV on the days.
        var blocks: [(day: Double, weight: Double, count: Int)] = []
        for point in merged {
            blocks.append((point.day, point.weight, 1))
            while blocks.count >= 2, blocks[blocks.count - 2].day > blocks[blocks.count - 1].day {
                let b = blocks.removeLast()
                let a = blocks.removeLast()
                let weight = a.weight + b.weight
                blocks.append(((a.day * a.weight + b.day * b.weight) / weight, weight, a.count + b.count))
            }
        }
        var result: [(Int64, Int)] = []
        var index = 0
        for block in blocks {
            for _ in 0 ..< block.count {
                result.append((merged[index].id, Int(block.day.rounded())))
                index += 1
            }
        }
        self.cachedStamp = stamp
        self.cachedAnchors = result.isEmpty ? self.bundledAnchors : result
        return self.cachedAnchors
    }

    /// "мар 2021" for Telegram's own "MM.YYYY".
    public static func exactMonthString(_ value: String) -> String? {
        let components = value.components(separatedBy: ".")
        guard components.count == 2, let month = Int(components[0]), let year = Int(components[1]), month >= 1, month <= 12, year > 2000 else {
            return nil
        }
        return "\(alkuL(self.monthsRu[month - 1], self.monthsEn[month - 1])) \(year)"
    }

    private static let monthsRu = ["янв", "фев", "мар", "апр", "мая", "июн", "июл", "авг", "сен", "окт", "ноя", "дек"]
    private static let monthsEn = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    /// Days since 1970-01-01 for an ID, clamped to the first and last anchors.
    static func estimatedDay(userId: Int64) -> (day: Int, isBeyondData: Bool)? {
        let anchors = self.anchors
        guard userId > 0, let first = anchors.first, let last = anchors.last else {
            return nil
        }
        if userId >= last.0 {
            return (last.1, userId > last.0)
        }
        if userId <= first.0 {
            return (first.1, false)
        }
        var low = 0
        var high = anchors.count - 1
        while high - low > 1 {
            let mid = (low + high) / 2
            if anchors[mid].0 <= userId {
                low = mid
            } else {
                high = mid
            }
        }
        let a = anchors[low]
        let b = anchors[high]
        let fraction = Double(userId - a.0) / Double(b.0 - a.0)
        return (a.1 + Int((Double(b.1 - a.1) * fraction).rounded()), false)
    }

    /// "≈ янв 2020" (or "≥ сен 2026" beyond the newest known account).
    public static func monthString(userId: Int64) -> String? {
        guard let (day, isBeyondData) = self.estimatedDay(userId: userId) else {
            return nil
        }
        let date = Date(timeIntervalSince1970: TimeInterval(day) * 86400.0)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? calendar.timeZone
        let components = calendar.dateComponents([.year, .month], from: date)
        guard let year = components.year, let month = components.month, month >= 1, month <= 12 else {
            return nil
        }
        let name = alkuL(self.monthsRu[month - 1], self.monthsEn[month - 1])
        return "\(isBeyondData ? "≥" : "≈") \(name) \(year)"
    }
}
