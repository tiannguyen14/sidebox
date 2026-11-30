// Vẽ icon app: khối lập phương 3D isometric, mỗi ô một màu (mỗi ô = một app).
//   swift tools/make_icon.swift <out.iconset>   -> bộ PNG cho iconutil
//   swift tools/make_icon.swift <preview.png>   -> 1 ảnh 1024px để xem trước
import Cocoa

let cos30: CGFloat = 0.8660254

func rgb(_ hex: UInt32) -> (CGFloat, CGFloat, CGFloat) {
    (CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255, CGFloat(hex & 0xFF) / 255)
}

func color(_ c: (CGFloat, CGFloat, CGFloat), shade: CGFloat, mixWhite: CGFloat = 0, alpha: CGFloat = 1) -> CGColor {
    func ch(_ v: CGFloat) -> CGFloat { min(1, (v * shade) * (1 - mixWhite) + mixWhite) }
    return CGColor(srgbRed: ch(c.0), green: ch(c.1), blue: ch(c.2), alpha: alpha)
}

// Bảng màu các ô (cố định để icon luôn giống nhau)
let palette: [UInt32] = [
    0xFF453A, 0xFF9F0A, 0xFFD60A, 0x30D158, 0x40C8E0, 0x0A84FF, 0x5E5CE6, 0xBF5AF2, 0xFF375F,
]
let stickerColors: [[Int]] = [
    // mặt trên
    [5, 4, 7, 0, 2, 5, 3, 8, 1],
    // mặt trái
    [0, 8, 1, 2, 6, 0, 7, 3, 5],
    // mặt phải
    [3, 5, 4, 6, 1, 7, 2, 0, 8],
]

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let cg = NSGraphicsContext.current!.cgContext
    cg.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)  // thiết kế trên lưới 1024
    let space = CGColorSpace(name: CGColorSpace.sRGB)!

    // ---------- nền squircle ----------
    let bgRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let bg = CGPath(roundedRect: bgRect, cornerWidth: 186, cornerHeight: 186, transform: nil)
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: CGColor(gray: 0, alpha: 0.35))
    cg.addPath(bg)
    cg.setFillColor(CGColor(srgbRed: 0.85, green: 0.12, blue: 0.10, alpha: 1))
    cg.fillPath()
    cg.restoreGState()

    cg.saveGState()
    cg.addPath(bg)
    cg.clip()
    let bgGrad = CGGradient(colorsSpace: space, colors: [
        CGColor(srgbRed: 1.00, green: 0.40, blue: 0.33, alpha: 1),
        CGColor(srgbRed: 0.80, green: 0.08, blue: 0.07, alpha: 1),
    ] as CFArray, locations: [0, 1])!
    cg.drawLinearGradient(bgGrad, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    // quầng sáng sau khối
    let glow = CGGradient(colorsSpace: space, colors: [
        CGColor(srgbRed: 1.0, green: 0.85, blue: 0.75, alpha: 0.35),
        CGColor(srgbRed: 1.0, green: 0.85, blue: 0.75, alpha: 0),
    ] as CFArray, locations: [0, 1])!
    cg.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 560), startRadius: 0,
                          endCenter: CGPoint(x: 512, y: 560), endRadius: 400, options: [])
    // bóng đổ của khối trên "sàn"
    let floor = CGGradient(colorsSpace: space, colors: [
        CGColor(srgbRed: 0.35, green: 0, blue: 0, alpha: 0.6), CGColor(srgbRed: 0.35, green: 0, blue: 0, alpha: 0),
    ] as CFArray, locations: [0, 1])!
    cg.saveGState()
    cg.translateBy(x: 512, y: 168)
    cg.scaleBy(x: 1, y: 0.2)
    cg.drawRadialGradient(floor, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 340, options: [])
    cg.restoreGState()
    cg.restoreGState()

    // viền sáng mảnh của nền
    cg.saveGState()
    cg.addPath(CGPath(roundedRect: bgRect.insetBy(dx: 1.5, dy: 1.5), cornerWidth: 185, cornerHeight: 185, transform: nil))
    cg.setStrokeColor(CGColor(gray: 1, alpha: 0.22))
    cg.setLineWidth(3)
    cg.strokePath()
    cg.restoreGState()

    // ---------- khối lập phương ----------
    let c = CGPoint(x: 512, y: 498)
    let a: CGFloat = 322
    let T = CGPoint(x: c.x, y: c.y + a)
    let R = CGPoint(x: c.x + a * cos30, y: c.y + a / 2)
    let L = CGPoint(x: c.x - a * cos30, y: c.y + a / 2)
    let RD = CGPoint(x: c.x + a * cos30, y: c.y - a / 2)
    let LD = CGPoint(x: c.x - a * cos30, y: c.y - a / 2)
    let B = CGPoint(x: c.x, y: c.y - a)

    // thân khối (đen), viền bo tròn để góc mềm
    let hex = CGMutablePath()
    hex.addLines(between: [T, R, RD, B, LD, L])
    hex.closeSubpath()
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: CGColor(srgbRed: 0.3, green: 0, blue: 0, alpha: 0.55))
    cg.addPath(hex)
    cg.setFillColor(CGColor(srgbRed: 0.52, green: 0.05, blue: 0.04, alpha: 1))
    cg.setStrokeColor(CGColor(srgbRed: 0.52, green: 0.05, blue: 0.04, alpha: 1))
    cg.setLineWidth(40)
    cg.setLineJoin(.round)
    cg.drawPath(using: .fillStroke)
    cg.restoreGState()

    // (gốc, cạnh u, cạnh v, độ sáng mặt)
    let faces: [(CGPoint, CGPoint, CGPoint, CGFloat)] = [
        (c, CGPoint(x: R.x - c.x, y: R.y - c.y), CGPoint(x: L.x - c.x, y: L.y - c.y), 1.0),         // trên
        (B, CGPoint(x: LD.x - B.x, y: LD.y - B.y), CGPoint(x: c.x - B.x, y: c.y - B.y), 1.0),      // trái
        (B, CGPoint(x: RD.x - B.x, y: RD.y - B.y), CGPoint(x: c.x - B.x, y: c.y - B.y), 1.0),      // phải
    ]
    // mặt trên trắng, 2 mặt bên ửng hồng đậm dần => khối nổi 3D trên nền đỏ
    let faceColors: [UInt32] = [0xFFFFFF, 0xFFE2DE, 0xE48F87]
    let gap: CGFloat = 0.03
    for (fi, f) in faces.enumerated() {
        var t = CGAffineTransform(a: f.1.x, b: f.1.y, c: f.2.x, d: f.2.y, tx: f.0.x, ty: f.0.y)
        for j in 0..<3 {
            for i in 0..<3 {
                let x = CGFloat(i) / 3 + gap
                let y = CGFloat(j) / 3 + gap
                let w = 1.0 / 3 - 2 * gap
                let rect = CGRect(x: x, y: y, width: w, height: w)
                let path = CGPath(roundedRect: rect, cornerWidth: 0.055, cornerHeight: 0.055, transform: &t)
                let base = rgb(faceColors[fi])

                cg.saveGState()
                cg.addPath(path)
                cg.clip()
                cg.concatenate(t)
                let g = CGGradient(colorsSpace: space, colors: [
                    color(base, shade: f.3, mixWhite: 0.28),
                    color(base, shade: f.3),
                    color(base, shade: f.3 * 0.82),
                ] as CFArray, locations: [0, 0.55, 1])!
                // sáng ở phía "trên" của mỗi mặt
                let hi = fi == 0 ? CGPoint(x: x + w, y: y + w) : CGPoint(x: x, y: y + w)
                let lo = fi == 0 ? CGPoint(x: x, y: y) : CGPoint(x: x + w, y: y)
                cg.drawLinearGradient(g, start: hi, end: lo, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                // vệt bóng loáng
                let gloss = CGGradient(colorsSpace: space, colors: [
                    CGColor(gray: 1, alpha: fi == 0 ? 0.35 : 0.22), CGColor(gray: 1, alpha: 0),
                ] as CFArray, locations: [0, 1])!
                cg.drawLinearGradient(gloss, start: CGPoint(x: x, y: y + w), end: CGPoint(x: x, y: y + w * 0.45), options: [])
                cg.restoreGState()
            }
        }
    }

    // cạnh sáng của khối (tạo cảm giác 3D)
    cg.saveGState()
    cg.setLineCap(.round)
    cg.setStrokeColor(CGColor(gray: 1, alpha: 0.45))
    cg.setLineWidth(5)
    cg.move(to: L); cg.addLine(to: c); cg.addLine(to: R)
    cg.strokePath()
    cg.setStrokeColor(CGColor(gray: 1, alpha: 0.12))
    cg.move(to: c); cg.addLine(to: B)
    cg.strokePath()
    cg.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
if out.pathExtension.lowercased() == "png" {
    try! render(1024).write(to: out)
} else {
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    for base in [16, 32, 128, 256, 512] {
        try! render(base).write(to: out.appendingPathComponent("icon_\(base)x\(base).png"))
        try! render(base * 2).write(to: out.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
    }
}
