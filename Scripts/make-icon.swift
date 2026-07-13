// Generates the placeholder app icon (1024x1024): calm blue gradient +
// lightbulb glyph. Run: swift Scripts/make-icon.swift
import AppKit

let size = NSSize(width: 1024, height: 1024)
let image = NSImage(size: size)
image.lockFocus()

let rect = NSRect(origin: .zero, size: size)
let gradient = NSGradient(
    starting: NSColor(calibratedRed: 0.16, green: 0.32, blue: 0.52, alpha: 1),
    ending: NSColor(calibratedRed: 0.35, green: 0.57, blue: 0.78, alpha: 1)
)
gradient?.draw(in: rect, angle: -60)

let config = NSImage.SymbolConfiguration(pointSize: 520, weight: .medium)
if let symbol = NSImage(systemSymbolName: "lightbulb.max.fill", accessibilityDescription: nil)?
    .withSymbolConfiguration(config) {
    let tinted = NSImage(size: symbol.size)
    tinted.lockFocus()
    NSColor.white.set()
    let symbolRect = NSRect(origin: .zero, size: symbol.size)
    symbol.draw(in: symbolRect)
    symbolRect.fill(using: .sourceAtop)
    tinted.unlockFocus()
    let drawSize = NSSize(width: 560, height: 560 * symbol.size.height / symbol.size.width)
    tinted.draw(in: NSRect(
        x: (size.width - drawSize.width) / 2,
        y: (size.height - drawSize.height) / 2,
        width: drawSize.width,
        height: drawSize.height
    ))
}

image.unlockFocus()

guard let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    fatalError("PNG encode failed")
}
let out = URL(fileURLWithPath: "App/Assets.xcassets/AppIcon.appiconset/icon.png")
try! png.write(to: out)
print("wrote \(out.path)")
