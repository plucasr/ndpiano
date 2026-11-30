// Kalla iOS icon generator — swift kalla.swift <out.png>
// Same DNA as the player icon (dark slab, red drawbar, red LED) but the
// piano keys become a 2x2 grid of scene tiles, one lit red = active scene.
import AppKit

let size = 1024
let bg = NSColor(calibratedRed: 0x12/255, green: 0x12/255, blue: 0x14/255, alpha: 1)
let red = NSColor(calibratedRed: 0xE6/255, green: 0, blue: 0, alpha: 1)
let tile = NSColor(calibratedRed: 0xF4/255, green: 0xF4/255, blue: 0xF6/255, alpha: 1)

let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                    bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

func fill(_ rect: CGRect, radius: CGFloat, color: NSColor) {
    ctx.setFillColor(color.cgColor)
    ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
    ctx.fillPath()
}

// Full-bleed background (iOS applies the squircle mask itself).
fill(CGRect(x: 0, y: 0, width: size, height: size), radius: 0, color: bg)

// Red drawbar on the left, echoing the player's icon. (CG origin = bottom-left.)
fill(CGRect(x: 192, y: 224, width: 72, height: 576), radius: 36, color: red)

// Scene tile grid, 2x2: top-left lit red (the active scene), rest off-white.
let t: CGFloat = 232, gap: CGFloat = 48
let xs: [CGFloat] = [320, 320 + t + gap]
let ys: [CGFloat] = [288, 288 + t + gap] // ys[1] = top row
for (col, x) in xs.enumerated() {
    for (row, y) in ys.enumerated() {
        let active = col == 0 && row == 1
        fill(CGRect(x: x, y: y, width: t, height: t), radius: 44, color: active ? red : tile)
    }
}

// Small red LED, same accent as the player's icon — sits on the second tile.
ctx.setFillColor(red.cgColor)
ctx.addEllipse(in: CGRect(x: xs[1] + 28, y: ys[1] + t - 60, width: 32, height: 32))
ctx.fillPath()

let image = ctx.makeImage()!
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/tmp/kalla-icon.png"
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(dest, image, nil)
CGImageDestinationFinalize(dest)
print("wrote \(out)")
