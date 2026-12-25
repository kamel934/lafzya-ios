import SwiftUI
import UIKit

// La phrase occupe la première ligne de la barre, sur deux lignes de texte au plus.
struct VerseTranslation: View {
    static let height: CGFloat = PassageText.line * 2
    let reader: Reader
    let tracking: Bool
    let focusedWord: Position?
    // Absent pendant la récitation : un toucher involontaire ne doit rien ouvrir sur la page.
    let openPage: (() -> Void)?
    let enlarge: String
    // Un mot est choisi : toucher la phrase ouvre ou ferme sa fiche. La page garde son bouton.
    let openWord: (() -> Void)?
    let wordOpen: Bool
    @State private var revealed = false
    private var ink: BarInk { Palette(night:reader.night).bar }

    private var hidden: [NSRange] {
        guard !revealed, reader.learning.mode == .adaptive else { return [] }
        let p = reader.position
        return reader.verse.words.indices.compactMap { i in
            let word = Position(chapter:p.chapter,verse:p.verse,index:i)
            return reader.learning.learned(word) ? reader.corpus.frenchRange(at:word,in:reader.verse) : nil
        }
    }

    var body: some View {
        let masked = hidden
        HStack(spacing:0) {
            HStack(alignment:.top,spacing:8) {
                if reader.position.verse > 0 {
                    Text("\(reader.position.verse)")
                        .font(.system(size:13.5,weight:.bold)).monospacedDigit()
                        .foregroundStyle(ink.soft).frame(height:PassageText.line)
                        .accessibilityLabel("Verset \(reader.position.verse)")
                }
                if reader.learning.mode == .manual && !revealed {
                    Button { revealed = true } label: {
                        Text("Révéler la traduction").font(.system(size:16.5,weight:.semibold))
                            .frame(maxWidth:.infinity,alignment:.leading).frame(height:PassageText.line)
                    }
                } else {
                    FrenchPassage(verse:reader.verse,current:reader.position,night:reader.night,
                                  active:focusedWord.flatMap { reader.corpus.frenchRange(at:$0,in:reader.verse) },
                                  hidden:masked,calm:!tracking,raised:wordOpen,
                                  card:openWord == nil ? nil : wordOpen)
                        .padding(.horizontal,-PassageLayout.edge)
                        .frame(maxWidth:.infinity,alignment:.leading)
                }
            }
            .frame(maxHeight:.infinity).contentShape(Rectangle())
            .onTapGesture {
                if !revealed && (!masked.isEmpty || reader.learning.mode == .manual) { revealed = true }
                else if let openWord { openWord() }
                else { openPage?() }
            }
            .accessibilityActions {
                if let openWord { Button(wordOpen ? "Fermer la fiche du mot" : "Ouvrir la fiche du mot",action:openWord) }
            }
            if let openPage {
                Button(action:openPage) {
                    Image(systemName:"chevron.up").font(.system(size:14,weight:.bold))
                        .foregroundStyle(ink.soft).frame(width:44,height:Self.height)
                }.accessibilityLabel(enlarge)
            }
        }
        .padding(.leading,24).padding(.trailing,openPage == nil ? 20 : 4)
        .frame(height:Self.height)
        .simultaneousGesture(DragGesture(minimumDistance:24).onEnded { v in
            guard !tracking, abs(v.translation.width) > abs(v.translation.height) * 1.5 else { return }
            // Fiche ouverte, elle passe au premier mot de l’autre verset.
            reader.stepTranslation(v.translation.width < 0 ? 1 : -1,focusWord:wordOpen)
        })
        .onChange(of:reader.learning.mode) { _,_ in revealed = false }
    }
}

private struct FrenchPassage: UIViewRepresentable {
    let verse: Verse
    let current: Position
    let night: Bool
    let active: NSRange?
    let hidden: [NSRange]
    let calm: Bool
    // Vrai quand la phrase est posée sur une fiche ouverte, dans le lecteur comme sur le Moushaf papier.
    let raised: Bool
    // La fiche du mot actif, fermée ou ouverte. Absente pendant la récitation et l’écoute.
    let card: Bool?

    func makeUIView(context: Context) -> PassageText {
        let storage = NSTextStorage()
        let manager = PassageLayout()
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        let view = PassageText(frame: .zero, textContainer: container)
        view.backingStorage = storage
        view.isEditable = false
        view.isSelectable = false
        view.isOpaque = false
        view.backgroundColor = .clear
        view.showsVerticalScrollIndicator = false
        view.contentInsetAdjustmentBehavior = .never
        view.textContainer.lineFragmentPadding = 0
        // Aligner la fenêtre sur deux lignes entières, sans fragments des lignes voisines.
        // Les côtés laissent passer l’arrondi du fond quand le mot commence ou finit une ligne.
        view.textContainerInset = UIEdgeInsets(top:0,left:PassageLayout.edge,bottom:0,right:PassageLayout.edge)
        view.accessibilityLanguage = "fr-FR"
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: PassageText, context: Context) {
        guard view.night != night || view.position != current || view.activeRange != active
                || view.hiddenRanges != hidden || view.calm != calm || view.raised != raised || view.card != card else { return }
        view.night = night
        view.calm = calm
        view.raised = raised
        view.card = card
        view.hiddenRanges = hidden
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = PassageText.line
        paragraph.maximumLineHeight = PassageText.line
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.baseWritingDirection = .leftToRight
        paragraph.alignment = .left
        let text = NSMutableAttributedString(string: verse.meaning, attributes: [
            .font:UIFont.systemFont(ofSize:16.5,weight:.medium), .baselineOffset:1.5,
            .paragraphStyle:paragraph, .foregroundColor:Palette(night:night).ink
        ])
        // Conserver les indices UTF-16 même si deux mots partagent une expression.
        for range in hidden {
            text.replaceCharacters(in:range, with:String(repeating:"•",count:range.length))
        }
        view.activeRange = active
        if let active {
            text.addAttribute(PassageLayout.marker, value:UIColor(rgb:night ? 0x45271A : 0xFFDCC8), range:active)
            // Épaissir le tracé sans modifier la largeur des mots ni les retours à la ligne.
            text.addAttributes([.foregroundColor:UIColor(rgb:night ? 0xFFE0CC : 0x7A2E00),
                                .strokeWidth: -2.0],range:active)
        }
        view.accessibilityLabel = text.string
        view.accessibilityValue = active.map { (text.string as NSString).substring(with:$0) }
        if let active, let card { text.insert(chevron(open:card),at:NSMaxRange(active)) }
        view.position = current
        view.attributedText = text
        view.follow = true
        view.setNeedsLayout()
    }

    // Collé au mot par une espace insécable et peint sur le même fond, il annonce la fiche.
    private func chevron(open: Bool) -> NSAttributedString {
        let ink = UIColor(rgb:night ? 0xFFE0CC : 0x7A2E00)
        let shape = UIImage.SymbolConfiguration(pointSize:9.5,weight:.heavy)
        let mark = NSTextAttachment()
        if let image = UIImage(systemName:open ? "chevron.down" : "chevron.up",withConfiguration:shape)?
            .withTintColor(ink,renderingMode:.alwaysOriginal) {
            mark.image = image
            mark.bounds = CGRect(x:0,y:3,width:image.size.width,height:image.size.height)
        }
        let text = NSMutableAttributedString(string:"\u{202F}")
        text.append(NSAttributedString(attachment:mark))
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = PassageText.line
        paragraph.maximumLineHeight = PassageText.line
        text.addAttributes([.font:UIFont.systemFont(ofSize:16.5,weight:.medium), .paragraphStyle:paragraph,
                            PassageLayout.marker:UIColor(rgb:night ? 0x45271A : 0xFFDCC8)],
                           range:NSRange(location:0,length:text.length))
        return text
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: PassageText, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let height = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        return CGSize(width: width, height: min(max(height, PassageText.line), VerseTranslation.height))
    }
}

// Le fond standard de TextKit colore aussi les marges entre deux lignes centrées.
// Dessiner le fond dans le même contexte et aux mêmes coordonnées que les glyphes.
private final class PassageLayout: NSLayoutManager {
    static let marker = NSAttributedString.Key("LafzyaPassage")
    static let edge: CGFloat = 2

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: CGPoint) {
        defer { super.drawGlyphs(forGlyphRange:glyphsToShow, at:origin) }
        guard let storage = textStorage, glyphsToShow.length > 0, let context = UIGraphicsGetCurrentContext() else { return }
        context.saveGState()
        defer { context.restoreGState() }
        let source = storage.string as NSString
        let chars = characterRange(forGlyphRange:glyphsToShow, actualGlyphRange:nil)
        storage.enumerateAttribute(Self.marker, in:chars) { value, range, _ in
            guard let color = value as? UIColor else { return }
            let selected = self.glyphRange(forCharacterRange:range, actualCharacterRange:nil)
            self.enumerateLineFragments(forGlyphRange:selected) { line, used, container, glyphs, _ in
                let overlap = NSIntersectionRange(glyphs, selected)
                guard overlap.length > 0 else { return }
                let chars = self.characterRange(forGlyphRange: overlap, actualGlyphRange: nil)
                let trimmed = source.substring(with: chars).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                let visible = source.range(of: trimmed, options: .literal, range: chars)
                guard visible.location != NSNotFound else { return }
                let run = self.glyphRange(forCharacterRange: visible, actualCharacterRange: nil)
                let ink = self.boundingRect(forGlyphRange: run, in: container).intersection(used)
                guard !ink.isEmpty else { return }
                let rect = CGRect(x: ink.minX - PassageLayout.edge, y: line.minY + 1,
                                  width: ink.width + 2 * PassageLayout.edge, height: line.height - 2)
                    .offsetBy(dx:origin.x, dy:origin.y)
                color.setFill()
                UIBezierPath(roundedRect:rect, cornerRadius:4).fill()
            }
        }
    }
}

private final class PassageText: UITextView {
    static let line: CGFloat = 24
    var night = false
    var position: Position?
    var hiddenRanges: [NSRange] = []
    var activeRange: NSRange?
    var follow = false
    var calm = false
    var raised = false
    var card: Bool?
    private var lastSize: CGSize = .zero
    private var rest: RestMark?

    var backingStorage: NSTextStorage?

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        if follow || lastSize != bounds.size {
            follow = false
            lastSize = bounds.size
            showActiveWord()
        }
        announceRest()
    }

    // Au micro et à l’écoute, la fenêtre suit la voix. Au repos, trois points annoncent la suite.
    private func announceRest() {
        guard calm, contentSize.height - bounds.maxY > Self.line / 2 else { rest?.isHidden = true; return }
        let mark = rest ?? RestMark()
        if rest == nil { rest = mark; addSubview(mark) }
        mark.isHidden = false
        mark.paint(night:night,raised:raised)
        mark.frame = CGRect(x:bounds.maxX - PassageLayout.edge - 44,y:bounds.maxY - Self.line,width:44 + PassageLayout.edge,height:Self.line)
    }

    private func showActiveWord() {
        guard let activeRange else { return }
        layoutManager.ensureLayout(for: textContainer)
        let glyphs = layoutManager.glyphRange(forCharacterRange: activeRange, actualCharacterRange: nil)
        let frame = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
        let first = floor((frame.minY + 1) / Self.line)
        let last = floor((frame.maxY - 1) / Self.line)
        // Au repos, le mot choisi vient en premier : les trois points ne le recouvrent pas.
        let offset = max(0, first - (last == first && !calm ? 1 : 0)) * Self.line
        let limit = max(0, contentSize.height - bounds.height)
        let y = min(offset, limit)
        if abs(contentOffset.y - y) > 0.5 {
            setContentOffset(CGPoint(x: 0, y: y), animated: false)
        }
    }
}

// La fin de la ligne s’efface dans le papier, derrière les trois points.
private final class RestMark: UIView {
    private let dots = UILabel()

    override class var layerClass: AnyClass { CAGradientLayer.self }

    init() {
        super.init(frame:.zero)
        isUserInteractionEnabled = false
        dots.text = "…"
        dots.font = .systemFont(ofSize:16.5,weight:.bold)
        dots.textAlignment = .right
        addSubview(dots)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        dots.frame = CGRect(x:0,y:0,width:bounds.width - PassageLayout.edge,height:bounds.height)
    }

    required init?(coder: NSCoder) { fatalError("Initialisation par code uniquement") }

    // Fiche ouverte, la barre prend la couleur du panneau. De jour, les deux sont blancs.
    func paint(night: Bool, raised: Bool) {
        let paper: UIColor = night ? (raised ? UIColor(rgb:0x1A1518) : .black) : .white
        dots.textColor = UIColor(rgb:night ? 0xB8A9B1 : 0x705D6B)
        guard let fade = layer as? CAGradientLayer else { return }
        fade.startPoint = CGPoint(x:0,y:0.5)
        fade.endPoint = CGPoint(x:1,y:0.5)
        fade.locations = [0,0.5]
        fade.colors = [paper.withAlphaComponent(0).cgColor,paper.cgColor]
    }
}
