import Cocoa
import Localization

// AlkuGram: the app menu's items name the app ("About Telegram", "Hide Telegram", "Quit Telegram"): About, Hide, Quit.
private let alkuGramAppMenuItems: Set<String> = ["5kV-Vb-QxS", "Cag-YX-WT6", "4sb-4s-VLi"]

class MMMenuItem: NSMenuItem {
    override var title: String {
        get {
            if let identifier = identifier?.rawValue {
                let title = _NSLocalizedString("\(identifier).title")
                return alkuGramAppMenuItems.contains(identifier) ? title.replacingOccurrences(of: "Telegram", with: "AlkuGram") : title
            }
            return super.title
        }
        set {
            super.title = newValue
        }
    }
}


class MMMenu : NSMenu {
    override var title: String {
       
        get {
            if let identifier = identifier?.rawValue {
                return _NSLocalizedString("\(identifier).title")
            }
            return super.title
        }
        set {
            super.title = newValue
        }
        
    }
}
