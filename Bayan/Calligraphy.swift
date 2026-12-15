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


// Éléments partagés par le programme et la préparation d’un test.
struct StudyBanner: View {
    let title: String
    let detail: String
    let symbol: String
    var body: some View {
        HStack(spacing:14) {
            VStack(alignment:.leading,spacing:6) {
                Text(title).font(.system(.title2,design:.serif).bold())
                Text(detail).font(.subheadline).foregroundStyle(Color.white.opacity(0.87))
            }.fixedSize(horizontal:false,vertical:true)
            Spacer(minLength:0)
            Image(systemName:symbol).font(.system(size:26,weight:.medium))
                .foregroundStyle(Palette.apricot)
                .frame(width:58,height:58)
                .background {
                    ForEach(0..<6,id:\.self) { i in
                        RoundedRectangle(cornerRadius:13)
                            .stroke(Palette.apricot.opacity(0.35),lineWidth:0.8)
                            .rotationEffect(.degrees(Double(i)*15))
                    }
                }.accessibilityHidden(true)
        }
        .padding(.leading,18).padding(.trailing,24).padding(.vertical,20)
        .foregroundStyle(Color.white)
        .background(LinearGradient(colors:[Palette.mulberry,Color(uiColor:UIColor(rgb:0x732446))],
                                   startPoint:.bottomLeading,endPoint:.topTrailing),in:RoundedRectangle(cornerRadius:22))
    }
}

struct StudyCommit: View {
    let title: String
    var enabled = true
    let action: () -> Void
    var body: some View {
        Button(action:action) {
            HStack(spacing:10) {
                Text(title).font(.headline)
                Image(systemName:"arrow.right").font(.subheadline.bold())
            }
            .frame(maxWidth:.infinity,minHeight:52)
            .foregroundStyle(.white)
            .background(Palette.mulberry,in:Capsule())
            .overlay(Capsule().stroke(Palette.apricot.opacity(0.3)))
        }
        .buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0.4)
        .padding(.horizontal,18).padding(.vertical,10)
    }
}

struct StudyAmount: View {
    @Binding var value: Int
    let bounds: ClosedRange<Int>
    let unit: String
    let palette: Palette

    var body: some View {
        HStack(spacing:10) {
            adjust(-1)
            HStack(alignment:.firstTextBaseline,spacing:6) {
                Text("\(value)").monospacedDigit().font(.system(size:30,weight:.bold,design:.rounded))
                    .foregroundStyle(palette.berry).contentTransition(.numericText())
                Text(unit).font(.headline).foregroundStyle(palette.accent)
            }.frame(maxWidth:.infinity).lineLimit(1).minimumScaleFactor(0.75)
            adjust(1)
        }
    }

    private func adjust(_ amount:Int) -> some View {
        let enabled = bounds.contains(value+amount)
        return Button {
            if enabled { value += amount }
        } label: {
            Image(systemName:amount > 0 ? "plus" : "minus").font(.headline)
                .frame(width:44,height:44).background(palette.paper,in:Circle())
                .foregroundStyle(palette.accent)
        }.buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0.4)
            .accessibilityLabel(amount > 0 ? "Augmenter" : "Diminuer")
    }
}

struct StudyOption: View {
    let title: String
    let subtitle: String
    let icon: String
    let chosen: Bool
    let palette: Palette
    var body: some View {
        HStack(spacing:12) {
            Image(systemName:icon).font(.title3)
                .frame(width:38,height:38).foregroundStyle(palette.berry)
                .background(palette.paper,in:Circle()).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:3) {
                Text(title).font(.headline).foregroundStyle(palette.accent)
                if !subtitle.isEmpty { Text(subtitle).font(.subheadline).foregroundStyle(palette.muted) }
            }
            Spacer(minLength:0)
            Image(systemName:chosen ? "checkmark.circle.fill" : "circle")
                .font(.title3).foregroundStyle(chosen ? palette.berry : palette.muted.opacity(0.4))
        }
        .padding(13).background(chosen ? palette.selection : palette.panel,in:RoundedRectangle(cornerRadius:17))
        .overlay(RoundedRectangle(cornerRadius:17).stroke(chosen ? palette.berry : .clear,lineWidth:1.4))
        .contentShape(Rectangle()).accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
