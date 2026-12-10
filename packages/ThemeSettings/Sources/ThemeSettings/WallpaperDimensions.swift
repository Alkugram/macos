import Foundation
import AppKit

/// The size wallpapers are cropped to and previewed at. Upstream fixes it at a phone's portrait 1040×1580, which on a
/// Mac turns a chosen image into a portrait strip that the (landscape) chat window then stretches. AlkuGram: the main
/// screen's aspect, its long side 1920, so the preview and the crop follow the window's (usually landscape) shape. A
/// portrait display keeps a portrait size.
public var WallpaperDimensions: NSSize {
    let longSide: CGFloat = 1920
    let screen = NSScreen.main?.frame.size ?? NSMakeSize(16, 10)
    guard screen.width > 0, screen.height > 0 else {
        return NSMakeSize(longSide, 1200)
    }
    let aspect = min(max(screen.width / screen.height, 0.5), 2.4)
    if aspect >= 1 {
        return NSMakeSize(longSide, (longSide / aspect).rounded())
    } else {
        return NSMakeSize((longSide * aspect).rounded(), longSide)
    }
}
