import SwiftUI
import UIKit

extension UIColor {
    convenience init(rgb: Int) {
        self.init(red: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                  blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}

struct Palette {
    let night: Bool
    var paper: Color { Color(uiColor: UIColor(rgb: night ? 0x1F1020 : 0xFFFFFF)) }
    var ink: UIColor { UIColor(rgb: night ? 0xFFF5EA : 0x2A1426) }
    var accent: Color { night ? Palette.apricot : Palette.mulberry }
    var muted: Color { Color(uiColor: UIColor(rgb: night ? 0xD7BDCD : 0x705D6B)) }
    var berry: Color { Color(uiColor: UIColor(rgb: night ? 0xFF9D8F : 0xB32250)) }
    var selection: Color { Color(uiColor: UIColor(rgb: night ? 0x522139 : 0xFFE9E2)) }
    var panel: Color { Color(uiColor: UIColor(rgb: night ? 0x2C1729 : 0xFBF6F4)) }
    static let mulberry = Color(uiColor: UIColor(rgb: 0x36122B))
    static let apricot = Color(uiColor: UIColor(rgb: 0xFFBD70))
    static let guava = Color(uiColor: UIColor(rgb: 0xFF5764))
    static var sunrise: LinearGradient {
        LinearGradient(colors: [apricot, Color(uiColor: UIColor(rgb: 0xFF804E)), guava],
                       startPoint: .topTrailing, endPoint: .bottomLeading)
    }
}

enum Typeface {
    static let hafs = "KFGQPCHAFSUthmanicScript-Regula"
    static func font(_ size: CGFloat) -> UIFont {
        UIFont(name: hafs, size: size) ?? UIFont.systemFont(ofSize: size)
    }
}

extension Highlight {
    func color(night: Bool) -> UIColor {
        UIColor(rgb: night ? colors.night : colors.day)
    }
}

// Un seul run de police par mot pour préserver les ligatures et les signes combinés.
// Les couleurs sont appliquées avec des plages UTF-16, sans découper la chaîne arabe.
struct ArabicLabel: UIViewRepresentable {
    let word: Word
    let size: CGFloat
    let palette: Palette
    let tajwid: Bool

    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.textAlignment = .center
        label.semanticContentAttribute = .forceRightToLeft
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.55
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.accessibilityLanguage = "ar"
        return label
    }

    func updateUIView(_ label: UILabel, context: Context) {
        let text = NSMutableAttributedString(string: word.arabic, attributes: [
            .font: Typeface.font(size), .foregroundColor: palette.ink
        ])
        if tajwid {
            for span in word.spans where span.start >= 0 && span.end <= text.length && span.end > span.start {
                text.addAttribute(.foregroundColor, value: span.rule.highlight.color(night: palette.night),
                                  range: NSRange(location: span.start, length: span.end - span.start))
            }
        }
        label.attributedText = text
    }
}

struct LafzyaSignature: View {
    let light: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(light ? "LafzyaLight" : "LafzyaMark")
                .resizable().scaledToFit().frame(width: 42, height: 42)
            Image(light ? "LafzyaTypeLight" : "LafzyaType")
                .resizable().scaledToFit().frame(width: 114)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Lafzya")
    }
}

// Le coin relevé évoque la page du Moushaf.
struct TurnedCorner: Shape {
    func path(in rect: CGRect) -> Path {
        let small = min(rect.width, rect.height) * 0.21
        let wide = min(rect.width, rect.height) * 0.50
        return UnevenRoundedRectangle(topLeadingRadius: wide, bottomLeadingRadius: small,
                                     bottomTrailingRadius: wide, topTrailingRadius: small,
                                     style: .continuous).path(in: rect)
    }
}
