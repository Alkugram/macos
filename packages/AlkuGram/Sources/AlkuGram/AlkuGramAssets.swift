import Cocoa

public let alkuGramSettingsIcon: CGImage? = {
    guard let url = Bundle.module.url(forResource: "AlkuGramIcon", withExtension: "png"), let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        return nil
    }
    let side = 60
    guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
        return nil
    }
    context.interpolationQuality = .high
    // The PNG is a round avatar on a white square: its circle spans pixels 5...114 of 120. Scale that circle to the
    // whole icon and clip to it, so no white corners remain.
    let circle = CGRect(x: 5, y: 5, width: 110, height: 110)
    let scale = CGFloat(side) / circle.width
    let canvas = CGRect(x: 0, y: 0, width: side, height: side)
    context.addEllipse(in: canvas.insetBy(dx: 0.5, dy: 0.5))
    context.clip()
    context.draw(image, in: CGRect(x: -circle.minX * scale, y: -circle.minY * scale, width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale))
    return context.makeImage()
}()
