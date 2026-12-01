// Renders the RenameConvert app icon and packs it into Assets/AppIcon.icns.
// Run from the project root:  swift Assets/make_icon.swift
// Requires only the Command Line Tools (AppKit + sips + iconutil).
//
// The glyph comes from Assets/AppGlyph.png, which is rasterised from the same SVG that the
// menu bar uses (Assets/MenuBarIcon.svg, lucide "repeat"). To change the artwork, replace the
// SVG and run, from the project root:
//   magick -background none -density 1200 Assets/MenuBarIcon.svg -resize 18x18 Assets/MenuBarIcon.png
//   magick -background none -density 2400 Assets/MenuBarIcon.svg -resize 36x36 Assets/MenuBarIcon@2x.png
//   magick -background none -density 2400 Assets/MenuBarIcon.svg -resize 560x560 -fill white -colorize 100% Assets/AppGlyph.png
//   swift Assets/make_icon.swift

import AppKit

let size = 1024.0
let inset = 100.0
let body = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)

let canvas = NSImage(size: NSSize(width: size, height: size))
canvas.lockFocus()
NSColor.clear.setFill()
NSRect(x: 0, y: 0, width: size, height: size).fill()

let shape = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
shape.addClip()
NSGradient(
    starting: NSColor(srgbRed: 0.16, green: 0.28, blue: 0.95, alpha: 1),
    ending: NSColor(srgbRed: 0.36, green: 0.58, blue: 1.00, alpha: 1)
)?.draw(in: body, angle: 90)
NSGradient(
    starting: NSColor(white: 1, alpha: 0.22),
    ending: NSColor(white: 1, alpha: 0)
)?.draw(in: body, angle: -90)

let glyphURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent("Assets/AppGlyph.png")
if let glyph = NSImage(contentsOf: glyphURL) {
    let source = glyph.size
    let scale = min(520 / source.width, 520 / source.height)
    let drawn = NSSize(width: source.width * scale, height: source.height * scale)
    glyph.draw(in: NSRect(
        x: body.midX - drawn.width / 2,
        y: body.midY - drawn.height / 2,
        width: drawn.width,
        height: drawn.height
    ))
} else {
    FileHandle.standardError.write(Data("AppGlyph.png is missing — see the header comment.\n".utf8))
}
canvas.unlockFocus()

guard let tiff = canvas.tiffRepresentation,
      let bitmap = NSBitmapImageRep(data: tiff),
      let png = bitmap.representation(using: .png, properties: [:]) else {
    FileHandle.standardError.write(Data("Could not render the icon.\n".utf8))
    exit(1)
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let iconset = root.appendingPathComponent("build/AppIcon.iconset")
let icns = root.appendingPathComponent("Assets/AppIcon.icns")
try? FileManager.default.removeItem(at: iconset)
try? FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
try png.write(to: iconset.appendingPathComponent("icon_512x512@2x.png"))

func run(_ tool: String, _ arguments: [String]) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = arguments
    try? process.run()
    process.waitUntilExit()
    if process.terminationStatus != 0 {
        FileHandle.standardError.write(Data("\(tool) failed\n".utf8))
        exit(1)
    }
}

for (name, pixels) in [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256),
    ("icon_256x256@2x", 512), ("icon_512x512", 512)
] {
    let destination = iconset.appendingPathComponent("\(name).png")
    try? FileManager.default.copyItem(at: iconset.appendingPathComponent("icon_512x512@2x.png"), to: destination)
    run("/usr/bin/sips", ["-z", "\(pixels)", "\(pixels)", destination.path, "--out", destination.path])
}

run("/usr/bin/iconutil", ["-c", "icns", iconset.path, "-o", icns.path])
try? FileManager.default.removeItem(at: iconset)
print("✓ \(icns.path)")
