import Foundation

/// AlkuGram: explorer links on gram.org (Fragment links every wallet there) open on the explorer chosen in AlkuGram
/// settings (`alkugram.explorer`: 0 — Tonviewer, the default; 1 — Tonscan; 2 — keep gram.org). Returns nil when the
/// link is not a gram.org explorer link or should stay as it is. Port of the iOS `alkuGramTonviewerUrl`.
public func alkuGramTonviewerUrl(_ url: String) -> String? {
    let explorer = AlkuGramSettingsStore.shared.current.explorer
    if explorer == 2 {
        return nil
    }
    guard let parsed = URL(string: url), let host = parsed.host?.lowercased(), host == "gram.org" || host == "www.gram.org" else {
        return nil
    }
    let components = parsed.path.split(separator: "/").map(String.init)
    guard components.count >= 2 else {
        return nil
    }
    let isTransaction: Bool
    switch components[0] {
    case "address", "account", "nft":
        isTransaction = false
    case "tx", "transaction":
        isTransaction = true
    default:
        return nil
    }
    if explorer == 1 {
        return isTransaction ? "https://tonscan.org/tx/\(components[1])" : "https://tonscan.org/address/\(components[1])"
    }
    return isTransaction ? "https://tonviewer.com/transaction/\(components[1])" : "https://tonviewer.com/\(components[1])"
}
