import Foundation
import SwiftSignalKit

/// AlkuGram: remembers view counts of posts in the user's own channels to show how many views
/// they gained today (since local midnight). Telegram has no such API, so samples are taken whenever a
/// post is displayed (the app refreshes view counts of visible posts) and kept for two days.
public final class AlkuGramViewsTracker {
    public static let shared = AlkuGramViewsTracker()

    private struct Sample: Codable {
        var t: Int32
        var v: Int32
    }

    private static let day: Int32 = 24 * 60 * 60
    private static let sampleInterval: Int32 = 10 * 60
    private static let maxKeys = 5000

    private let lock = NSLock()
    private var samples: [String: [Sample]] = [:]
    private var isLoaded = false
    private var saveScheduled = false

    private var fileUrl: URL? {
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.appendingPathComponent("alkugram-views.json")
    }

    private init() {
    }

    private func loadIfNeeded() {
        if self.isLoaded {
            return
        }
        self.isLoaded = true
        if let url = self.fileUrl, let data = try? Data(contentsOf: url), let value = try? JSONDecoder().decode([String: [Sample]].self, from: data) {
            self.samples = value
        }
    }

    private func scheduleSave() {
        if self.saveScheduled {
            return
        }
        self.saveScheduled = true
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5.0) { [weak self] in
            guard let self else {
                return
            }
            self.lock.lock()
            self.saveScheduled = false
            let snapshot = self.samples
            self.lock.unlock()
            if let url = self.fileUrl, let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    /// Records the current view count and returns the gain since local midnight (nil if unknown or zero).
    public func gain(peerId: Int64, messageId: Int32, messageTimestamp: Int32, views: Int) -> Int? {
        let now = Int32(Date().timeIntervalSince1970)
        let value = Int32(clamping: views)
        let key = "\(peerId):\(messageId)"

        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        self.loadIfNeeded()

        var list = self.samples[key] ?? []
        var changed = false
        if let last = list.last {
            if now - last.t >= AlkuGramViewsTracker.sampleInterval {
                list.append(Sample(t: now, v: value))
                changed = true
            }
        } else {
            list.append(Sample(t: now, v: value))
            changed = true
        }
        // Keep two days of samples plus the newest one older than that (the 24h baseline).
        if let index = list.lastIndex(where: { $0.t <= now - 2 * AlkuGramViewsTracker.day }), index > 0 {
            list.removeFirst(index)
            changed = true
        }
        if changed {
            self.samples[key] = list
            if self.samples.count > AlkuGramViewsTracker.maxKeys {
                let stale = self.samples.filter { ($0.value.last?.t ?? 0) < now - 2 * AlkuGramViewsTracker.day }.map(\.key)
                for staleKey in stale {
                    self.samples.removeValue(forKey: staleKey)
                }
            }
            self.scheduleSave()
        }

        // "Today" starts at local midnight in the user's time zone, not 24 hours ago.
        let startOfDay = Int32(Calendar.current.startOfDay(for: Date(timeIntervalSince1970: Double(now))).timeIntervalSince1970)
        let result: Int32
        if messageTimestamp >= startOfDay {
            // Posted today: all views are today's.
            result = value
        } else if let before = list.last(where: { $0.t <= startOfDay }) {
            if let after = list.first(where: { $0.t > startOfDay }), after.t > before.t {
                // Samples are taken only while the post is on screen: estimate the count at midnight
                // between the last sample before it and the first one after it.
                let fraction = Double(startOfDay - before.t) / Double(after.t - before.t)
                let atMidnight = Double(before.v) + Double(after.v - before.v) * fraction
                result = value - Int32(atMidnight.rounded())
            } else {
                result = value - before.v
            }
        } else if let first = list.first, first.t <= now - 10 * 60 {
            // No sample from before midnight: gain since the post was first seen today.
            result = value - first.v
        } else {
            return nil
        }
        return result > 0 ? Int(result) : nil
    }
}
