import AppKit
let directory = URL(fileURLWithPath: ".cache/NOCA.iconset")
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
for base in [16,32,128,256,512] {
    for scale in [1,2] {
        let n = CGFloat(base * scale)
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(n), pixelsHigh: Int(n), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let box = NSRect(x: n*0.085, y: n*0.085, width: n*0.83, height: n*0.83)
        let path = NSBezierPath(roundedRect: box, xRadius: n*0.19, yRadius: n*0.19)
        NSGradient(starting: NSColor(srgbRed: 0.05, green: 0.82, blue: 0.64, alpha: 1), ending: NSColor(srgbRed: 0.0, green: 0.23, blue: 0.27, alpha: 1))!.draw(in: path, angle: -65)
        NSColor.white.setFill()
        for (i,h) in [0.13,0.31,0.51,0.23,0.39,0.24,0.11].enumerated() {
            let rect = NSRect(x: n*(0.47+CGFloat(i-3)*0.084), y: n*(1-h)/2, width: n*0.06, height: n*h)
            NSBezierPath(roundedRect: rect, xRadius: n*0.03, yRadius: n*0.03).fill()
        }
        let name = "icon_\(base)x\(base)" + (scale == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(name))
    }
}
