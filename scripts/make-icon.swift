// Draws VoiceFlow's icon from code — a "voice reactor": neon voice bars burning at the core
// of a holographic HUD ring, on a deep-space panel — and writes:
//   Resources/AppIcon.icns                 app icon (Finder, Dock, permission lists)
//   Resources/AppIcon.png                  512 px PNG for the README
//   Resources/MenuBarIcon.png / @2x.png    monochrome template for the menu bar
//   build/AppIcon.iconset/                 the individual PNGs (preview: icon_512x512@2x.png)
//
// Usage (from the repo root): swift scripts/make-icon.swift   — or: make icon
import AppKit

let canvas: CGFloat = 1024
let center = CGPoint(x: 512, y: 512)
let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

// Palette: deep space, neon cyan → electric violet → magenta.
let spaceTop = color(0x101A44)
let spaceBottom = color(0x03040E)
let neonCyan = color(0x22E8FF)
let neonViolet = color(0x8A5CFF)
let neonMagenta = color(0xFF3DDB)
let white = color(0xFFFFFF)
let black = color(0x000000)

/// Voice-bar heights (fraction of the full height), symmetric around the middle bar.
let barShape: [CGFloat] = [0.20, 0.38, 0.62, 0.86, 1.0, 0.86, 0.62, 0.38, 0.20]

func gradientColor(_ t: CGFloat) -> CGColor {
    // cyan → violet → magenta
    func mix(_ a: CGColor, _ b: CGColor, _ t: CGFloat) -> CGColor {
        let ca = a.components!, cb = b.components!
        return CGColor(
            srgbRed: ca[0] + (cb[0] - ca[0]) * t, green: ca[1] + (cb[1] - ca[1]) * t,
            blue: ca[2] + (cb[2] - ca[2]) * t, alpha: 1)
    }
    return t < 0.5 ? mix(neonCyan, neonViolet, t * 2) : mix(neonViolet, neonMagenta, (t - 0.5) * 2)
}

func point(angle degrees: CGFloat, radius: CGFloat) -> CGPoint {
    let a = degrees * .pi / 180
    return CGPoint(x: center.x + cos(a) * radius, y: center.y + sin(a) * radius)
}

/// Draws `body` with a neon glow: a wide soft halo, then a tighter one, then the shape itself.
func glow(_ ctx: CGContext, _ scale: CGFloat, _ tint: CGColor, radius: CGFloat, _ body: () -> Void) {
    for (blur, alpha) in [(radius, 0.9), (radius * 0.35, 1.0)] {
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: blur * scale, color: tint.copy(alpha: alpha))
        body()
        ctx.restoreGState()
    }
    body()
}

func renderAppIcon(pixels: Int) -> NSBitmapImageRep {
    let (rep, ctx) = makeBitmap(pixels, pixels)
    let scale = CGFloat(pixels) / canvas
    let small = pixels <= 64   // drop fine detail that would turn to mush
    ctx.scaleBy(x: scale, y: scale)
    ctx.translateBy(x: 0, y: canvas)
    ctx.scaleBy(x: 1, y: -1)
    ctx.setLineCap(.round)

    // macOS icon grid: 824×824 rounded square centered in 1024.
    let bodyRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let body = CGPath(roundedRect: bodyRect, cornerWidth: 185, cornerHeight: 185, transform: nil)

    // Drop shadow under the panel.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 26 * scale, color: color(0x000000, 0.45))
    ctx.addPath(body)
    ctx.setFillColor(spaceBottom)
    ctx.fillPath()
    ctx.restoreGState()

    // Panel: deep space with nebula light.
    ctx.saveGState()
    ctx.addPath(body)
    ctx.clip()
    let space = CGGradient(colorsSpace: srgb, colors: [spaceTop, spaceBottom] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(space, start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 924), options: [])
    for (hex, at, radius, alpha) in [
        (UInt32(0x22E8FF), CGPoint(x: 330, y: 300), CGFloat(420), CGFloat(0.22)),
        (UInt32(0xFF3DDB), CGPoint(x: 760, y: 780), CGFloat(380), CGFloat(0.20)),
        (UInt32(0x8A5CFF), center, CGFloat(300), CGFloat(0.30)),
    ] {
        let nebula = CGGradient(
            colorsSpace: srgb, colors: [color(hex, alpha), color(hex, 0)] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(nebula, startCenter: at, startRadius: 0, endCenter: at, endRadius: radius, options: [])
    }

    if !small {
        // Holographic grid floor.
        ctx.setStrokeColor(color(0x22E8FF, 0.07))
        ctx.setLineWidth(2)
        stride(from: CGFloat(100), through: 924, by: 64).forEach { v in
            ctx.move(to: CGPoint(x: v, y: 100)); ctx.addLine(to: CGPoint(x: v, y: 924))
            ctx.move(to: CGPoint(x: 100, y: v)); ctx.addLine(to: CGPoint(x: 924, y: v))
        }
        ctx.strokePath()

        // HUD corner brackets.
        ctx.setStrokeColor(color(0x22E8FF, 0.55))
        ctx.setLineWidth(8)
        let inset: CGFloat = 190, arm: CGFloat = 70
        for (x, y, dx, dy) in [(inset, inset, 1.0, 1.0), (1024 - inset, inset, -1.0, 1.0),
                               (inset, 1024 - inset, 1.0, -1.0), (1024 - inset, 1024 - inset, -1.0, -1.0)] {
            ctx.move(to: CGPoint(x: x, y: y + arm * dy))
            ctx.addLine(to: CGPoint(x: x, y: y))
            ctx.addLine(to: CGPoint(x: x + arm * dx, y: y))
        }
        ctx.strokePath()
    }

    // Glass rim.
    ctx.addPath(CGPath(roundedRect: bodyRect.insetBy(dx: 5, dy: 5), cornerWidth: 180, cornerHeight: 180, transform: nil))
    ctx.setStrokeColor(color(0x8FD8FF, 0.22))
    ctx.setLineWidth(6)
    ctx.strokePath()
    ctx.restoreGState()

    // Outer tick ring.
    if !small {
        ctx.setStrokeColor(color(0x22E8FF, 0.45))
        for i in 0..<72 {
            let major = i % 6 == 0
            let angle = CGFloat(i) * 5
            ctx.setLineWidth(major ? 6 : 3)
            ctx.move(to: point(angle: angle, radius: major ? 318 : 326))
            ctx.addLine(to: point(angle: angle, radius: 340))
            ctx.strokePath()
        }
    }

    // Main HUD ring: four neon arcs with gaps, gradient-tinted per quadrant.
    let ringRadius: CGFloat = 280
    let ringWidth: CGFloat = small ? 34 : 18
    let arcs: [(from: CGFloat, to: CGFloat, tint: CGColor)] = [
        (200, 250, neonCyan), (260, 340, neonCyan), (20, 160, neonMagenta), (170, 190, neonViolet), (350, 370, neonViolet),
    ]
    for arc in arcs {
        glow(ctx, scale, arc.tint, radius: small ? 10 : 34) {
            ctx.setStrokeColor(arc.tint)
            ctx.setLineWidth(ringWidth)
            ctx.addArc(center: center, radius: ringRadius,
                       startAngle: arc.from * .pi / 180, endAngle: arc.to * .pi / 180, clockwise: false)
            ctx.strokePath()
        }
    }

    // Inner dashed ring.
    if !small {
        ctx.saveGState()
        ctx.setStrokeColor(color(0xB9A6FF, 0.55))
        ctx.setLineWidth(5)
        ctx.setLineDash(phase: 0, lengths: [22, 16])
        ctx.addArc(center: center, radius: 222, startAngle: 0, endAngle: .pi * 2, clockwise: false)
        ctx.strokePath()
        ctx.restoreGState()
    }

    // Reactor core glow behind the bars.
    let core = CGGradient(
        colorsSpace: srgb,
        colors: [color(0xFFFFFF, 0.55), color(0x8A5CFF, 0.45), color(0x8A5CFF, 0)] as CFArray,
        locations: [0, 0.35, 1])!
    ctx.drawRadialGradient(core, startCenter: center, startRadius: 0, endCenter: center, endRadius: 210, options: [])

    // Voice bars.
    let barWidth: CGFloat = small ? 58 : 30
    let gap: CGFloat = small ? 42 : 16
    let maxHeight: CGFloat = 300
    let count = small ? 3 : barShape.count
    let shape = small ? [0.5, 1.0, 0.5] : barShape
    let total = CGFloat(count) * barWidth + CGFloat(count - 1) * gap
    for (i, h) in shape.enumerated() {
        let t = CGFloat(i) / CGFloat(count - 1)
        let tint = gradientColor(t)
        let height = max(barWidth, maxHeight * h)
        let x = center.x - total / 2 + CGFloat(i) * (barWidth + gap)
        let rect = CGRect(x: x, y: center.y - height / 2, width: barWidth, height: height)
        glow(ctx, scale, tint, radius: small ? 4 : 26) {
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil))
            ctx.setFillColor(tint)
            ctx.fillPath()
        }
        // Hot white center line: the "plasma" look.
        if !small {
            ctx.addPath(CGPath(
                roundedRect: rect.insetBy(dx: barWidth * 0.33, dy: barWidth * 0.33),
                cornerWidth: barWidth * 0.17, cornerHeight: barWidth * 0.17, transform: nil))
            ctx.setFillColor(color(0xFFFFFF, 0.75))
            ctx.fillPath()
        }
    }

    // Orbiting light on the ring.
    if !small {
        let orbit = point(angle: 315, radius: ringRadius)
        glow(ctx, scale, white, radius: 30) {
            ctx.setFillColor(white)
            ctx.fillEllipse(in: CGRect(x: orbit.x - 16, y: orbit.y - 16, width: 32, height: 32))
        }
    }
    return rep
}

/// Black-on-transparent glyph for the menu bar (used as a template image):
/// the HUD ring with the voice bars inside.
func renderMenuBarGlyph(pointWidth: CGFloat, pointHeight: CGFloat, pixelScale: CGFloat) -> NSBitmapImageRep {
    let (rep, ctx) = makeBitmap(Int(pointWidth * pixelScale), Int(pointHeight * pixelScale))
    rep.size = NSSize(width: pointWidth, height: pointHeight)
    ctx.scaleBy(x: pixelScale, y: pixelScale)
    let mid = CGPoint(x: pointWidth / 2, y: pointHeight / 2)
    let radius = pointHeight / 2 - 1.1
    ctx.setStrokeColor(black)
    ctx.setFillColor(black)
    ctx.setLineCap(.round)
    ctx.setLineWidth(1.5)
    // Ring with two gaps, like the app icon's HUD arcs.
    for (from, to) in [(CGFloat(25), CGFloat(155)), (CGFloat(205), CGFloat(335))] {
        ctx.addArc(center: mid, radius: radius, startAngle: from * .pi / 180, endAngle: to * .pi / 180, clockwise: false)
        ctx.strokePath()
    }
    // Five bars inside.
    let heights: [CGFloat] = [0.30, 0.62, 0.92, 0.62, 0.30]
    let barWidth: CGFloat = 1.6, gap: CGFloat = 1.15
    let total = CGFloat(heights.count) * barWidth + CGFloat(heights.count - 1) * gap
    for (i, h) in heights.enumerated() {
        let height = max(barWidth, (radius * 2 - 3) * h)
        let rect = CGRect(x: mid.x - total / 2 + CGFloat(i) * (barWidth + gap), y: mid.y - height / 2,
                          width: barWidth, height: height)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil))
        ctx.fillPath()
    }
    return rep
}

func makeBitmap(_ width: Int, _ height: Int) -> (NSBitmapImageRep, CGContext) {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    context.interpolationQuality = .high
    context.setShouldAntialias(true)
    return (rep, context)
}

func writePNG(_ rep: NSBitmapImageRep, to url: URL) throws {
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "make-icon", code: 1, userInfo: [NSLocalizedDescriptionKey: "PNG encoding failed"])
    }
    try data.write(to: url)
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let resources = root.appendingPathComponent("Resources")
let iconset = root.appendingPathComponent("build/AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

for base in [16, 32, 128, 256, 512] {
    try writePNG(renderAppIcon(pixels: base), to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try writePNG(renderAppIcon(pixels: base * 2), to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", resources.appendingPathComponent("AppIcon.icns").path]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else {
    print("iconutil failed (\(iconutil.terminationStatus))")
    exit(1)
}

// A plain PNG of the icon for the README (GitHub can't render .icns).
try writePNG(renderAppIcon(pixels: 512), to: resources.appendingPathComponent("AppIcon.png"))

try writePNG(renderMenuBarGlyph(pointWidth: 18, pointHeight: 18, pixelScale: 1),
             to: resources.appendingPathComponent("MenuBarIcon.png"))
try writePNG(renderMenuBarGlyph(pointWidth: 18, pointHeight: 18, pixelScale: 2),
             to: resources.appendingPathComponent("MenuBarIcon@2x.png"))

print("✔ Resources/AppIcon.icns, Resources/AppIcon.png, Resources/MenuBarIcon.png, Resources/MenuBarIcon@2x.png")
print("  preview: build/AppIcon.iconset/icon_512x512@2x.png")
