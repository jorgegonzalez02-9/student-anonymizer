// Genera Resources/AppIcon.icns. Uso: swift scripts/make_icon.swift
import AppKit

let size: CGFloat = 1024
let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()

let inset: CGFloat = 100
let rect = NSRect(x: inset, y: inset, width: size - 2 * inset, height: size - 2 * inset)
let path = NSBezierPath(roundedRect: rect, xRadius: 185, yRadius: 185)
NSGradient(colors: [NSColor(red: 0.20, green: 0.42, blue: 0.95, alpha: 1),
                    NSColor(red: 0.36, green: 0.22, blue: 0.80, alpha: 1)])!
    .draw(in: path, angle: -60)

func symbol(_ name: String, points: CGFloat, color: NSColor) -> NSImage {
    let cfg = NSImage.SymbolConfiguration(pointSize: points, weight: .semibold)
        .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
    return NSImage(systemSymbolName: name, accessibilityDescription: nil)!.withSymbolConfiguration(cfg)!
}

let cap = symbol("graduationcap.fill", points: 400, color: .white)
cap.draw(in: NSRect(x: (size - cap.size.width) / 2 - 40, y: (size - cap.size.height) / 2 + 40,
                    width: cap.size.width, height: cap.size.height))

let badgeRect = NSRect(x: 560, y: 190, width: 300, height: 300)
NSColor.white.setFill()
NSBezierPath(ovalIn: badgeRect).fill()
let lock = symbol("lock.fill", points: 150, color: NSColor(red: 0.30, green: 0.30, blue: 0.85, alpha: 1))
lock.draw(in: NSRect(x: badgeRect.midX - lock.size.width / 2, y: badgeRect.midY - lock.size.height / 2,
                     width: lock.size.width, height: lock.size.height))
img.unlockFocus()

let fm = FileManager.default
let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? fm.removeItem(at: iconset)
try! fm.createDirectory(at: iconset, withIntermediateDirectories: true)

func png(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    img.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for s in [16, 32, 128, 256, 512] {
    try! png(s).write(to: iconset.appendingPathComponent("icon_\(s)x\(s).png"))
    try! png(s * 2).write(to: iconset.appendingPathComponent("icon_\(s)x\(s)@2x.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", "Resources/AppIcon.icns"]
try! p.run()
p.waitUntilExit()
print(p.terminationStatus == 0 ? "Icono creado en Resources/AppIcon.icns" : "Error al crear el icono")
