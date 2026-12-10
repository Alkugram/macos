import Foundation
import TelegramCore

/// AlkuGram: how a sale venue reads in the profile, the gift list and a collectible's info sheet.
public extension AlkuGramNftSaleVenue {
    /// A short label for a gift's ribbon.
    var alkuShortTitle: String {
        switch self {
        case .getgems, .getgemsAuction:
            return "GetGems"
        case .fragmentSale, .fragmentAuction:
            return "Fragment"
        case .marketplace:
            return alkuL("маркет", "market")
        }
    }

    /// Where and how it is sold, e.g. "на продаже на GetGems".
    var alkuTitle: String {
        switch self {
        case .getgems:
            return alkuL("на продаже на GetGems", "for sale on GetGems")
        case .getgemsAuction:
            return alkuL("на аукционе GetGems", "at auction on GetGems")
        case .fragmentSale:
            return alkuL("на продаже на Fragment", "for sale on Fragment")
        case .fragmentAuction:
            return alkuL("на аукционе Fragment", "at auction on Fragment")
        case .marketplace:
            return alkuL("на продаже на маркетплейсе", "for sale on a marketplace")
        }
    }

    /// A sentence for the collectible's info sheet.
    var alkuNote: String {
        switch self {
        case .getgems:
            return alkuL("🏷 На продаже на GetGems: лежит на контракте продажи, это не аренда", "🏷 For sale on GetGems: held by a sale contract, not a rental")
        case .getgemsAuction:
            return alkuL("🏷 На аукционе GetGems: лежит на контракте аукциона, это не аренда", "🏷 At auction on GetGems: held by an auction contract, not a rental")
        case .fragmentSale:
            return alkuL("🏷 На продаже на Fragment по фиксированной цене, это не аренда", "🏷 For sale on Fragment at a fixed price, not a rental")
        case .fragmentAuction:
            return alkuL("🏷 На аукционе Fragment, это не аренда", "🏷 At auction on Fragment, not a rental")
        case .marketplace:
            return alkuL("🏷 На продаже: лежит на контракте продажи маркетплейса, это не аренда", "🏷 For sale: held by a marketplace's sale contract, not a rental")
        }
    }
}

/// AlkuGram: the info-sheet sentence for an NFT on its Marketapp listing contract, offered there but not rented out
/// right now.
public func alkuGramMarketappListingNote() -> String {
    return alkuL("🏷 Выставлен на Marketapp: лежит на контракте-витрине, сейчас никому не сдан", "🏷 Listed on Marketapp: held by its listing contract, not rented out right now")
}
