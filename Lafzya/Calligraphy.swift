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
    // Une bonne réponse, dans les exercices et leurs notes.
    var success: Color { night ? .mint : Color(uiColor: UIColor(rgb: 0x156965)) }
    static let mulberry = Color(uiColor: UIColor(rgb: 0x36122B))
    static let apricot = Color(uiColor: UIColor(rgb: 0xFFBD70))
    static let guava = Color(uiColor: UIColor(rgb: 0xFF5764))

    static var sunrise: LinearGradient {
        LinearGradient(colors: [apricot, Color(uiColor: UIColor(rgb: 0xFF804E)), guava],
                       startPoint: .topTrailing, endPoint: .bottomLeading)
    }
}

// Le lecteur : page et barre blanches le jour, noires la nuit. L’orange reste sur le micro
// et sur les commandes allumées, jamais sur la page.
struct BarInk {
    let night: Bool
    private func pick(_ day: Int, _ dark: Int) -> Color { Color(uiColor: UIColor(rgb: night ? dark : day)) }

    var page: Color { pick(0xFFFFFF, 0x000000) }
    var sheet: Color { pick(0xFFFFFF, 0x1A1518) }
    var text: Color { pick(0x2A1426, 0xFFF5EA) }
    var soft: Color { pick(0x705D6B, 0xB8A9B1) }
    var rule: Color { pick(0xECE6EA, 0x352D32) }
    var key: Color { pick(0xF6F2F4, 0x2A2327) }
    var lit: Color { pick(0xFFE2D1, 0x4F2B19) }
    var litText: Color { pick(0x8F3A00, 0xFFCBA6) }
    var gauge: Color { pick(0xF0692E, 0xFF9A66) }
    // Les lettres de la racine, dans la fiche d’un mot et jamais sur la page.
    var root: UIColor { UIColor(rgb: night ? 0xFF9A5C : 0xD4511B) }
    var wave: Color { pick(0xFF7A45, 0xFF9A5C) }
    // Les mots français pas encore récités, pendant la traduction en direct.
    var wait: UIColor { UIColor(rgb: night ? 0x7D6F78 : 0x9A8894) }
    var alert: Color { pick(0xD9263C, 0xFF6A5E) }
}

extension Palette {
    var bar: BarInk { BarInk(night: night) }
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
    let form: Roots.Form
    let size: CGFloat
    let margin: CGFloat
    let color: UIColor
    let root: UIColor?

    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.semanticContentAttribute = .forceRightToLeft
        label.accessibilityLanguage = "ar"
        return label
    }

    func updateUIView(_ label: UILabel, context: Context) {
        // L’alignement va dans le texte : le poser sur l’étiquette serait effacé par lui.
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.baseWritingDirection = .rightToLeft
        let text = NSMutableAttributedString(string: form.text, attributes: [
            .font: Typeface.font(size), .foregroundColor: color, .paragraphStyle: paragraph
        ])
        if let root {
            for range in form.root { text.addAttribute(.foregroundColor, value: root, range: range) }
        }
        label.attributedText = text
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView label: UILabel, context: Context) -> CGSize? {
        let line = label.intrinsicContentSize
        return CGSize(width: line.width + margin * 2, height: line.height + margin * 2)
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
extension Palette {
    var canvas: Color { Color(uiColor:UIColor(rgb:night ? 0x1B101C : 0xFCF9F6)) }
    var card: Color { night ? panel : paper }
    var rule: Color { muted.opacity(0.13) }
}

extension View {
    func lafzyaCard(_ palette:Palette, selected:Bool = false, radius:CGFloat = 19) -> some View {
        let shape = RoundedRectangle(cornerRadius:radius,style:.continuous)
        return background {
            shape.fill(palette.card)
                .shadow(color:Palette.mulberry.opacity(palette.night ? 0 : 0.045),radius:9,y:4)
                .overlay(shape.strokeBorder(selected ? palette.berry : palette.rule,lineWidth:selected ? 1.5 : 0.7))
        }
    }

    func lafzyaPage(_ palette:Palette) -> some View {
        frame(maxWidth:.infinity,maxHeight:.infinity)
            .background(palette.canvas.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible,for:.navigationBar)
            .tint(palette.accent)
    }
}

// Le même motif vectoriel sert de filigrane sur les bandeaux et les médaillons.
struct Rosette: Shape {
    func path(in rect:CGRect) -> Path {
        let r = min(rect.width,rect.height)/2
        func point(_ angle:Double,_ scale:CGFloat) -> CGPoint {
            CGPoint(x:rect.midX + CGFloat(cos(angle))*r*scale, y:rect.midY + CGFloat(sin(angle))*r*scale)
        }
        var p = Path()
        for i in 0..<12 {
            let a = Double(i)*Double.pi/6
            p.move(to:point(a,0.29))
            p.addCurve(to:point(a,1),control1:point(a-0.64,0.56),control2:point(a-0.12,0.8))
            p.addCurve(to:point(a,0.29),control1:point(a+0.12,0.8),control2:point(a+0.64,0.56))
            p.closeSubpath()
            p.move(to:point(a,0.95))
            p.addLine(to:point(a+Double.pi/12,0.76))
            p.addLine(to:point(a+Double.pi/6,0.95))
        }
        return p
    }
}

struct Evening: View {
    var tint = Color(uiColor:UIColor(rgb:0x772E48))
    var body: some View {
        LinearGradient(colors:[Palette.mulberry,tint],startPoint:.bottomLeading,endPoint:.topTrailing)
            .overlay(alignment:.trailing) {
                Rosette().stroke(Palette.apricot.opacity(0.21),lineWidth:0.75)
                    .frame(width:186,height:186).offset(x:62,y:-18)
                    .accessibilityHidden(true).allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius:23,style:.continuous))
    }
}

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
            Image(systemName:symbol).font(.system(size:22,weight:.medium))
                .foregroundStyle(Palette.apricot)
                .frame(width:48,height:48)
                .background(Palette.mulberry.opacity(0.66),in:Circle())
                .overlay(Circle().strokeBorder(Palette.apricot.opacity(0.38),lineWidth:0.8))
                .accessibilityHidden(true)
        }
        .padding(.horizontal,20).padding(.vertical,17)
        .foregroundStyle(Color.white).background(Evening())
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
            .background(LinearGradient(colors:[Palette.mulberry,Color(uiColor:UIColor(rgb:0x60203D))],startPoint:.leading,endPoint:.trailing),in:RoundedRectangle(cornerRadius:17,style:.continuous))
        }
        .buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0.4)
        .padding(.horizontal,18).padding(.vertical,10)
        .overlay(alignment:.top) { Divider().opacity(0.45) }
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
                .frame(width:38,height:38).background(palette.muted.opacity(0.08),in:Circle()).frame(width:44,height:44).contentShape(Rectangle())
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
                .background(palette.selection,in:Circle()).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:3) {
                Text(title).font(.headline).foregroundStyle(palette.accent)
                if !subtitle.isEmpty { Text(subtitle).font(.subheadline).foregroundStyle(palette.muted) }
            }
            Spacer(minLength:0)
            Image(systemName:chosen ? "checkmark.circle.fill" : "circle")
                .font(.title3).foregroundStyle(chosen ? palette.berry : palette.muted.opacity(0.4))
        }
        .padding(15).lafzyaCard(palette,selected:chosen)
        .contentShape(Rectangle()).accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
