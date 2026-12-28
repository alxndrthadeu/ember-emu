// Frames the raw pictures of Ember for Mac (scripts/mac-screenshots.sh)
// for the App Store, in the look of the iPhone ones
// (scripts/compose-screenshots.swift): headline in SF Pro Rounded, the
// app's palette, pixel sparks, the window, and an iPhone where it plays
// a part.
//
// Usage: swift scripts/compose-mac-screenshots.swift <raw dir> <out dir> [lang ...]
// Output: <out dir>/<store locale>/NN-name.png, 2880×1800, no alpha:
// the folders fastlane sends (marketing/mac-store).

import AppKit

let W: CGFloat = 2880, H: CGFloat = 1800
let cream: UInt32 = 0xF4E9D8, night: UInt32 = 0x1E1814, ink: UInt32 = 0x2B211C
let storeLocale = ["en": "en-US", "pt-BR": "pt-BR"]

enum Phone { case none, landscape, portrait }

struct Slide {
    let window: String, phone: Phone, name: String
    let background: [UInt32], ink: UInt32, soft: UInt32
    let text: [String: (String, String)]
}

let slides: [Slide] = [
    Slide(window: "talk", phone: .none, name: "01-mac", background: [0xC83A1E, 0xEE6A2A], ink: cream, soft: 0xFBE3C8, text: [
        "pt-BR": ("Seus RPGs clássicos no Mac", "Jogos de RPG Maker XP, VX e VX Ace, cada um na sua janela"),
        "en": ("Classic RPGs on your Mac", "RPG Maker XP, VX and VX Ace games, each in its own window")]),
    Slide(window: "title", phone: .landscape, name: "02-controller", background: [0x3A2F28, night], ink: cream, soft: 0xB9A794, text: [
        "pt-BR": ("Seu iPhone vira o controle", "Abra o jogo no Mac e toque em Controlar"),
        "en": ("Your iPhone is the controller", "Open a game on the Mac and tap Control")]),
    Slide(window: "talk", phone: .portrait, name: "03-icloud", background: [0x2E8C83, 0x1D5E58], ink: cream, soft: 0xCFEDE9, text: [
        "pt-BR": ("Comece no iPhone, continue no Mac", "Os saves vão pelo iCloud sozinhos"),
        "en": ("Start on iPhone, continue on Mac", "Your saves travel through iCloud on their own")]),
    Slide(window: "library", phone: .none, name: "04-library", background: [cream, 0xEADBC3], ink: ink, soft: 0x6E5B4E, text: [
        "pt-BR": ("Sua estante em tela grande", "Solte um .zip, .rar, .7z ou uma pasta e jogue"),
        "en": ("Your shelf on a bigger screen", "Drop in a .zip, .rar, .7z or folder and play")]),
    Slide(window: "menu", phone: .none, name: "05-save", background: [0xF7B538, 0xEE6A2A], ink: ink, soft: 0x4A2A18, text: [
        "pt-BR": ("Jogue no seu ritmo", "Estados salvos, avanço até 5x, teclado ou controle"),
        "en": ("Play at your own pace", "Save states, up to 5x speed, keyboard or controller")]),
]

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func rounded(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
    let base = NSFont.systemFont(ofSize: size, weight: weight)
    return NSFont(descriptor: base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor, size: size) ?? base
}

func load(_ path: String) -> CGImage? {
    NSImage(contentsOfFile: path)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
}

func drawText(_ text: String, font: NSFont, color ink: NSColor, top: CGFloat) -> CGFloat {
    let line = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: ink])
    let size = line.size()
    line.draw(at: NSPoint(x: (W - size.width) / 2, y: top - size.height))
    return top - size.height
}

/// A picture with a shadow; `bezel` > 0 draws an iPhone around it.
func place(_ image: CGImage, in rect: CGRect, radius: CGFloat, bezel: CGFloat, _ ctx: CGContext) {
    let body = rect.insetBy(dx: -bezel, dy: -bezel)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -24), blur: 70, color: color(0x000000, 0.45).cgColor)
    ctx.addPath(CGPath(roundedRect: body, cornerWidth: radius + bezel, cornerHeight: radius + bezel, transform: nil))
    ctx.setFillColor(color(0x15100D).cgColor)
    ctx.fillPath()
    ctx.restoreGState()
    if bezel > 0 {
        ctx.addPath(CGPath(roundedRect: body.insetBy(dx: 2, dy: 2), cornerWidth: radius + bezel, cornerHeight: radius + bezel, transform: nil))
        ctx.setStrokeColor(color(0x5A4A40).cgColor)
        ctx.setLineWidth(4)
        ctx.strokePath()
    }
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
    ctx.clip()
    ctx.interpolationQuality = .high
    ctx.draw(image, in: rect)
    ctx.restoreGState()
}

func compose(_ slide: Slide, lang: String, raw: String, out: String) throws {
    guard let (title, subtitle) = slide.text[lang], let locale = storeLocale[lang],
          let window = load("\(raw)/\(lang)/\(slide.window).png") else { return print("missing \(lang)/\(slide.window).png") }
    let ctx = CGContext(data: nil, width: Int(W), height: Int(H), bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)

    let space = CGColorSpaceCreateDeviceRGB()
    ctx.drawLinearGradient(CGGradient(colorsSpace: space, colors: slide.background.map { color($0).cgColor } as CFArray, locations: nil)!,
                           start: CGPoint(x: 0, y: H), end: .zero, options: [])
    let middle = CGPoint(x: W / 2, y: H * 0.4)
    ctx.drawRadialGradient(CGGradient(colorsSpace: space, colors: [color(0xF7B538, 0.3).cgColor, color(0xF7B538, 0).cgColor] as CFArray, locations: nil)!,
                           startCenter: middle, startRadius: 0, endCenter: middle, endRadius: W * 0.5, options: [])
    var seed: UInt64 = 7
    func next() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(seed >> 33) / CGFloat(1 << 31) }
    for i in 0..<22 {
        let size: CGFloat = [10, 14, 18][i % 3]
        ctx.setFillColor(color(0xF7B538, 0.45).cgColor)
        ctx.fill(CGRect(x: (next() * W / 4).rounded() * 4, y: (next() * H / 4).rounded() * 4, width: size, height: size))
    }

    var top = drawText(title, font: rounded(136, .bold), color: color(slide.ink), top: H - 90)
    top = drawText(subtitle, font: rounded(62, .medium), color: color(slide.soft), top: top - 6) - 70

    // The window, whole, under the text.
    let height = top - 90
    let size = CGSize(width: height * CGFloat(window.width) / CGFloat(window.height), height: height)
    var frame = CGRect(x: (W - size.width) / 2, y: 90, width: size.width, height: height)
    let radius = 26 * height / (CGFloat(window.height) / 2) * 0.62
    switch slide.phone {
    case .none:
        place(window, in: frame, radius: radius, bezel: 0, ctx)
    case .landscape:
        guard let phone = load("\(raw)/\(lang)/controller.png") else { return print("missing \(lang)/controller.png") }
        frame.origin.x = 170
        place(window, in: frame, radius: radius, bezel: 0, ctx)
        let width: CGFloat = 1330, tall = width * CGFloat(phone.height) / CGFloat(phone.width)
        place(phone, in: CGRect(x: W - width - 130, y: 150, width: width, height: tall), radius: 84, bezel: 20, ctx)
    case .portrait:
        guard let phone = load("\(raw)/\(lang)/phone.png") else { return print("missing \(lang)/phone.png") }
        let tall = height - 40, width = tall * CGFloat(phone.width) / CGFloat(phone.height)
        let total = size.width + 110 + width
        frame.origin.x = (W - total) / 2 + width + 110
        place(window, in: frame, radius: radius, bezel: 0, ctx)
        place(phone, in: CGRect(x: (W - total) / 2, y: 110, width: width, height: tall), radius: 78, bezel: 20, ctx)
    }

    let url = URL(fileURLWithPath: "\(out)/\(locale)/\(slide.name).png")
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard let image = ctx.makeImage(),
          let file = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
    CGImageDestinationAddImage(file, image, nil)
    CGImageDestinationFinalize(file)
    print("  \(locale)/\(slide.name).png")
}

let args = CommandLine.arguments
guard args.count >= 3 else {
    print("usage: swift compose-mac-screenshots.swift <raw dir> <out dir> [lang ...]")
    exit(1)
}
for lang in args.count > 3 ? Array(args[3...]) : ["pt-BR", "en"] {
    for slide in slides { try compose(slide, lang: lang, raw: args[1], out: args[2]) }
}
