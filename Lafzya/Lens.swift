import SwiftUI
import UIKit

struct VerseTranslation: View {
    let reader: Reader
    let tracking: Bool
    let focusedWord: Position?
    var dismissInline: (() -> Void)? = nil
    @State private var revealed = false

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
        Group {
            if reader.learning.mode == .manual && !revealed {
                Button("Révéler la traduction") { revealed = true }
                    .font(dismissInline == nil ? .system(.body,design:.serif) : .system(size:16))
                    .frame(maxWidth:.infinity,minHeight:44,alignment:dismissInline == nil ? .leading : .center)
            } else {
                FrenchPassage(verse:reader.verse, current:reader.position, night:reader.night,
                              active:focusedWord.flatMap { reader.corpus.frenchRange(at:$0,in:reader.verse) },
                              hidden:masked,reciting:dismissInline != nil)
                    .frame(maxWidth:.infinity,minHeight:44)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if !masked.isEmpty { revealed = true } else { dismissInline?() }
                    }
            }
        }
        .foregroundStyle(Palette(night:reader.night).accent)
        .padding(.horizontal,dismissInline == nil ? 20 : 16)
        .simultaneousGesture(DragGesture(minimumDistance:24).onEnded { v in
            guard !tracking, abs(v.translation.width) > abs(v.translation.height) * 1.5 else { return }
            reader.stepTranslation(v.translation.width < 0 ? 1 : -1)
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
    let reciting: Bool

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
        view.textContainerInset = .zero
        view.accessibilityLanguage = "fr-FR"
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: PassageText, context: Context) {
        guard view.night != night || view.position != current || view.activeRange != active
                || view.hiddenRanges != hidden || view.reciting != reciting else { return }
        view.reciting = reciting
        view.night = night
        view.hiddenRanges = hidden
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = PassageText.line
        paragraph.maximumLineHeight = PassageText.line
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.baseWritingDirection = .leftToRight
        paragraph.alignment = reciting ? .center : .left
        let base = UIFont.systemFont(ofSize: 17)
        let font = UIFont(descriptor: base.fontDescriptor.withDesign(.serif) ?? base.fontDescriptor, size: 17)
        let text = NSMutableAttributedString(string: verse.meaning, attributes: [
            .font:reciting ? UIFont.systemFont(ofSize:16) : font,
            .paragraphStyle:paragraph, .foregroundColor:Palette(night:night).ink
        ])
        // Conserver les indices UTF-16 même si deux mots partagent une expression.
        for range in hidden {
            text.replaceCharacters(in:range, with:String(repeating:"•",count:range.length))
        }
        view.activeRange = active
        if let active {
            let color = reciting ? (night ? 0x692943 : 0xFFE8DE) : (night ? 0xFFBD70 : 0xFFE0BF)
            text.addAttribute(PassageLayout.marker, value:UIColor(rgb:color), range:active)
            if reciting {
                // Épaissir le tracé sans modifier la largeur des mots ni les retours à la ligne.
                text.addAttributes([.foregroundColor:UIColor(rgb:night ? 0xFFE5D9 : 0x8E2144),
                                    .strokeWidth: -2.0],range:active)
            } else {
                text.addAttributes([.foregroundColor:UIColor(rgb:0x36122B)], range:active)
            }
        }
        view.accessibilityLabel = text.string
        view.accessibilityValue = active.map { (text.string as NSString).substring(with:$0) }
        view.position = current
        view.attributedText = text
        view.follow = true
        view.setNeedsLayout()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: PassageText, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let height = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        return CGSize(width: width, height: min(max(height, 22), PassageText.line * 2))
    }
}

// Le fond standard de TextKit colore aussi les marges entre deux lignes centrées.
// Dessiner le fond dans le même contexte et aux mêmes coordonnées que les glyphes.
private final class PassageLayout: NSLayoutManager {
    static let marker = NSAttributedString.Key("LafzyaPassage")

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
                let rect = CGRect(x: ink.minX - 2, y: line.minY + 1,
                                  width: ink.width + 4, height: line.height - 2)
                    .offsetBy(dx:origin.x, dy:origin.y)
                color.setFill()
                UIBezierPath(roundedRect:rect, cornerRadius:4).fill()
            }
        }
    }
}

private final class PassageText: UITextView {
    static let line: CGFloat = 22
    var night = false
    var reciting = false
    var position: Position?
    var hiddenRanges: [NSRange] = []
    var activeRange: NSRange?
    var follow = false
    private var lastSize: CGSize = .zero

    var backingStorage: NSTextStorage?

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0, follow || lastSize != bounds.size else { return }
        follow = false
        lastSize = bounds.size
        guard let activeRange else { return }
        layoutManager.ensureLayout(for: textContainer)
        let glyphs = layoutManager.glyphRange(forCharacterRange: activeRange, actualCharacterRange: nil)
        let frame = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
        let first = floor((frame.minY + 1) / Self.line)
        let last = floor((frame.maxY - 1) / Self.line)
        let offset = max(0, first - (last == first ? 1 : 0)) * Self.line
        let limit = max(0, contentSize.height - bounds.height)
        let y = min(offset, limit)
        if abs(contentOffset.y - y) > 0.5 {
            setContentOffset(CGPoint(x: 0, y: y), animated: false)
        }
    }
}
