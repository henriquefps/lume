import AppKit
import SwiftUI

/// Phosphor icons (regular weight) as template images.
///
/// The outlines are generated into `PhosphorIcons.swift` as path data (only the icons listed in
/// `scripts/icons/icons.txt`). At first use an icon's path is parsed once into a `CGPath`; an
/// image is an `NSImage` with a drawing handler, so AppKit rasterises it at the screen's scale
/// on demand (crisp at any size, no bitmaps kept around) and, being a template, it tints with
/// `foregroundStyle` exactly like an SF Symbol, in SwiftUI views and in native menus alike.
extension PhosphorIcon {
    /// SwiftUI image, `size` x `size` points, tinted by the current foreground style.
    func image(_ size: CGFloat = 16) -> Image {
        Image(nsImage: nsImage(size)).renderingMode(.template)
    }

    /// Template `NSImage`, `size` x `size` points. Cached per icon and size.
    func nsImage(_ size: CGFloat = 16) -> NSImage {
        PhosphorCache.shared.image(self, size: size)
    }

    /// The outline in the 256 x 256 Phosphor grid, top-left origin.
    var cgPath: CGPath { PhosphorCache.shared.path(self) }
}

/// Small lock-protected cache: a parsed `CGPath` per icon and an `NSImage` per icon and size.
/// Both are a few hundred bytes; nothing here holds pixels.
private final class PhosphorCache: @unchecked Sendable {
    static let shared = PhosphorCache()

    private let lock = NSLock()
    private var paths: [PhosphorIcon: CGPath] = [:]
    private var images: [String: NSImage] = [:]

    func path(_ icon: PhosphorIcon) -> CGPath {
        lock.lock()
        defer { lock.unlock() }
        if let cached = paths[icon] { return cached }
        let parsed = Self.parse(icon.pathData)
        paths[icon] = parsed
        return parsed
    }

    func image(_ icon: PhosphorIcon, size: CGFloat) -> NSImage {
        let key = "\(icon.rawValue)@\(size)"
        lock.lock()
        if let cached = images[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let outline = path(icon)
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            context.translateBy(x: rect.minX, y: rect.minY)
            context.scaleBy(x: rect.width / 256, y: rect.height / 256)
            context.addPath(outline)
            context.setFillColor(NSColor.black.cgColor)
            context.fillPath(using: .winding)
            context.restoreGState()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = icon.rawValue

        lock.lock()
        images[key] = image
        lock.unlock()
        return image
    }

    /// Parses the generator's normalised path data: absolute `M x y`, `L x y`,
    /// `C x1 y1 x2 y2 x y` and `Z`, separated by spaces.
    private static func parse(_ data: String) -> CGPath {
        let path = CGMutablePath()
        var tokens = data.split(separator: " ")[...]

        func number() -> CGFloat {
            guard let token = tokens.popFirst(), let value = Double(token) else { return 0 }
            return CGFloat(value)
        }
        func point() -> CGPoint {
            let x = number()
            return CGPoint(x: x, y: number())
        }

        while let command = tokens.popFirst() {
            switch command {
            case "M": path.move(to: point())
            case "L": path.addLine(to: point())
            case "C":
                let c1 = point(), c2 = point(), end = point()
                path.addCurve(to: end, control1: c1, control2: c2)
            case "Z": path.closeSubpath()
            default: assertionFailure("Unexpected Phosphor path command \(command)")
            }
        }
        return path
    }
}
