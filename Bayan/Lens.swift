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
                    .font(.system(.body,design:.serif))
                    .frame(maxWidth:.infinity,minHeight:36,alignment:.leading)
            } else {
                FrenchPassage(verse:reader.verse, current:reader.position, night:reader.night,
                              active:focusedWord.flatMap { reader.corpus.frenchRange(at:$0,in:reader.verse) },
                              hidden:masked)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if !masked.isEmpty { revealed = true } else { dismissInline?() }

                    }
            }
        }
        .foregroundStyle(Palette(night:reader.night).accent)
        .padding(.horizontal,dismissInline == nil ? 20 : 4)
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

    func makeUIView(context: Context) -> PassageText {
        let view = PassageText(usingTextLayoutManager: false)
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
        guard view.night != night || view.position != current || view.activeRange != active || view.hiddenRanges != hidden else { return }
        view.night = night
        view.hiddenRanges = hidden
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = PassageText.line
        paragraph.maximumLineHeight = PassageText.line
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.baseWritingDirection = .leftToRight
        let base = UIFont.systemFont(ofSize: 17)
        let font = UIFont(descriptor: base.fontDescriptor.withDesign(.serif) ?? base.fontDescriptor, size: 17)
        let text = NSMutableAttributedString(string: verse.meaning, attributes: [
            .font:font, .paragraphStyle:paragraph, .foregroundColor:Palette(night:night).ink
        ])
        // Conserver les indices UTF-16 même si deux mots partagent une expression.
        for range in hidden {
            text.replaceCharacters(in:range, with:String(repeating:"•",count:range.length))
        }
        view.activeRange = active
        if let active {
            text.addAttributes([.foregroundColor:UIColor(rgb:0x36122B),
                                .backgroundColor:UIColor(rgb:night ? 0xFFBD70 : 0xFFE0BF)], range:active)
        }
        view.accessibilityLabel = text.string
        view.accessibilityValue = active.map { (text.string as NSString).substring(with:$0) }
        view.position = current
        view.attributedText = text
        view.follow = active != nil
        view.setNeedsLayout()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: PassageText, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let height = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        return CGSize(width: width, height: min(max(height, 22), PassageText.line * 2))
    }
}

private final class PassageText: UITextView {
    static let line: CGFloat = 22
    var night = false
    var position: Position?
    var hiddenRanges: [NSRange] = []
    var activeRange: NSRange?
    var follow = false
    private var lastSize: CGSize = .zero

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
