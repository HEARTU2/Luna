import AppKit

// Draws the installer window background. Usage: make-dmg-background.swift <output folder>
guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("Usage: make-dmg-background.swift <output folder>\n".utf8))
    exit(2)
}
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let width: CGFloat = 680, height: CGFloat = 480

let ink = NSColor(red: 0.17, green: 0.15, blue: 0.33, alpha: 1)
let quiet = NSColor(red: 0.36, green: 0.34, blue: 0.50, alpha: 1)
let accent = NSColor(red: 0.40, green: 0.36, blue: 0.82, alpha: 1)

func text(_ string: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = ink,
          in rect: NSRect, alignment: NSTextAlignment = .left, lineSpacing: CGFloat = 3) {
    let style = NSMutableParagraphStyle()
    style.alignment = alignment
    style.lineSpacing = lineSpacing
    NSAttributedString(string: string, attributes: [
        .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: style,
    ]).draw(with: rect, options: [.usesLineFragmentOrigin])
}

func draw() {
    NSGradient(colors: [NSColor(red: 0.97, green: 0.96, blue: 1.0, alpha: 1),
                        NSColor(red: 0.91, green: 0.89, blue: 0.98, alpha: 1)])!
        .draw(in: NSRect(x: 0, y: 0, width: width, height: height), angle: 90)

    text("Install Luna", size: 28, weight: .semibold, in: NSRect(x: 0, y: 26, width: width, height: 36), alignment: .center)
    text("Drag Luna into your Applications folder.", size: 14, color: quiet,
         in: NSRect(x: 0, y: 66, width: width, height: 20), alignment: .center)

    // The arrow runs between the two icons, which Finder centers at y = 170.
    accent.setStroke()
    accent.setFill()
    let arrow = NSBezierPath()
    arrow.lineWidth = 4
    arrow.lineCapStyle = .round
    arrow.move(to: NSPoint(x: 268, y: 168))
    arrow.line(to: NSPoint(x: 394, y: 168))
    arrow.stroke()
    let head = NSBezierPath()
    head.move(to: NSPoint(x: 412, y: 168))
    head.line(to: NSPoint(x: 390, y: 154))
    head.line(to: NSPoint(x: 390, y: 182))
    head.close()
    head.fill()

    let panel = NSRect(x: 32, y: 308, width: 480, height: 150)
    let shape = NSBezierPath(roundedRect: panel, xRadius: 14, yRadius: 14)
    NSColor.white.withAlphaComponent(0.72).setFill()
    shape.fill()
    NSColor(red: 0.40, green: 0.36, blue: 0.82, alpha: 0.25).setStroke()
    shape.lineWidth = 1
    shape.stroke()

    text("The first time you open Luna", size: 13, weight: .semibold,
         in: NSRect(x: 52, y: 322, width: 440, height: 18))
    text("Apple hasn’t notarized Luna, so macOS asks you to approve it once.", size: 12, color: quiet,
         in: NSRect(x: 52, y: 343, width: 440, height: 18))
    let steps = [
        "1   Open Luna from Applications. When macOS blocks it, click Done.",
        "2   Open System Settings › Privacy & Security and click Open Anyway.",
        "3   Enter your password, then click Open.",
    ]
    for (index, step) in steps.enumerated() {
        text(step, size: 12, in: NSRect(x: 52, y: 368 + CGFloat(index) * 25, width: 440, height: 34))
    }
    text("Read the full guide", size: 12, weight: .medium, color: quiet,
         in: NSRect(x: 520, y: 322, width: 140, height: 18), alignment: .center)
}

func render(scale: CGFloat) throws -> Data {
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(width * scale), pixelsHigh: Int(height * scale),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { throw CocoaError(.fileWriteUnknown) }
    // Points, so a 2x bitmap reports 144 dpi and Finder treats it as the retina version.
    bitmap.size = NSSize(width: width, height: height)
    guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else { throw CocoaError(.fileWriteUnknown) }
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    // Flip the drawing so y counts down from the top, like Finder's icon positions.
    let cg = context.cgContext
    cg.translateBy(x: 0, y: height * scale)
    cg.scaleBy(x: scale, y: -scale)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
    draw()
    guard let data = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    return data
}

func renderPDF(to url: URL) throws {
    var box = CGRect(x: 0, y: 0, width: width, height: height)
    guard let cg = CGContext(url as CFURL, mediaBox: &box, nil) else { throw CocoaError(.fileWriteUnknown) }
    cg.beginPDFPage(nil)
    NSGraphicsContext.saveGraphicsState()
    cg.translateBy(x: 0, y: height)
    cg.scaleBy(x: 1, y: -1)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
    draw()
    NSGraphicsContext.restoreGraphicsState()
    cg.endPDFPage()
    cg.closePDF()
}

do {
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    // Finder sizes a bitmap background by its pixels and ignores its resolution, so a 2x image (or the
    // 2x half of a HiDPI TIFF) fills the window at twice its size. A PDF keeps its 680 x 480 point size
    // and stays sharp on every display. The PNG is kept for previews.
    try render(scale: 1).write(to: output.appendingPathComponent("background.png"))
    try renderPDF(to: output.appendingPathComponent("background.pdf"))
} catch {
    FileHandle.standardError.write(Data("Couldn’t draw the background: \(error)\n".utf8))
    exit(1)
}
