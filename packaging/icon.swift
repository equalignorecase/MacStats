import AppKit

let output = CommandLine.arguments[1]
let types = [16: ["icp4", "ic11"], 32: ["icp5", "ic12"], 128: ["ic07", "ic13"],
             256: ["ic08", "ic14"], 512: ["ic09", "ic10"]]
var chunks = Data()

func appendLength(_ length: Int, to data: inout Data) {
    var value = UInt32(length).bigEndian
    withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
}
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let n = size * scale
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else { exit(1) }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let unit = CGFloat(n) / 100
        NSColor(calibratedRed: 0.09, green: 0.16, blue: 0.20, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: 8 * unit, y: 8 * unit, width: 84 * unit, height: 84 * unit),
                     xRadius: 19 * unit, yRadius: 19 * unit).fill()
        let trace = NSBezierPath()
        trace.move(to: NSPoint(x: 23 * unit, y: 44 * unit))
        for (x, y) in [(37, 44), (45, 65), (55, 33), (63, 52), (77, 52)] {
            trace.line(to: NSPoint(x: CGFloat(x) * unit, y: CGFloat(y) * unit))
        }
        trace.lineWidth = 6 * unit
        trace.lineCapStyle = .round
        trace.lineJoinStyle = .round
        NSColor(calibratedRed: 0.40, green: 0.86, blue: 0.78, alpha: 1).setStroke()
        trace.stroke()
        NSGraphicsContext.restoreGraphicsState()
        guard let data = bitmap.representation(using: .png, properties: [:]) else { exit(1) }
        guard let codes = types[size] else { exit(1) }
        chunks.append(contentsOf: codes[scale - 1].utf8)
        appendLength(8 + data.count, to: &chunks)
        chunks.append(data)
    }
}
var icon = Data("icns".utf8)
appendLength(8 + chunks.count, to: &icon)
icon.append(chunks)
try icon.write(to: URL(fileURLWithPath: output))
