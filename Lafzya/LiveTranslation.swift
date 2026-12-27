import SwiftUI
import UIKit

// La traduction en direct : le verset entendu, en grand, posé sur la barre.
// Les mots récités prennent l’encre, le mot en cours l’orange, la suite attend en gris.
// Tant que la voix récite un passage pas encore trouvé, l’ancien verset passe au gris : il n’est plus celui qu’on entend.
struct LiveTranslation: View {
    let reader: Reader
    let voice: RecitationController
    let ink: BarInk
    let fold: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var resting: Bool { voice.quiet && !voice.seeking }
    private var title: String {
        if voice.seeking { return "Lafzya cherche le verset" }
        if let p = voice.heard { return reader.place(p) }
        return voice.state == .preparing ? "Préparation du micro" : "Lafzya écoute"
    }

    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:9) {
                Image(systemName:"waveform").font(.system(size:16,weight:.bold))
                    .foregroundStyle(resting ? ink.soft : ink.wave)
                    .symbolEffect(.variableColor.iterative,isActive:!reduced && !resting)
                    .accessibilityHidden(true)
                Text(title).font(.system(size:15,weight:.semibold)).monospacedDigit().foregroundStyle(ink.soft)
                    .lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth:.infinity,alignment:.leading)
                Button(action:fold) {
                    Image(systemName:"chevron.down").font(.system(size:15,weight:.bold)).foregroundStyle(ink.soft)
                        .frame(width:48,height:44)
                }.accessibilityLabel("Réduire la traduction")
            }.padding(.leading,24).padding(.trailing,8)
            Group {
                if voice.heard == nil {
                    Text(voice.seeking ? "La voix est bien entendue. Le français arrive dès que le verset est reconnu."
                         : "Approchez l’iPhone de la voix. Le français apparaîtra mot à mot.")
                        .font(.system(size:LiveText.size,weight:.semibold)).lineSpacing(3).foregroundStyle(Color(uiColor:ink.wait))
                        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
                } else {
                    LiveVerse(reader:reader,position:reader.position,quiet:voice.quiet,seeking:voice.seeking,
                              night:ink.night,still:reduced)
                }
            }
            .frame(height:LiveText.line * LiveText.rows)
            .padding(.horizontal,24).padding(.bottom,14)
        }.padding(.top,6)
    }
}

private struct LiveVerse: UIViewRepresentable {
    let reader: Reader
    let position: Position
    let quiet: Bool
    let seeking: Bool
    let night: Bool
    let still: Bool

    func makeUIView(context: Context) -> LiveText { LiveText() }

    func updateUIView(_ view: LiveText, context: Context) {
        view.still = still
        if view.verse != position.key {
            view.show(reader.verse.meaning, parts:reader.corpus.frenchParts(of:reader.verse,in:position.chapter), verse:position.key)
        }
        view.follow(position.index, active:reader.corpus.frenchRange(at:position,in:reader.verse), quiet:quiet, seeking:seeking, night:night)
    }
}

// Seules les couleurs changent d’un mot à l’autre : les lignes restent en place.
// Un long verset avance par lignes entières, quand le mot en cours atteint le bas.
final class LiveText: UITextView {
    static let size: CGFloat = 27
    static let line: CGFloat = 36
    static let rows: CGFloat = 5
    var still = false
    private(set) var verse: Int?
    private var parts: [FrenchPart] = []
    private var active: NSRange?
    private var state: (index:Int,quiet:Bool,seeking:Bool,night:Bool)?
    private var moved = false
    private var fitted: CGFloat = 0
    private var drawn = LiveText.size
    private let storage = NSTextStorage()

    init() {
        let manager = NSLayoutManager()
        let area = NSTextContainer(size:CGSize(width:0,height:CGFloat.greatestFiniteMagnitude))
        area.widthTracksTextView = true
        area.lineFragmentPadding = 0
        storage.addLayoutManager(manager)
        manager.addTextContainer(area)
        super.init(frame:.zero,textContainer:area)
        isEditable = false
        isSelectable = false
        backgroundColor = .clear
        textContainerInset = .zero
        showsVerticalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        accessibilityLanguage = "fr-FR"
    }

    required init?(coder: NSCoder) { fatalError("Initialisation par code uniquement") }

    func show(_ text: String, parts: [FrenchPart], verse: Int) {
        self.verse = verse
        self.parts = parts
        active = nil
        state = nil
        fitted = 0
        drawn = Self.size
        storage.setAttributedString(Self.styled(text,Self.size))
        setContentOffset(.zero,animated:false)
        accessibilityLabel = text
    }

    func follow(_ index: Int, active range: NSRange?, quiet: Bool, seeking: Bool, night: Bool) {
        if let state, state == (index,quiet,seeking,night) { return }
        state = (index,quiet,seeking,night)
        // Quelques mots n’ont pas de traduction propre : le repère précédent reste allumé.
        if let range { active = range }
        else if index == 0 { active = nil }
        let ink = BarInk(night:night)
        storage.beginEditing()
        for part in parts {
            let said = !seeking && (quiet || part.index <= index)
            storage.addAttribute(.foregroundColor,value:said ? UIColor(ink.text) : ink.wait,range:part.range)
        }
        if let active, !quiet, !seeking, NSMaxRange(active) <= storage.length {
            storage.addAttribute(.foregroundColor,value:ink.root,range:active)
        }
        storage.endEditing()
        moved = true
        setNeedsLayout()
    }

    private static func styled(_ text: String, _ size: CGFloat) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = line
        paragraph.maximumLineHeight = line
        paragraph.baseWritingDirection = .leftToRight
        paragraph.alignment = .left
        return NSAttributedString(string:text,attributes:[
            .font:UIFont.systemFont(ofSize:size,weight:.semibold), .paragraphStyle:paragraph
        ])
    }

    // Un verset à peine trop long se resserre un peu et reste entier. Les autres gardent leur taille et avancent.
    // Les essais se font sur un brouillon : le texte affiché n’est touché que s’il doit changer de taille.
    private static func fitting(_ text: String, width: CGFloat) -> CGFloat {
        let draft = NSTextStorage(), manager = NSLayoutManager()
        let area = NSTextContainer(size:CGSize(width:width,height:CGFloat.greatestFiniteMagnitude))
        area.lineFragmentPadding = 0
        draft.addLayoutManager(manager)
        manager.addTextContainer(area)
        for candidate in [size,26,25,24] {
            draft.setAttributedString(styled(text,candidate))
            manager.ensureLayout(for:area)
            let count = (manager.usedRect(for:area).height / line).rounded()
            if count <= rows { return candidate }
            if count > rows + 2 { break }
        }
        return size
    }

    private func fit() {
        let width = textContainer.size.width
        guard storage.length > 0, width > 0, width != fitted else { return }
        fitted = width
        let best = Self.fitting(storage.string,width:width)
        guard best != drawn else { return }
        drawn = best
        storage.addAttribute(.font,value:UIFont.systemFont(ofSize:best,weight:.semibold),range:NSRange(location:0,length:storage.length))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        fit()
        guard moved, let active, bounds.width > 0, bounds.height > 0 else { return }
        moved = false
        layoutManager.ensureLayout(for:textContainer)
        let glyphs = layoutManager.glyphRange(forCharacterRange:active,actualCharacterRange:nil)
        let frame = layoutManager.boundingRect(forGlyphRange:glyphs,in:textContainer)
        let row = floor((frame.minY + 1) / Self.line), first = (contentOffset.y / Self.line).rounded()
        let shown = floor(bounds.height / Self.line)
        guard row < first || row > first + shown - 2 else { return }
        let last = max(0,(layoutManager.usedRect(for:textContainer).height / Self.line).rounded() - shown)
        let y = min(last,max(0,row - 1)) * Self.line
        if abs(contentOffset.y - y) > 0.5 { setContentOffset(CGPoint(x:0,y:y),animated:!still) }
    }
}
