import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Generates brand assets with CoreGraphics — no image tools required:
///   Assets/icon_1024.png, Assets/AppIcon.icns  (macOS HIG squircle layout)
///   Assets/infographic.png                     (HIG-styled pipeline banner)
/// Run from the repo root:  swift run IconGen

@main
struct IconGen {

    static func main() {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: fm.currentDirectoryPath)
        let assets = root.appendingPathComponent("Assets")
        try? fm.createDirectory(at: assets, withIntermediateDirectories: true)

        // Master icon + iconset + compiled .icns
        writePNG(renderIcon(size: 1024), to: assets.appendingPathComponent("icon_1024.png"))
        let iconset = assets.appendingPathComponent("AppIcon.iconset")
        try? fm.removeItem(at: iconset)
        try? fm.createDirectory(at: iconset, withIntermediateDirectories: true)
        for (name, px) in [
            ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
            ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
            ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
            ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
            ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
        ] {
            writePNG(renderIcon(size: px), to: iconset.appendingPathComponent(name))
        }
        let iconutil = Process()
        iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
        iconutil.arguments = ["-c", "icns", iconset.path, "-o", assets.appendingPathComponent("AppIcon.icns").path]
        try? iconutil.run()
        iconutil.waitUntilExit()
        print(iconutil.terminationStatus == 0 ? "✅ AppIcon.icns" : "⚠️ iconutil failed (\(iconutil.terminationStatus))")

        // Infographic banner (2× for crispness)
        writePNG(renderInfographic(scale: 2), to: assets.appendingPathComponent("infographic.png"))
        print("✅ infographic.png")
    }

    // MARK: - Canvas helpers

    static func makeCanvas(_ designWidth: CGFloat, _ designHeight: CGFloat, scale: CGFloat) -> CGContext {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil,
            width: Int(designWidth * scale), height: Int(designHeight * scale),
            bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.scaleBy(x: scale, y: scale)
        return ctx
    }

    static func writePNG(_ image: CGImage, to url: URL) {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            fatalError("cannot create destination \(url)")
        }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }

    static func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
    }

    // MARK: - App icon
    // HIG macOS layout: 1024×1024 canvas, body 824×824 at (100,100),
    // corner radius ≈ 185.4. Bottom-left CG origin (no flip).

    static func renderIcon(size: Int) -> CGImage {
        let scale = CGFloat(size) / 1024
        let ctx = makeCanvas(1024, 1024, scale: scale)

        // Body with soft margin shadow (the margin is where the shadow lives).
        let body = CGRect(x: 100, y: 100, width: 824, height: 824)
        let bodyPath = CGPath(roundedRect: body, cornerWidth: 185.4, cornerHeight: 185.4, transform: nil)
        ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 42, color: color(0, 0, 0, 0.28))
        ctx.saveGState()
        ctx.addPath(bodyPath)
        ctx.clip()
        let gradient = CGGradient(
            colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
            colors: [color(96, 173, 255), color(10, 98, 232)] as CFArray,
            locations: [0, 1]
        )!
        ctx.drawLinearGradient(gradient, start: CGPoint(x: 100, y: 924), end: CGPoint(x: 924, y: 100), options: [])
        ctx.restoreGState()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)

        // Envelope (upper area)
        let envelope = CGRect(x: 292, y: 464, width: 440, height: 260)
        ctx.setFillColor(color(255, 255, 255))
        ctx.addPath(CGPath(roundedRect: envelope, cornerWidth: 30, cornerHeight: 30, transform: nil))
        ctx.fillPath()

        // Flap strokes
        ctx.setStrokeColor(color(120, 160, 220))
        ctx.setLineWidth(13)
        ctx.setLineCap(.round)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: 312, y: 700))
        ctx.addLine(to: CGPoint(x: 512, y: 566))
        ctx.addLine(to: CGPoint(x: 712, y: 700))
        ctx.strokePath()

        // Shield (lower area, overlapping) — white outline separates layers
        let shield = shieldPath(center: CGPoint(x: 512, y: 330), width: 330, height: 400)
        ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 18, color: color(0, 0, 0, 0.18))
        ctx.saveGState()
        ctx.addPath(shield)
        ctx.clip()
        let shieldGradient = CGGradient(
            colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
            colors: [color(70, 214, 120), color(26, 155, 78)] as CFArray,
            locations: [0, 1]
        )!
        ctx.drawLinearGradient(shieldGradient, start: CGPoint(x: 512, y: 530), end: CGPoint(x: 512, y: 130), options: [])
        ctx.restoreGState()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)

        ctx.setStrokeColor(color(255, 255, 255))
        ctx.setLineWidth(38)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: 432, y: 330))
        ctx.addLine(to: CGPoint(x: 490, y: 386))
        ctx.addLine(to: CGPoint(x: 606, y: 256))
        ctx.strokePath()

        return ctx.makeImage()!
    }

    /// Shield silhouette: rounded top bar, sides curving to a bottom point.
    static func shieldPath(center: CGPoint, width: CGFloat, height: CGFloat) -> CGPath {
        let left = center.x - width / 2
        let right = center.x + width / 2
        let top = center.y + height / 2
        let bottom = center.y - height / 2
        let r = width * 0.12
        let p = CGMutablePath()
        p.move(to: CGPoint(x: left + r, y: top))
        p.addLine(to: CGPoint(x: right - r, y: top))
        p.addQuadCurve(to: CGPoint(x: right, y: top - r), control: CGPoint(x: right, y: top))
        p.addCurve(
            to: CGPoint(x: center.x, y: bottom),
            control1: CGPoint(x: right, y: center.y + height * 0.05),
            control2: CGPoint(x: right - width * 0.14, y: bottom + height * 0.22)
        )
        p.addCurve(
            to: CGPoint(x: left, y: top - r),
            control1: CGPoint(x: left + width * 0.14, y: bottom + height * 0.22),
            control2: CGPoint(x: left, y: center.y + height * 0.05)
        )
        p.addQuadCurve(to: CGPoint(x: left + r, y: top), control: CGPoint(x: left, y: top))
        p.closeSubpath()
        return p
    }

    // MARK: - Infographic (HIG style: light canvas, layered rounded cards,
    // system typography, system-hued accents)

    struct Card {
        let title: String
        let lines: [String]
        let accent: CGColor
        let glyph: Glyph
        enum Glyph { case envelope, shield, check, clock }
    }

    static func renderInfographic(scale: CGFloat) -> CGImage {
        let W: CGFloat = 1600, H: CGFloat = 1000
        let ctx = makeCanvas(W, H, scale: scale)

        // Canvas
        ctx.setFillColor(color(245, 245, 247))
        ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))

        let ink = color(29, 29, 31)
        let secondary = color(110, 110, 115)
        let gray = color(134, 134, 139)

        let titleFont = NSFont.systemFont(ofSize: 68, weight: .bold)
        let subtitleFont = NSFont.systemFont(ofSize: 30, weight: .regular)
        let cardTitleFont = NSFont.systemFont(ofSize: 27, weight: .semibold)
        let cardBodyFont = NSFont.systemFont(ofSize: 20, weight: .regular)
        let chipFont = NSFont.systemFont(ofSize: 22, weight: .medium)

        drawText("SpamReply", at: CGPoint(x: 80, y: 838), font: titleFont, color: ink, in: ctx, canvas: (W, H))
        drawText("Paste any spam email — send the right opt-out, automatically.", at: CGPoint(x: 80, y: 775), font: subtitleFont, color: secondary, in: ctx, canvas: (W, H))

        // Cards
        let cards: [Card] = [
            Card(title: "Paste", lines: ["Full headers, .eml,", "or rendered text —", "100% on-device."], accent: color(10, 132, 255), glyph: .envelope),
            Card(title: "Classify", lines: ["Spoof & phishing", "scores with every", "signal explained."], accent: color(255, 159, 10), glyph: .shield),
            Card(title: "Opt out", lines: ["RFC 8058 one-click,", "statute-cited letters,", "phish reports."], accent: color(48, 209, 88), glyph: .check),
            Card(title: "Track", lines: ["10-min undo window,", "45-day CCPA clocks,", "notifications."], accent: color(94, 92, 230), glyph: .clock),
        ]
        let cardW: CGFloat = 305, cardH: CGFloat = 380, cardY: CGFloat = 300
        let xs: [CGFloat] = [80, 445, 810, 1175]

        for (i, card) in cards.enumerated() {
            let x = xs[i]
            let rect = CGRect(x: x, y: cardY, width: cardW, height: cardH)

            ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 26, color: color(0, 0, 0, 0.12))
            ctx.setFillColor(color(255, 255, 255))
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 28, cornerHeight: 28, transform: nil))
            ctx.fillPath()
            ctx.setShadow(offset: .zero, blur: 0, color: nil)

            let cx = x + cardW / 2
            drawGlyph(card.glyph, accent: card.accent, center: CGPoint(x: cx, y: cardY + 285), in: ctx)

            let titleSize = textSize(card.title, font: cardTitleFont)
            drawText(card.title, at: CGPoint(x: cx - titleSize.width / 2, y: cardY + 148), font: cardTitleFont, color: ink, in: ctx, canvas: (W, H))
            for (j, line) in card.lines.enumerated() {
                let lineSize = textSize(line, font: cardBodyFont)
                drawText(line, at: CGPoint(x: cx - lineSize.width / 2, y: cardY + 96 - CGFloat(j) * 30), font: cardBodyFont, color: secondary, in: ctx, canvas: (W, H))
            }

            // Connector arrows between cards
            if i < cards.count - 1 {
                let ax = x + cardW + 12
                let bx = x + cardW + 48
                let ay: CGFloat = cardY + cardH / 2
                ctx.setStrokeColor(gray)
                ctx.setLineWidth(5)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                ctx.beginPath()
                ctx.move(to: CGPoint(x: ax, y: ay))
                ctx.addLine(to: CGPoint(x: bx, y: ay))
                ctx.strokePath()
                ctx.setFillColor(gray)
                let head = CGMutablePath()
                head.move(to: CGPoint(x: bx + 10, y: ay))
                head.addLine(to: CGPoint(x: bx - 2, y: ay + 12))
                head.addLine(to: CGPoint(x: bx - 2, y: ay - 12))
                head.closeSubpath()
                ctx.addPath(head)
                ctx.fillPath()
            }
        }

        // Footer chip
        let chipText = "macOS 13+   ·   Apache-2.0   ·   zero mail credentials   ·   131 checks green"
        let chipFont2 = chipFont
        let chipSize = textSize(chipText, font: chipFont2)
        let chipRect = CGRect(x: 80, y: 140, width: chipSize.width + 64, height: 58)
        ctx.setFillColor(color(232, 232, 237))
        ctx.addPath(CGPath(roundedRect: chipRect, cornerWidth: 29, cornerHeight: 29, transform: nil))
        ctx.fillPath()
        drawText(chipText, at: CGPoint(x: chipRect.minX + 32, y: chipRect.minY + 15), font: chipFont2, color: ink, in: ctx, canvas: (W, H))

        return ctx.makeImage()!
    }

    // MARK: - Glyphs (simple HIG-style silhouettes)

    static func drawGlyph(_ glyph: Card.Glyph, accent: CGColor, center: CGPoint, in ctx: CGContext) {
        switch glyph {
        case .envelope:
            let rect = CGRect(x: center.x - 68, y: center.y - 46, width: 136, height: 92)
            ctx.setFillColor(accent)
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 14, cornerHeight: 14, transform: nil))
            ctx.fillPath()
            ctx.setStrokeColor(color(255, 255, 255))
            ctx.setLineWidth(9)
            ctx.setLineCap(.round)
            ctx.beginPath()
            ctx.move(to: CGPoint(x: rect.minX + 10, y: rect.maxY - 12))
            ctx.addLine(to: CGPoint(x: center.x, y: rect.midY + 6))
            ctx.addLine(to: CGPoint(x: rect.maxX - 10, y: rect.maxY - 12))
            ctx.strokePath()

        case .shield:
            let path = shieldPath(center: center, width: 104, height: 132)
            ctx.setFillColor(accent)
            ctx.addPath(path)
            ctx.fillPath()
            ctx.setStrokeColor(color(255, 255, 255))
            ctx.setLineWidth(14)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.beginPath()
            ctx.move(to: CGPoint(x: center.x - 24, y: center.y + 2))
            ctx.addLine(to: CGPoint(x: center.x - 6, y: center.y - 20))
            ctx.addLine(to: CGPoint(x: center.x + 28, y: center.y - 52))
            ctx.strokePath()

        case .check:
            let r: CGFloat = 62
            ctx.setFillColor(accent)
            ctx.fillEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
            ctx.setStrokeColor(color(255, 255, 255))
            ctx.setLineWidth(16)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.beginPath()
            ctx.move(to: CGPoint(x: center.x - 24, y: center.y + 4))
            ctx.addLine(to: CGPoint(x: center.x - 5, y: center.y - 16))
            ctx.addLine(to: CGPoint(x: center.x + 26, y: center.y - 40))
            ctx.strokePath()

        case .clock:
            let r: CGFloat = 60
            ctx.setStrokeColor(accent)
            ctx.setLineWidth(14)
            ctx.strokeEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
            ctx.setLineCap(.round)
            ctx.setLineWidth(12)
            ctx.beginPath()
            ctx.move(to: CGPoint(x: center.x, y: center.y))
            ctx.addLine(to: CGPoint(x: center.x, y: center.y + 34))
            ctx.move(to: CGPoint(x: center.x, y: center.y))
            ctx.addLine(to: CGPoint(x: center.x + 26, y: center.y - 8))
            ctx.strokePath()
        }
    }

    // MARK: - Text (AppKit typesetting into the CG context)

    static func textSize(_ string: String, font: NSFont) -> CGSize {
        NSAttributedString(string: string, attributes: [.font: font]).size()
    }

    static func drawText(
        _ string: String, at point: CGPoint, font: NSFont, color: CGColor,
        in ctx: CGContext, canvas: (CGFloat, CGFloat)
    ) {
        let attributed = NSAttributedString(string: string, attributes: [
            .font: font,
            .foregroundColor: NSColor(cgColor: color) ?? .black,
        ])
        let nsContext = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsContext
        attributed.draw(at: point)
        NSGraphicsContext.restoreGraphicsState()
    }
}
