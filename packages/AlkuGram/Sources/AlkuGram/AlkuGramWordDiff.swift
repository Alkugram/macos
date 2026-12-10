import Foundation

// Word diff between two versions of a message, for smart edit history. Ported unchanged from the iOS app
// (ChatMessageTextBubbleContentNode.swift there), made public for the chat rows.

public struct AlkuGramWordDiff {
    public struct Removal {
        public let location: Int
        public let text: String
    }
    public let inserted: [NSRange]
    public let removed: [Removal]
}

private func alkuGramDiffTokens(_ text: String) -> [String] {
    var tokens: [String] = []
    var current = ""
    var currentKind = 0 // 1 — letters/digits, 2 — whitespace
    for character in text {
        let kind: Int
        if character.isLetter || character.isNumber || character == "_" || character == "'" {
            kind = 1
        } else if character.isWhitespace {
            kind = 2
        } else {
            kind = 3
        }
        if kind == 3 {
            if !current.isEmpty {
                tokens.append(current)
                current = ""
            }
            tokens.append(String(character))
            currentKind = 0
        } else if kind == currentKind {
            current.append(character)
        } else {
            if !current.isEmpty {
                tokens.append(current)
            }
            current = String(character)
            currentKind = kind
        }
    }
    if !current.isEmpty {
        tokens.append(current)
    }
    return tokens
}

public func alkuGramWordDiff(old: String, new: String) -> AlkuGramWordDiff? {
    if old == new || old.isEmpty {
        return nil
    }
    let a = alkuGramDiffTokens(old)
    let b = alkuGramDiffTokens(new)

    // Common prefix / suffix first, then LCS on the middle part only.
    var prefix = 0
    while prefix < a.count && prefix < b.count && a[prefix] == b[prefix] {
        prefix += 1
    }
    var suffix = 0
    while suffix < a.count - prefix && suffix < b.count - prefix && a[a.count - 1 - suffix] == b[b.count - 1 - suffix] {
        suffix += 1
    }
    let am = Array(a[prefix ..< a.count - suffix])
    let bm = Array(b[prefix ..< b.count - suffix])

    // Operations over the middle: 0 — equal, 1 — removed (from a), 2 — inserted (from b).
    var ops: [(Int, String)] = []
    if am.count * bm.count <= 250_000 && !am.isEmpty && !bm.isEmpty {
        let n = am.count
        let m = bm.count
        var lcs = [[Int32]](repeating: [Int32](repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                lcs[i][j] = am[i] == bm[j] ? lcs[i + 1][j + 1] + 1 : max(lcs[i + 1][j], lcs[i][j + 1])
            }
        }
        var i = 0
        var j = 0
        while i < n && j < m {
            if am[i] == bm[j] {
                ops.append((0, bm[j]))
                i += 1
                j += 1
            } else if lcs[i + 1][j] >= lcs[i][j + 1] {
                ops.append((1, am[i]))
                i += 1
            } else {
                ops.append((2, bm[j]))
                j += 1
            }
        }
        while i < n {
            ops.append((1, am[i]))
            i += 1
        }
        while j < m {
            ops.append((2, bm[j]))
            j += 1
        }
    } else {
        ops = am.map { (1, $0) } + bm.map { (2, $0) }
    }

    // Too much changed: fall back to the plain history.
    let changedOld = ops.filter { $0.0 == 1 && !$0.1.allSatisfy(\.isWhitespace) }.count
    let oldWords = max(1, a.filter { !$0.allSatisfy(\.isWhitespace) }.count)
    if a.count > 6 && Double(changedOld) / Double(oldWords) > 0.7 {
        return nil
    }
    // No word in common at all: the text was rewritten, not edited.
    let keptWords = b[0 ..< prefix].count + b[(b.count - suffix)...].count + ops.filter { $0.0 == 0 }.count
    let keptNonSpace = (Array(b[0 ..< prefix]) + Array(b[(b.count - suffix)...]) + ops.filter { $0.0 == 0 }.map { $0.1 }).filter { !$0.allSatisfy(\.isWhitespace) }.count
    if keptWords == 0 || keptNonSpace == 0 {
        return nil
    }

    var location = b[0 ..< prefix].reduce(0) { $0 + ($1 as NSString).length }
    var inserted: [NSRange] = []
    var removed: [AlkuGramWordDiff.Removal] = []
    var pendingRemoval = ""
    var pendingLocation = location
    func flushRemoval() {
        let trimmed = pendingRemoval.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            removed.append(AlkuGramWordDiff.Removal(location: pendingLocation, text: trimmed))
        }
        pendingRemoval = ""
    }
    for (kind, token) in ops {
        let length = (token as NSString).length
        switch kind {
        case 1:
            if pendingRemoval.isEmpty {
                pendingLocation = location
            }
            pendingRemoval += token
        case 2:
            flushRemoval()
            if !token.allSatisfy(\.isWhitespace) {
                if let last = inserted.last, last.location + last.length == location {
                    inserted[inserted.count - 1] = NSRange(location: last.location, length: last.length + length)
                } else {
                    inserted.append(NSRange(location: location, length: length))
                }
            }
            location += length
        default:
            flushRemoval()
            location += length
        }
    }
    flushRemoval()
    if inserted.isEmpty && removed.isEmpty {
        return nil
    }
    return AlkuGramWordDiff(inserted: inserted, removed: removed)
}
