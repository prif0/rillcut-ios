import UIKit

extension UIColor {
    convenience init(rgb: String) {
        let code = UInt64(rgb, radix: 16) ?? 0xFFFFFF
        self.init(
            red: CGFloat((code >> 16) & 255) / 255, green: CGFloat((code >> 8) & 255) / 255,
            blue: CGFloat(code & 255) / 255, alpha: 1)
    }
}
final class CaptionArt {
    private let cache = NSCache<NSString, UIImage>()
    init() {
        cache.totalCostLimit = 32 * 1024 * 1024
        cache.countLimit = 90
    }
    private func font(size: CGFloat, weight: UIFont.Weight, design: String) -> UIFont {
        let system = UIFont.systemFont(ofSize: size, weight: weight)
        let style: UIFontDescriptor.SystemDesign
        switch design {
        case "Rounded": style = .rounded
        case "Serif": style = .serif
        case "Mono": style = .monospaced
        default: style = .default
        }
        return UIFont(descriptor: system.fontDescriptor.withDesign(style) ?? system.fontDescriptor, size: size)
    }
    func title(_ text: String, size: CGFloat, color: String, width: CGFloat, emoji: Bool) -> UIImage {
        let key = "t|\(size)|\(color)|\(width)|\(emoji)|\(text)" as NSString
        if let result = cache.object(forKey: key) { return result }
        let string = NSAttributedString(
            string: text,
            attributes: [
                .font: font(size: size, weight: .heavy, design: "Grotesk"), .foregroundColor: UIColor(rgb: color),
            ])
        return draw(string, maxWidth: width, point: size, key: key, outline: !emoji)
    }
    func caption(_ words: [String], active: Int, brand: Brand, size: CGFloat, width: CGFloat) -> UIImage {
        let style = brand.style
        let ink = UIColor(rgb: brand.accent)
        let key =
            "c|\(style.rawValue)|\(brand.accent)|\(brand.second)|\(brand.font)|\(active)|\(words)|\(size)|\(width)"
            as NSString
        if let result = cache.object(forKey: key) { return result }
        let pt = size * (style == .blast ? 1.45 : (style == .minimal || style == .classic ? 0.77 : 1))
        let weight: UIFont.Weight
        switch style {
        case .pop, .blast, .boxed, .gradient: weight = .black
        case .minimal, .classic, .type: weight = .semibold
        default: weight = .bold
        }
        let typeface = font(size: pt, weight: weight, design: style == .type ? "Mono" : brand.font)
        let text = NSMutableAttributedString(string: "")
        for (i, w) in words.enumerated() {
            if (style == .type && i > active) || (style == .blast && i != active) { continue }
            let highlight = i == active
            let upper = [.pop, .blast, .boxed, .gradient].contains(style)
            var value = upper ? w.uppercased() : w
            if text.length > 0 { text.append(NSAttributedString(string: " ", attributes: [.font: typeface])) }
            var fg: UIColor = .white
            var bg: UIColor?
            switch style {
            case .karaoke: fg = i <= active ? ink : .white
            case .pop, .blast: fg = highlight ? ink : .white
            case .boxed:
                if highlight {
                    bg = ink
                    fg = .black
                    value = " " + value + " "
                }
            case .type:
                if highlight {
                    value += "_"
                    fg = ink
                }
            case .neon: fg = highlight ? ink : .white
            default: break
            }
            var attributes: [NSAttributedString.Key: Any] = [.font: typeface, .foregroundColor: fg, .kern: -0.025 * pt]
            if let bg { attributes[.backgroundColor] = bg }
            text.append(NSAttributedString(string: value, attributes: attributes))
        }
        return draw(
            text, maxWidth: width, point: pt, key: key, outline: style == .pop || style == .blast,
            glow: style == .neon ? ink : nil,
            gradient: style == .gradient ? [ink.cgColor, UIColor(rgb: brand.second).cgColor] : nil)
    }
    private func draw(
        _ string: NSAttributedString, maxWidth: CGFloat, point: CGFloat, key: NSString, outline: Bool,
        glow: UIColor? = nil, gradient: [CGColor]? = nil
    ) -> UIImage {
        let value = NSMutableAttributedString(attributedString: string)
        let all = NSRange(location: 0, length: value.length)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping
        value.addAttribute(.paragraphStyle, value: paragraph, range: all)
        let inset = ceil(point * (glow == nil ? 0.24 : 0.53))
        let width = max(10, maxWidth - inset * 2)
        let options: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        let measured = value.boundingRect(
            with: CGSize(width: width, height: point * 7.5), options: options, context: nil)
        let bounds = CGRect(
            x: inset, y: inset, width: min(width, ceil(measured.width) + 2), height: ceil(measured.height) + 3)
        let dimension = CGSize(width: bounds.width + inset * 2, height: bounds.height + inset * 2)
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = false
        let image = UIGraphicsImageRenderer(size: dimension, format: fmt).image { renderer in
            let ctx = renderer.cgContext
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: glow == nil ? point * 0.055 : 0),
                blur: point * (glow == nil ? 0.12 : 0.33), color: (glow ?? UIColor.black).cgColor)
            if outline {
                let rim = NSMutableAttributedString(attributedString: value)
                rim.addAttributes([.strokeColor: UIColor.black, .strokeWidth: 9], range: all)
                ctx.setLineJoin(.round)
                rim.draw(with: bounds, options: options, context: nil)
                ctx.setShadow(offset: .zero, blur: 0, color: nil)
            }
            value.draw(with: bounds, options: options, context: nil)
            ctx.restoreGState()
            if let colors = gradient,
                let grad = CGGradient(
                    colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1])
            {
                ctx.setBlendMode(.sourceIn)
                ctx.drawLinearGradient(
                    grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: dimension.width, y: dimension.height),
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
        }
        cache.setObject(image, forKey: key, cost: Int(dimension.width * dimension.height) * 4)
        return image
    }
}
