import AppKit
import SwiftUI

struct AppIconGenerator {
    static func run(outputICNSPath: String) throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("StayAwakeIcon_\(UUID().uuidString)", isDirectory: true)
        let iconsetDir = tempDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)
        try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let specs: [(String, CGFloat)] = [
            ("icon_16x16.png", 16),
            ("icon_16x16@2x.png", 32),
            ("icon_32x32.png", 32),
            ("icon_32x32@2x.png", 64),
            ("icon_128x128.png", 128),
            ("icon_128x128@2x.png", 256),
            ("icon_256x256.png", 256),
            ("icon_256x256@2x.png", 512),
            ("icon_512x512.png", 512),
            ("icon_512x512@2x.png", 1024)
        ]

        for (filename, size) in specs {
            let pngData = renderIconPNG(size: size)
            let url = iconsetDir.appendingPathComponent(filename)
            try pngData.write(to: url)
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
        proc.arguments = ["-c", "icns", iconsetDir.path, "-o", outputICNSPath]
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            throw NSError(domain: "AppIconGenerator", code: Int(proc.terminationStatus))
        }
    }

    private static func renderIconPNG(size: CGFloat) -> Data {
        let intSize = Int(size)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: intSize,
            pixelsHigh: intSize,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            fatalError("Failed to create bitmap rep")
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

        let rect = NSRect(x: 0, y: 0, width: size, height: size)
        let inset = size * 0.08
        let cardRect = rect.insetBy(dx: inset, dy: inset)
        let cornerRadius = cardRect.width * 0.225

        let squirclePath = NSBezierPath(roundedRect: cardRect, xRadius: cornerRadius, yRadius: cornerRadius)

        // Deep sleek gradient background
        let bgGradient = NSGradient(colors: [
            NSColor(calibratedRed: 0.07, green: 0.13, blue: 0.18, alpha: 1.0),
            NSColor(calibratedRed: 0.04, green: 0.07, blue: 0.11, alpha: 1.0)
        ])!
        bgGradient.draw(in: squirclePath, angle: -55)

        // Subtle emerald/teal ambient glow inside squircle
        NSGraphicsContext.saveGraphicsState()
        squirclePath.addClip()
        let glowCenter = NSPoint(x: cardRect.midX, y: cardRect.midY + cardRect.height * 0.06)
        let glowGradient = NSGradient(colors: [
            NSColor(calibratedRed: 0.18, green: 0.85, blue: 0.62, alpha: 0.42),
            NSColor(calibratedRed: 0.10, green: 0.56, blue: 0.84, alpha: 0.14),
            NSColor.clear
        ])!
        glowGradient.draw(fromCenter: glowCenter, radius: 0, toCenter: glowCenter, radius: cardRect.width * 0.52, options: [])
        NSGraphicsContext.restoreGraphicsState()

        // Crisp inner glass border
        NSColor.white.withAlphaComponent(0.22).setStroke()
        squirclePath.lineWidth = max(1.0, size * 0.015)
        squirclePath.stroke()

        // SF Symbol center glyph
        let symConfig = NSImage.SymbolConfiguration(pointSize: size * 0.36, weight: .semibold)
        if let symbol = NSImage(systemSymbolName: "cup.and.saucer.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(symConfig) {
            let tinted = NSImage(size: symbol.size, flipped: false) { drawRect in
                symbol.draw(in: drawRect)
                let symGrad = NSGradient(colors: [
                    NSColor(calibratedRed: 0.32, green: 0.94, blue: 0.72, alpha: 1.0),
                    NSColor(calibratedRed: 0.25, green: 0.74, blue: 0.96, alpha: 1.0)
                ])!
                NSGraphicsContext.current?.cgContext.setBlendMode(.sourceAtop)
                symGrad.draw(in: drawRect, angle: -45)
                return true
            }
            let symSize = tinted.size
            let drawOrigin = NSPoint(
                x: (size - symSize.width) / 2,
                y: (size - symSize.height) / 2
            )
            tinted.draw(at: drawOrigin, from: .zero, operation: .sourceOver, fraction: 1.0)
        }

        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:]) ?? Data()
    }
}

let args = CommandLine.arguments
guard args.count >= 2 else {
    fputs("Usage: swift generate-icon.swift <output.icns>\n", stderr)
    exit(1)
}
try AppIconGenerator.run(outputICNSPath: args[1])
