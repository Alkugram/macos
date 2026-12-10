import Cocoa

/// AlkuGram: the wallet card's own designs (port of iOS `AlkuGramCardDesign`), drawn over the standard card face.
/// The chosen one is kept on this Mac (`alkugram.cardDesign`; empty — the standard card).
public struct AlkuGramCardDesign: Equatable {
    public let id: String
    public let title: String
    public let colors: [NSColor]
    public let accent: NSColor
    public let pattern: Pattern

    public enum Pattern: Equatable {
        case lines
        case glow
        case waves
    }

    public static let didChangeNotification = Notification.Name("AlkuGramCardDesignDidChange")
    private static let key = "alkugram.cardDesign"

    public static var all: [AlkuGramCardDesign] { return [
        AlkuGramCardDesign(id: "midnight", title: alkuL("Полночь", "Midnight", "午夜", "منتصف الليل"), colors: [hex(0x0b1026), hex(0x1b2450), hex(0x06070f)], accent: hex(0xe9c46a), pattern: .lines),
        AlkuGramCardDesign(id: "aurora", title: alkuL("Аврора", "Aurora", "极光", "الشفق"), colors: [hex(0x0f9b8e), hex(0x5b3cc4), hex(0xd94f9b)], accent: .white, pattern: .glow),
        AlkuGramCardDesign(id: "graphite", title: alkuL("Графит", "Graphite", "石墨", "غرافيت"), colors: [hex(0x3a3d42), hex(0x1d1f23), hex(0x2c2f34)], accent: hex(0xc0c4cc), pattern: .waves),
        AlkuGramCardDesign(id: "sunset", title: alkuL("Закат", "Sunset", "日落", "غروب"), colors: [hex(0xff7a18), hex(0xe0315f), hex(0x7b2ff7)], accent: .white, pattern: .glow),
        AlkuGramCardDesign(id: "kurumi", title: alkuL("Куруми", "Kurumi", "库鲁米", "كورومي"), colors: [hex(0xffb3d9), hex(0xff6fae), hex(0xd63d86)], accent: .white, pattern: .glow),
    ] }

    public static var selectedId: String {
        get { UserDefaults.standard.string(forKey: key) ?? "" }
        set {
            UserDefaults.standard.set(newValue, forKey: key)
            NotificationCenter.default.post(name: didChangeNotification, object: nil)
        }
    }

    public static var selected: AlkuGramCardDesign? {
        let id = selectedId
        return all.first(where: { $0.id == id })
    }

    private static func hex(_ value: UInt32) -> NSColor {
        return NSColor(srgbRed: CGFloat((value >> 16) & 0xff) / 255.0, green: CGFloat((value >> 8) & 0xff) / 255.0, blue: CGFloat(value & 0xff) / 255.0, alpha: 1.0)
    }

    private static let kurumi: CGImage? = {
        guard let url = Bundle.module.url(forResource: "AlkuGramCardKurumi", withExtension: "png"), let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return nil
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }()

    /// The design at the given size in pixels (the card is 370x220 at reference scale), top-left origin like iOS.
    public func image(size: CGSize) -> CGImage? {
        let width = Int(size.width), height = Int(size.height)
        guard width > 0, height > 0, let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            return nil
        }
        // Flip so the drawing code matches the iOS one (y down).
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        var locations: [CGFloat] = colors.indices.map { colors.count == 1 ? 0 : CGFloat($0) / CGFloat(colors.count - 1) }
        if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors.map(\.cgColor) as CFArray, locations: &locations) {
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        let unit = size.width / 370.0
        switch pattern {
        case .lines:
            context.setStrokeColor(accent.withAlphaComponent(0.22).cgColor)
            context.setLineWidth(1.0 * unit)
            var x: CGFloat = -size.height
            while x < size.width {
                context.move(to: CGPoint(x: x, y: size.height))
                context.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += 18.0 * unit
            }
            context.strokePath()
            context.setStrokeColor(accent.withAlphaComponent(0.55).cgColor)
            context.setLineWidth(1.5 * unit)
            context.addEllipse(in: CGRect(x: size.width - 150.0 * unit, y: -60.0 * unit, width: 220.0 * unit, height: 220.0 * unit))
            context.strokePath()
        case .glow:
            for (index, center) in [CGPoint(x: 0.2, y: 0.25), CGPoint(x: 0.85, y: 0.8), CGPoint(x: 0.6, y: 0.1)].enumerated() {
                let color = colors[min(index, colors.count - 1)].withAlphaComponent(0.85)
                if let glow = CGGradient(colorsSpace: colorSpace, colors: [color.cgColor, color.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1]) {
                    let point = CGPoint(x: center.x * size.width, y: center.y * size.height)
                    context.drawRadialGradient(glow, startCenter: point, startRadius: 0, endCenter: point, endRadius: 170.0 * unit, options: [])
                }
            }
        case .waves:
            context.setStrokeColor(accent.withAlphaComponent(0.12).cgColor)
            context.setLineWidth(1.0 * unit)
            var y: CGFloat = 0
            while y < size.height + 20.0 * unit {
                context.move(to: CGPoint(x: 0, y: y))
                var x: CGFloat = 0
                while x <= size.width {
                    context.addLine(to: CGPoint(x: x, y: y + sin(x / (34.0 * unit)) * 6.0 * unit))
                    x += 4.0 * unit
                }
                y += 9.0 * unit
            }
            context.strokePath()
        }
        // The pink card's character: hand tips at (3, 102) and (19, 202) of the 512-wide art frame the balance row.
        if id == "kurumi", let sticker = AlkuGramCardDesign.kurumi {
            let k: CGFloat = 0.66 * unit
            let stickerSize = CGSize(width: 512.0 * k, height: 512.0 * k * CGFloat(sticker.height) / CGFloat(max(1, sticker.width)))
            let origin = CGPoint(x: 40.0 * unit - 3.0 * k, y: 74.0 * unit - 102.0 * k)
            context.saveGState()
            context.translateBy(x: origin.x, y: origin.y + stickerSize.height)
            context.scaleBy(x: 1, y: -1)
            context.draw(sticker, in: CGRect(origin: .zero, size: stickerSize))
            context.restoreGState()
        }
        return context.makeImage()
    }
}
