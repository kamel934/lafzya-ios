import SwiftUI
import UIKit
import AVFAudio

@MainActor struct ReaderView: View {
    @Bindable var reader: Reader
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var voice = RecitationController()
    @State private var expanded = false
    @State private var lensOpen = false
    @AppStorage("welcomeCompleted") private var welcomeCompleted = false
    @State private var sheet: ReaderSheet?
    @State private var paperOpen = false
    @State private var historyChapter: Chapter?
    @State private var safeInsets = EdgeInsets()
    @State private var speaker = SurahPlayer()
    @AppStorage("showErrorMarks") private var showErrors = true
    private var chromeAnimation: Animation? { reduceMotion ? nil : .easeOut(duration:0.13) }
    private var sheetAnimation: Animation? { reduceMotion ? nil : .easeOut(duration:0.2) }
    private var canRead: Bool {
        scenePhase == .active && welcomeCompleted && sheet != .listen && historyChapter == nil &&
        reader.panel == nil && !reader.study.masked && !reader.study.exam && !voice.translating && !paperOpen
    }
    private var visiblePassages: [PassageMark] {
        reader.study.exam || reader.study.masked ? [] : reader.highlights
    }
    private var translating: Bool {
        voice.translating ? voice.heard != nil
            : reader.showsTranslation(manual:lensOpen, playback:speaker.active, microphone:voice.state)
    }
    private var palette: Palette { Palette(night: reader.night) }
    private var focusedWord: Position? {
        if speaker.active { return speaker.word == nil ? nil : reader.position }
        // En direct, le repère s’éteint pendant les silences et quand le verset récité n’est pas encore trouvé.
        if voice.translating { return voice.quiet || voice.seeking ? nil : voice.heard }
        return reader.focusedWord(following: voice.state == .following)
    }

    private var page: some View {
        GeometryReader { area in
            let insets = expanded ? safeInsets : area.safeAreaInsets
            readingSurface
                .padding(.top,insets.top)
                // En plein écran, les repères prennent la place de l’heure.
                .overlay(alignment:.top) {
                    PageCaption(palette:palette,shown:expanded,animation:chromeAnimation) {
                        Text(reader.reading.chapter.name)
                        Spacer(minLength:0)
                        Text(verbatim:"Juz \(reader.section.juz)")
                        Text(verbatim:"Hizb \(reader.section.hizb)")
                    }
                    .padding(.bottom,5).frame(height:insets.top,alignment:.bottom)
                }
                .padding(.bottom,ReaderLayout.margin(bottom:insets.bottom))
                .ignoresSafeArea(.container,edges:.vertical)
                .onChange(of:area.safeAreaInsets,initial:true) { _, value in
                    if !expanded { safeInsets = value }
                }
        }
        // « Reprendre » se trouve dans la barre : une pause ou une interruption la fait revenir.
        .onChange(of:voice.paused) { _,paused in if paused { setFullScreen(false) } }
        .onChange(of:voice.interrupted != nil) { _,stopped in if stopped { setFullScreen(false) } }
        .onChange(of:voice.translating) { _,_ in setFullScreen(false) }
        .statusBarHidden(expanded)
        .persistentSystemOverlays(expanded ? .hidden : .automatic)
        .background(palette.bar.page.ignoresSafeArea())
        .foregroundStyle(Color(uiColor:palette.ink))
    }

    // La page garde la même place dans tous les états. Seul le contenu de la barre change.
    private var readingSurface: some View {
        ZStack(alignment:.bottom) {
            PrintedPage(reader: reader, number: reader.page, selection: reader.position,
                        tajwid: reader.tajwid, night: reader.night,
                        highlightWord: !reader.study.masked && focusedWord != nil,
                        highlight: !reader.study.masked && (voice.translating ? translating : !voice.active &&
                            (translating || speaker.active || reader.locator == reader.position)),
                        recited: voice.active ? reader.study.lastMaskedWord : nil,
                        concealed: reader.study.concealed(on: reader.corpus.mushaf.pages[reader.page - 1]),
                        flagged: reader.study.errorMarks(show:showErrors),
                        passages:visiblePassages, draft:reader.marker,
                        extend:{ start, end in
                            if reader.marker == nil || reader.marker?.anchor != start || reader.marker?.editing != nil {
                                reader.beginMarker(at:start,through:end)
                            } else if reader.marker?.end != end { reader.pickMarkerWord(end) }
                            lensOpen = false
                        },
                        // Fiche ouverte, un simple toucher suffit pour changer de mot. Ailleurs, il la ferme.
                        picking: sheet == .word,
                        reveal: { speaker.stop(); voice.stop(); setFullScreen(false); lensOpen = true },
                        toggle: { if sheet == .word { withAnimation(sheetAnimation) { sheet = nil } } else { setFullScreen(!expanded) } },
                        manualTurn: { speaker.stop(); voice.stop() })
                .id(reader.edition)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityAction(.escape) { setFullScreen(false) }
                .accessibilityHidden(sheet != nil && sheet != .word)
                .padding(.bottom,ReaderLayout.dock)
            Group {
                if let draft = reader.marker { MarkerControls(reader:reader,draft:draft) }
                else { dock }
            }.modifier(ReaderChrome(hidden:expanded,animation:chromeAnimation))
            PageCaption(palette:palette,shown:expanded,animation:chromeAnimation) {
                Spacer(minLength:0)
                Text(verbatim:"\(reader.page)").accessibilityLabel("Page \(reader.page)")
            }
            .padding(.top,14).frame(height:ReaderLayout.dock,alignment:.top)
            if expanded {
                Color.clear.frame(height:ReaderLayout.dock).contentShape(Rectangle())
                    .onTapGesture { setFullScreen(false) }
                    .accessibilityHidden(true)
            }
        }
    }

    var body: some View {
        ZStack {
            if welcomeCompleted {
                NavigationStack(path:$reader.routes) {
                    page
                        .navigationTitle("Lecture")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar(.hidden,for:.navigationBar)
                        .navigationDestination(for:Panel.self) { target in
                            PanelView(reader:reader,panel:target)
                        }
                }
            } else {
                Welcome(reader:reader) { listen in
                    welcomeCompleted = true
                    if listen { voice.start(.anywhere,reader:reader) }
                }
            }
        }
        .accessibilityHidden(historyChapter != nil)
        .allowsHitTesting(historyChapter == nil)
        .overlay {
            if let chapter = historyChapter {
                ChapterHistory(reader:reader,chapter:chapter,voice:voice) {
                    historyChapter = nil
                }
            }
        }
        .tint(palette.accent)
        .task(id: canRead) {
            guard canRead else { reader.readLog.pause(); return }
            reader.readLog.resume()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                reader.readLog.tick()
                if reader.readLog.todaySeconds >= 60 && !reader.learning.active(Date()) { reader.learning.markDay() }
            }
        }
        .modifier(ReaderEvents(reader:reader, voice:voice, lensOpen:lensOpen, paperOpen:$paperOpen))
        .onChange(of: reader.position) { _, _ in reader.readLog.interact() }
        .onChange(of: expanded) { _, _ in reader.readLog.interact() }
        .onChange(of: lensOpen) { _, open in
            if !open { reader.clearWordSelection() }
            reader.readLog.interact()
        }
        #if DEBUG && targetEnvironment(simulator)
        .onAppear {
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-VerifyVoice") {
                Task { await voice.verifyVoice(in: reader.corpus.mushaf.pdf.deletingLastPathComponent()) }
                return
            }
            guard args.contains("-PageTest") else { return }
            reader.tajwid = !args.contains("-SansTajwid")
            reader.night = args.contains("-Nuit")
            reader.open(111, at: Position(chapter: 111, verse: 3, index: 3))
            if args.contains("-Muzzammil") {
                reader.open(73, at: Position(chapter: 73, verse: 2, index: 3))
            }
            if args.contains("-Exemple") {
                var demo = Curriculum()
                demo.unit = .verses
                let known = Set((1...6).map { Study.key(114,$0) })
                reader.study.replaceKnown(known)
                reader.course.configure(demo,corpus:reader.corpus,known:known,weak:[])
            }
            if args.contains("-Surligner") {
                let a = Position(chapter:87,verse:6,index:0)
                let b = Position(chapter:87,verse:7,index:3)
                reader.open(87,at:a)
                if args.contains("-Action") {
                    reader.select(a,focusWord:true)
                    lensOpen = true
                } else if args.contains("-Debut") {
                    reader.beginMarker()
                } else {
                    reader.beginMarker(at:a,through:b)
                    reader.marker?.tone = .honey
                    if !args.contains("-Selection") {
                        reader.saveMarker()
                        reader.beginMarker(at:Position(chapter:87,verse:1,index:0))
                        reader.selectWholeVerse()
                        reader.marker?.tone = .violet
                        reader.saveMarker()
                        if args.contains("-Favoris") {
                            reader.beginMarker(at:Position(chapter:112,verse:2,index:0))
                            reader.selectWholeVerse()
                            reader.marker?.tone = .sky
                            reader.saveMarker()
                            reader.panel = .bookmarks
                        }
                        if args.contains("-Edition") { reader.beginMarker(at:b) }
                    }
                }
            } else if args.contains("-Demain") { reader.panel = .planning }
            else if args.contains("-Planning") {
                var demo = Curriculum()
                demo.period = .weeks
                demo.unit = .verses
                let known = Set([1,111,112,113,114].flatMap { ch in
                    (1...reader.corpus.chapters[ch-1].count).map { Study.key(ch,$0) }
                })
                reader.study.replaceKnown(known)
                reader.course.configure(demo,corpus:reader.corpus,known:known,weak:[1001,112001])
                if let key = reader.course.revision.first { reader.course.credit(key) }
                reader.panel = .planning
            }
            else if args.contains("-Direct") {
                let heard = args.contains("-Long") ? Position(chapter:2,verse:282,index:60) : Position(chapter:67,verse:2,index:5)
                voice.simulateTranslation(reader,at:args.contains("-Attente") ? nil : heard,seeking:args.contains("-Cherche"))
                // La barre ouvre d’elle-même le grand texte. Le reste se choisit une fois qu’elle est en place.
                Task {
                    try? await Task.sleep(for:.seconds(1))
                    if args.contains("-Replie") { sheet = nil }
                    if args.contains("-Options") { sheet = .options }
                }
            }
            else if args.contains("-Papier") { paperOpen = true }
            else if args.contains("-Ailleurs") {
                reader.beginVisit()
                reader.open(18)
                reader.endVisit()
            }
            else if args.contains("-Modes") { sheet = .modes }
            else if args.contains("-Options") { sheet = .options }
            else if args.contains("-Francais") {
                lensOpen = true
                sheet = .page
            }
            else if args.contains("-Fiche") {
                let word = Position(chapter:86,verse:4,index:5)
                reader.open(86,at:word,focusWord:true)
                lensOpen = true
                sheet = .word
            }
            else if args.contains("-Reglages") { reader.panel = .options }
            else if args.contains("-Rappel") { reader.panel = .reminder }
            else if args.contains("-Sauvegarde") { reader.panel = .backup }
            else if args.contains("-Recherche") { reader.panel = .search }
            else if args.contains("-Semblables") {
                let p = args.contains("-Long") ? Position(chapter:2,verse:49,index:0) : Position(chapter:71,verse:11,index:0)
                reader.open(p.chapter,at:p)
                reader.panel = .similar
            }
            else if args.contains("-Confusions") {
                reader.learning.addMatch(Position(chapter:71,verse:12,index:0),heard:Position(chapter:11,verse:52,index:10))
                reader.panel = .history
            }
            else if args.contains("-Programme") { reader.panel = .program }
            else if args.contains("-Quiz") { reader.panel = .quiz }
            else if args.contains("-Cartes") { reader.panel = .vocabulary }
            else if args.contains("-Accueil") {
                reader.panel = .home
            } else if args.contains("-RetourLecture") {
                reader.panel = .home
                Task {
                    try? await Task.sleep(for:.seconds(1))
                    reader.panel = nil
                }
            } else if args.contains("-Tafsir") {
                reader.panel = .tafsir
            } else if args.contains("-Verset") {
                reader.select(reader.position, focusWord:true)
                reader.stepTranslation(1)
                lensOpen = true
            } else if args.contains("-Fixe") {
                if args.contains("-Plein") {
                    Task { try? await Task.sleep(for:.seconds(1)); setFullScreen(true) }
                }
            } else if args.contains("-Journal") {
                reader.panel = .readingLog
            } else if args.contains("-Masque") {
                reader.toggleMask()
                reader.disclose(.verse)
                reader.disclose(.verse)
            } else if args.contains("-Suivi") {
                if args.contains("-Long") { reader.open(2, at: Position(chapter: 2, verse: 282, index: 60)) }
                else if args.contains("-Ala") {
                    let i = args.contains("-Liaison") ? 1 : 2
                    reader.open(87, at: Position(chapter:87,verse:6,index:i))
                } else if args.contains("-RetourLigne") {
                    reader.open(112, at: Position(chapter:112,verse:2,index:1))
                }
                reader.study.begin(at: reader.position, temporary:!args.contains("-Fin"))
                for region in reader.corpus.mushaf.pages[reader.page-1]
                    where region.position.chapter == reader.position.chapter &&
                          region.position.verse > 0 && region.position.order <= reader.position.order {
                    if let book = try? reader.corpus.read(region.position.chapter) {
                        reader.study.follow(region.position,spanStart:nil,in:book)
                    }
                }
                if !args.contains("-SansErreur") {
                    reader.study.check(id:"preview",state:"confirmed",at:reader.position,
                                       kind:args.contains("-VersetSaute") ? .skipped : .wrong)
                }
                if args.contains("-Voile") {
                    reader.study.maskDuringRecitation(at:reader.position,in:reader.reading)
                    if args.contains("-Devoile") { for _ in 0..<4 { reader.disclose(.word) } }
                }
                if args.contains("-Fin") { reader.study.finishSession(in:reader.corpus.mushaf) }
                else { voice.simulateLock() }
                if args.contains("-Plein") {
                    Task { try? await Task.sleep(for:.seconds(1)); setFullScreen(true) }
                }
                if args.contains("-HistoriqueSourate") { historyChapter = reader.reading.chapter }
            } else if !args.contains("-Tourner") {
                reader.select(reader.position, focusWord:true)
                lensOpen = true
            }
        }
        #endif
        .task(id:reader.markerUndo?.id) {
            guard let change = reader.markerUndo else { return }
            try? await Task.sleep(for:.seconds(5))
            if !Task.isCancelled && reader.markerUndo?.id == change.id { reader.markerUndo = nil }
        }
        // La fin d’une pause ou d’un test relance aussi la minuterie.
        .task(id:[reader.study.latest?.id ?? "",voice.paused ? "pause" : "",reader.study.exam ? "test" : ""]) {
            guard let issue = reader.study.latest, !voice.paused, !reader.study.exam else { return }
            try? await Task.sleep(for: .seconds(3))
            // En pause, le signalement attend que la récitation reprenne.
            if !Task.isCancelled && !voice.paused && reader.study.latest?.id == issue.id { reader.study.clearNotice() }
        }
        .task(id: reader.locator) {
            guard reader.locator != nil else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { reader.locator = nil }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { speaker.stop(); voice.interrupt(reader); reader.learning.flushWords(); WidgetSync.send(reader); ReminderDesk.send(reader) }
        }
        .onChange(of:reader.marker != nil) { _, editing in
            if editing {
                expanded = false
                lensOpen = false
                sheet = nil
                reader.locator = nil
            }
        }
        .onChange(of: reader.panel) { _, panel in
            if panel != nil {
                paperOpen = false
                reader.marker = nil
                reader.markerUndo = nil
                sheet = nil
                expanded = false
                speaker.stop()
                voice.stop()
            } else if reader.wantsGuide {
                reader.wantsGuide = false
                welcomeCompleted = false
            } else {
                beginPending()
            }
        }
        .onDisappear { reader.readLog.pause(); speaker.stop(); voice.stop(); reader.learning.flushWords() }
        // L’écran qui s’éteint couperait le micro ou la lecture.
        .onChange(of: voice.active || (speaker.active && !speaker.paused) || paperOpen) { _, busy in
            UIApplication.shared.isIdleTimerDisabled = busy
        }
        .fullScreenCover(isPresented:$paperOpen) {
            PaperView(reader:reader) { open in
                paperOpen = false
                guard open else { return }
                lensOpen = true
                sheet = .word
            }
        }
        .onChange(of: voice.active) { _, active in
            if !active { beginPending() }
        }
        .alert("Sourate indisponible", isPresented: $reader.failed) {
            Button("Fermer", role: .cancel) {}
        } message: { Text("La lecture en cours a été conservée.") }
        .alert("Suivi vocal", isPresented: Binding(
            get: { voice.errorMessage != nil },
            set: { if !$0 { voice.errorMessage = nil } }
        )) {
            Button("Fermer", role: .cancel) {}
        } message: { Text(voice.errorMessage ?? "") }
    }

    private func setFullScreen(_ value: Bool) {
        guard expanded != value else { return }
        expanded = value
    }

    private func beginPending() {
        guard let drill = reader.pending, !voice.active, reader.panel == nil else { return }
        reader.pending = nil
        expanded = false
        lensOpen = false
        voice.start(.fromVerse, reader: reader, guided: drill)
    }

    private var dock: some View {
        ReaderDock(reader:reader, voice:voice, speaker:speaker, lensOpen:$lensOpen, showErrors:$showErrors, sheet:$sheet,
                   focusedWord:focusedWord, translating:translating,
                   openHistory:{ historyChapter = reader.reading.chapter },
                   openPaper:{ paperOpen = true })
            .onChange(of:speaker.playhead) { _, head in
                guard let head, speaker.active else { return }
                let fallback = Position(chapter:head.chapter,verse:head.verse,index:0)
                reader.select(head.position(in:reader.corpus.mushaf) ?? fallback)
            }
            .alert("Écoute", isPresented:Binding(get:{ speaker.message != nil },set:{ if !$0 { speaker.message = nil } })) {
                Button("Fermer",role:.cancel) {}
            } message: { Text(speaker.message ?? "") }
    }
}

// En plein écran la barre s’efface sans libérer sa place, la page reste donc immobile.
private struct ReaderChrome: ViewModifier {
    let hidden: Bool
    let animation: Animation?
    func body(content: Content) -> some View {
        content.opacity(hidden ? 0 : 1)
            .offset(y:hidden ? 8 : 0)
            .animation(animation,value:hidden)
            .allowsHitTesting(!hidden)
            .accessibilityHidden(hidden)
    }
}

// Sourate, juz, hizb et page, en petit, là où l’écran est déjà vide. La page ne bouge pas.
private struct PageCaption<Content: View>: View {
    let palette: Palette
    let shown: Bool
    let animation: Animation?
    @ViewBuilder let content: () -> Content
    var body: some View {
        HStack(spacing:16) { content() }
            .font(.system(size:13,weight:.medium)).monospacedDigit().lineLimit(1)
            .foregroundStyle(palette.bar.soft)
            .padding(.horizontal,22)
            .opacity(shown ? 1 : 0)
            .animation(animation,value:shown)
            .allowsHitTesting(false)
            .accessibilityElement(children:.combine)
            .accessibilityHidden(!shown)
    }
}

enum PageInk {
    // Le brun des mots dévoilés, plus calme que le rouge des erreurs.
    static func peeked(night: Bool) -> Int { night ? 0xD2AE8A : 0x98694A }
}

private struct PrintedPage: UIViewRepresentable {
    let reader: Reader
    let number: Int
    let selection: Position
    let tajwid: Bool
    let night: Bool
    let highlightWord: Bool
    let highlight: Bool
    let recited: Position?
    let concealed: Set<Position>
    let flagged: ErrorMarks
    let passages: [PassageMark]
    let draft: MarkerDraft?
    let extend: (Position,Position) -> Void
    let picking: Bool
    let reveal: () -> Void
    let toggle: () -> Void
    let manualTurn: () -> Void

    func makeUIView(context: Context) -> PageViewport {
        PageViewport(atlas: reader.corpus.mushaf)
    }

    func updateUIView(_ view: PageViewport, context: Context) {
        view.extendPassage = extend
        view.selectWord = { p in
            guard !reader.study.exam, !concealed.contains(p) else { return }
            if reader.marker != nil {
                reader.pickMarkerWord(p)
                return
            }
            if reader.study.masked { reader.study.mask(false, at: p) }
            reader.select(p, focusWord:true)
            reveal()
        }
        view.toggleDisplay = toggle
        view.picking = picking
        view.exam = reader.study.exam
        view.masked = reader.study.masked
        view.turnPage = { delta in
            guard !reader.study.exam else { return }
            manualTurn()
            reader.goToPage(reader.page + delta)
        }
        view.show(reader: reader, number: number, selection: selection, tajwid: tajwid,
                  night: night, highlightWord: highlightWord, highlight: highlight && draft == nil, recited: recited, hidden: concealed,
                  flagged: flagged, passages:passages, draft:draft)
    }
}

// Les deux versions vectorielles utilisent le même repère pour les touches et la sélection.
private final class Paper: UIView {
    var page: CGPDFPage?
    var night = false
    // Blanc ajouté entre les lignes, en points de la page.
    var lead: CGFloat = 0 { didSet { if lead != oldValue { setNeedsDisplay() } } }
    private var number = 0
    private var regions: [WordRegion] = []
    private var highlightPage = 0
    private var highlights: [PassageMark] = []

    func setHighlights(_ all:[PassageMark], excluding edited:UUID?, regions:[WordRegion], number:Int) {
        guard let first = regions.first?.position, let last = regions.last?.position else { return }
        let here = all.filter { $0.id != edited && $0.last.order >= first.order && $0.first.order <= last.order }
        guard highlightPage != number || here != highlights else { return }
        highlightPage = number
        highlights = here
        self.regions = regions
        self.number = number
        setNeedsDisplay()
    }

    private var inks: [Position:ErrorMarks.Ink] = [:]

    func setErrors(_ errors: ErrorMarks, regions: [WordRegion], number: Int) {
        self.regions = regions
        self.number = number
        var here: [Position:ErrorMarks.Ink] = [:]
        for region in regions {
            if let ink = errors.ink(at:region.position) { here[region.position] = ink }
        }
        guard inks != here else { return }
        inks = here
        setNeedsDisplay()
    }

    // La palette de nuit est inversée après composition de la page.
    private func color(_ ink: ErrorMarks.Ink) -> CGColor {
        switch ink {
        case .current: return UIColor(rgb:night ? 0x008782 : 0xCC1633).cgColor
        case .previous: return UIColor(rgb:night ? 0x1A655D : 0xC4616F).cgColor
        case .peeked: return UIColor(rgb:night ? 0xFFFFFF - PageInk.peeked(night:true) : PageInk.peeked(night:false)).cgColor
        }
    }

    // Les lignes s’écartent sans changer de dessin : la feuille est tracée une fois,
    // puis chaque ligne est posée plus bas, au pixel près.
    private func drawSheet(_ page: CGPDFPage, in ctx: CGContext, scale: CGFloat) {
        guard lead > 0 else { drawVector(page,in:ctx,scale:scale); return }
        let density = contentScaleFactor, unit = scale * density
        let width = Int((bounds.width * density).rounded(.up)), height = Int((Mushaf.size.height * unit).rounded(.up))
        guard let space = CGColorSpace(name:CGColorSpace.sRGB),
              let sheet = CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,space:space,
                                    bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { drawRows(page,in:ctx,scale:scale); return }
        sheet.translateBy(x:0,y:CGFloat(height) - Mushaf.size.height * unit)
        sheet.scaleBy(x:unit,y:unit)
        sheet.drawPDFPage(page)
        guard let image = sheet.makeImage() else { drawRows(page,in:ctx,scale:scale); return }
        for row in 1...15 {
            let top = (Mushaf.cut(after:row - 1) * unit).rounded()
            let bottom = row == 15 ? CGFloat(height) : (Mushaf.cut(after:row) * unit).rounded()
            guard let line = image.cropping(to:CGRect(x:0,y:top,width:CGFloat(width),height:bottom - top)) else { continue }
            let shift = (lead * CGFloat(row - 1) * unit).rounded()
            UIImage(cgImage:line,scale:density,orientation:.up).draw(at:CGPoint(x:0,y:(top + shift) / density))
        }
    }

    private func drawVector(_ page: CGPDFPage, in ctx: CGContext, scale: CGFloat) {
        ctx.saveGState()
        ctx.translateBy(x: 0, y: Mushaf.size.height * scale)
        ctx.scaleBy(x: scale, y: -scale)
        ctx.drawPDFPage(page)
        ctx.restoreGState()
    }

    // Même résultat sans image intermédiaire, si la mémoire manque.
    private func drawRows(_ page: CGPDFPage, in ctx: CGContext, scale: CGFloat) {
        for row in 1...15 {
            let top = Mushaf.cut(after:row - 1) * scale, bottom = Mushaf.cut(after:row) * scale
            ctx.saveGState()
            ctx.translateBy(x:0,y:lead * CGFloat(row - 1) * scale)
            ctx.clip(to:CGRect(x:0,y:top,width:bounds.width,height:bottom - top))
            drawVector(page,in:ctx,scale:scale)
            ctx.restoreGState()
        }
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), let page else { return }
        let scale = bounds.width / Mushaf.size.width
        ctx.saveGState()
        // Le blanc devient noir la nuit : l’inversion finale garde les composantes RVB
        // du tajwid, y compris les bleus et les rouges aux canaux nuls.
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fill(bounds)
        // Poser les couleurs sur le papier avant de tracer les lettres et les erreurs.
        ctx.saveGState()
        ctx.scaleBy(x:scale,y:scale)
        let bands = highlights.flatMap { passage in
            WordRegion.markerBands(for:passage,on:number,regions:regions,lead:lead).map { (passage.tone,$0) }
        }
        for (tone,band) in bands {
            let fill = tone.ink
            if night {
                var r:CGFloat = 0, g:CGFloat = 0, b:CGFloat = 0, a:CGFloat = 0
                fill.getRed(&r,green:&g,blue:&b,alpha:&a)
                UIColor(red:1-r,green:1-g,blue:1-b,alpha:0.23).setFill()
            } else { fill.withAlphaComponent(0.33).setFill() }
            UIBezierPath(roundedRect:band.insetBy(dx:-0.6,dy:-0.5),cornerRadius:5).fill()
        }
        ctx.restoreGState()
        // Isoler les tracés vectoriels du papier. SourceAtop conserve leur alpha,
        // y compris les bords lissés, et remplace aussi les couleurs du tajwid.
        let tint = !inks.isEmpty
        if tint { ctx.beginTransparencyLayer(auxiliaryInfo:nil) }
        drawSheet(page,in:ctx,scale:scale)
        if tint {
            ctx.saveGState()
            ctx.scaleBy(x:scale,y:scale)
            ctx.setBlendMode(.sourceAtop)
            // Les erreurs de la séance passent en dernier, au-dessus des mots voisins.
            for ink in [ErrorMarks.Ink.previous,.peeked,.current] {
                ctx.setFillColor(color(ink))
                for region in regions where inks[region.position] == ink {
                    // Inclure les signes vocaliques sans atteindre la ligne voisine.
                    ctx.fill(region.rect(page:number,lead:lead).insetBy(dx:-1,dy:-2.5))
                }
            }
            ctx.restoreGState()
            ctx.endTransparencyLayer()
        }
        ctx.restoreGState()
        if night {
            ctx.saveGState()
            ctx.setBlendMode(.difference)
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fill(bounds)
            ctx.restoreGState()
        }
    }
}

private final class Marks: UIView {
    var number = 0
    var lead: CGFloat = 0
    var regions: [WordRegion] = []
    var words: [Word] = []
    var selection: Position?
    var showVerse = false
    var word: Position?
    var hiddenWords: Set<Position> = []
    var flagged: ErrorMarks = ErrorMarks()
    var night = false

    var passages: [PassageMark] = []
    var draft: MarkerDraft?

    private func drawDraft(_ selection:PassageMark) {
        let color = selection.tone.ink
        color.withAlphaComponent(night ? 0.30 : 0.32).setFill()
        color.withAlphaComponent(0.95).setStroke()
        for rect in WordRegion.markerBands(for:selection,on:number,regions:regions,lead:lead) {
            let path = UIBezierPath(roundedRect:rect.insetBy(dx:-0.6,dy:-0.5),cornerRadius:5)
            path.fill()
            path.lineWidth = 1.4
            path.stroke()
        }
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let scale = bounds.width / Mushaf.size.width
        ctx.scaleBy(x: scale, y: scale)
        if let selection = draft?.selection { drawDraft(selection) }
        if !hiddenWords.isEmpty {
            let paperColor = night ? UIColor.black : .white
            let guide = UIColor(rgb: night ? 0x352D32 : 0xECE6EA)
            var lines: [CGRect] = []
            paperColor.setFill()
            for item in regions where hiddenWords.contains(item.position) {
                let frame = item.rect(page: number, lead: lead)
                ctx.fill(frame.insetBy(dx: -1.6, dy: -3))
                if let last = lines.last, last.midY == frame.midY, last.minX - frame.maxX < 8 {
                    lines[lines.endIndex - 1] = last.union(frame)
                } else {
                    lines.append(frame)
                }
            }
            guide.setFill()
            for line in lines {
                ctx.fill(CGRect(x: line.minX, y: line.maxY, width: line.width, height: 0.7))
            }
        }
        // Un gris bleuté discret : le verset choisi ou écouté, puis le mot suivi.
        if showVerse, let selection, !hiddenWords.contains(selection) {
            var excluded = hiddenWords
            for item in regions where item.position.key == selection.key && flagged.missed(at:item.position) {
                excluded.insert(item.position)
            }
            UIColor(rgb: night ? 0xCFD6FA : 0x29446C).withAlphaComponent(night ? 0.14 : 0.075).setFill()
            for band in WordRegion.verseBands(for: selection, on: number, regions: regions, hidden: excluded, lead: lead) {
                UIBezierPath(roundedRect: band.insetBy(dx: -1, dy: -1), cornerRadius: 5).fill()
            }
        }
        guard let word, !hiddenWords.contains(word), !flagged.missed(at:word),
              let area = regions.first(where: { $0.position == word }) else { return }
        UIColor(rgb: night ? 0xD7DEFC : 0x55698C).withAlphaComponent(night ? 0.27 : 0.20).setFill()
        UIBezierPath(roundedRect: area.rect(page: number, lead: lead).insetBy(dx: -1, dy: -1), cornerRadius: 5).fill()
    }
}

private final class PageViewport: UIScrollView, UIScrollViewDelegate {
    private let document: CGPDFDocument?
    private let colored: CGPDFDocument?
    private var showingColors = false
    private let canvas = UIView()
    private let paper = Paper()
    private let marks = Marks()
    private var atlas: Mushaf?
    private var previousSize = CGSize.zero
    private var layout: PageLayout?
    private var failedSheet: Int?
    private lazy var turn = UIPanGestureRecognizer(target: self, action: #selector(dragPage(_:)))
    private var neighbour: UIView?
    private var turnDirection = 0
    private var settling = false
    private var restingX: CGFloat = 0
    var exam = false
    var masked = false
    var picking = false
    var selectWord: ((Position) -> Void)?
    var toggleDisplay: (() -> Void)?
    var turnPage: ((Int) -> Void)?

    init(atlas: Mushaf) {
        let base = CGPDFDocument(atlas.pdf as CFURL)
        document = base
        colored = atlas.edition == .madani1405 ? CGPDFDocument(atlas.tajwidPDF as CFURL) : base
        super.init(frame: .zero)
        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = 4
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        paper.contentMode = .redraw
        marks.contentMode = .redraw
        marks.backgroundColor = .clear
        marks.isOpaque = false
        marks.isUserInteractionEnabled = false
        marks.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        canvas.clipsToBounds = true
        addSubview(canvas)
        canvas.addSubview(paper)
        paper.addSubview(marks)
        let single = UITapGestureRecognizer(target: self, action: #selector(tap(_:)))
        let double = UITapGestureRecognizer(target: self, action: #selector(toggleZoom(_:)))
        double.numberOfTapsRequired = 2
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(translateWord(_:)))
        hold.minimumPressDuration = 0.35
        single.require(toFail: hold)
        double.numberOfTouchesRequired = 2
        addGestureRecognizer(hold)
        addGestureRecognizer(single)
        addGestureRecognizer(double)
        turn.maximumNumberOfTouches = 1
        addGestureRecognizer(turn)
        panGestureRecognizer.require(toFail: turn)
    }

    required init?(coder: NSCoder) { fatalError("Initialisation par code uniquement") }

    func show(reader: Reader, number: Int, selection: Position, tajwid: Bool, night: Bool, highlightWord: Bool, highlight: Bool,
              recited: Position?, hidden: Set<Position>, flagged: ErrorMarks, passages:[PassageMark], draft:MarkerDraft?) {
        marks.passages = passages
        marks.draft = draft
        let changed = marks.number != number
        let errorsChanged = flagged != marks.flagged
        if changed || paper.night != night || (neighbour != nil && errorsChanged) ||
           showingColors != tajwid || exam || (neighbour != nil && marks.hiddenWords != hidden) {
            clearTurn()
        }
        if changed {
            setNeedsLayout()
        }
        if changed || showingColors != tajwid || paper.night != night {
            let source = tajwid ? colored : document
            let sheet = reader.corpus.mushaf.sheetNumber(page: number, tajwid: tajwid, night: night)
            let key = tajwid ? sheet + 604 : sheet
            guard key != failedSheet else { return }
            guard let page = source?.page(at: sheet),
                  let words = changed ? (try? reader.pageWords()) : marks.words else {
                failedSheet = key
                let previous = marks.selection
                DispatchQueue.main.async {
                    if let previous { reader.select(previous) }
                    reader.failed = true
                }
                return
            }
            failedSheet = nil
            atlas = reader.corpus.mushaf
            paper.page = page
            marks.number = number
            marks.regions = reader.corpus.mushaf.pages[number - 1]
            marks.words = words
            showingColors = tajwid
            if changed {
                setZoomScale(1, animated: false)
                updateResolution()
            }
            paper.night = night
            paper.setNeedsDisplay()
        }
        paper.setHighlights(passages,excluding:draft?.editing,regions:marks.regions,number:number)
        let moved = selection != marks.selection
        let maskChanged = marks.hiddenWords != hidden
        marks.hiddenWords = hidden
        marks.flagged = flagged
        if changed || errorsChanged {
            paper.setErrors(flagged, regions:marks.regions, number:number)
        }
        marks.night = night
        marks.selection = selection
        marks.showVerse = highlight
        // Page cachée, le dernier mot récité prend la place du mot suivi.
        marks.word = draft != nil ? nil : highlightWord ? selection : recited
        marks.setNeedsDisplay()
        failedSheet = nil
        if changed || maskChanged { rebuildAccessibility() }
        if moved && zoomScale > 1, let area = marks.regions.first(where: { $0.position == selection }) {
            let target = area.rect(page: number, lead: marks.lead)
            let scale = paper.bounds.width / Mushaf.size.width
            let local = target.applying(CGAffineTransform(scaleX: scale, y: scale))
            scrollRectToVisible(paper.convert(local, to: self).insetBy(dx: -10, dy: -10), animated: false)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let atlas, marks.number > 0, bounds.width > 0, bounds.height > 0 else { return }
        let place = PageLayout(page: marks.number, edition: atlas.edition, available: bounds.size)
        guard bounds.size != previousSize || layout != place else { return }
        clearTurn()
        previousSize = bounds.size
        layout = place
        paper.lead = place.lead
        marks.lead = place.lead
        setZoomScale(1, animated: false)
        let window = place.window, size = place.size, ratio = place.scale
        canvas.frame = CGRect(x: 0, y: 0, width: window.width * ratio, height: window.height * ratio)
        // Seul le blanc extérieur sort de la fenêtre. La page et toutes ses zones restent solidaires.
        paper.frame = CGRect(x: -window.minX * ratio, y: -window.minY * ratio,
                             width: size.width * ratio, height: size.height * ratio)
        marks.frame = paper.bounds
        contentSize = canvas.bounds.size
        centerPage()
        contentOffset = CGPoint(x: -contentInset.left, y: -contentInset.top)
        updateResolution()
        rebuildAccessibility()
        #if DEBUG && targetEnvironment(simulator)
        if marks.number == 603 && ProcessInfo.processInfo.arguments.contains("-Tourner") {
            prepareTurn(1)
            moveTurn(bounds.width / 2)
        }
        #endif
    }

    private func centerPage() {
        let dx = max(0, (bounds.width - canvas.frame.width) / 2)
        let dy = max(0, (bounds.height - canvas.frame.height) / 2)
        contentInset = UIEdgeInsets(top: dy, left: dx, bottom: dy, right: dx)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { canvas }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerPage()
        if zoomScale > 1.001 { clearTurn() }
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        updateResolution()
    }

    private func updateResolution() {
        // Limiter la taille du tampon sur les grands écrans pendant le zoom.
        let density = min(traitCollection.displayScale * zoomScale, 4608 / max(1, paper.bounds.height))
        for layerView in [paper as UIView, marks as UIView] {
            guard layerView.contentScaleFactor != max(1, density) else { continue }
            layerView.contentScaleFactor = max(1, density)
            layerView.setNeedsDisplay()
        }
    }

    private var heldWord: Position?
    private var heldPoint = CGPoint.zero
    private var draggingMark = false
    var extendPassage: ((Position,Position) -> Void)?

    private func word(at gesture: UIGestureRecognizer) -> Position? {
        guard !exam, !settling, paper.bounds.width > 0,
              canvas.bounds.contains(gesture.location(in:canvas)) else { return nil }
        let loc = gesture.location(in:paper)
        let factor = Mushaf.size.width / paper.bounds.width
        return atlas?.hit(CGPoint(x:loc.x * factor,y:loc.y * factor), on:marks.number, lead:marks.lead)
    }

    @objc private func tap(_ gesture: UITapGestureRecognizer) {
        if marks.draft != nil {
            if let p = word(at:gesture) { selectWord?(p) }
        } else if picking, let p = word(at:gesture), p != marks.selection {
            selectWord?(p)
        } else { toggleDisplay?() }
    }

    @objc private func translateWord(_ gesture: UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began:
            heldWord = nil
            draggingMark = false
            guard let p = word(at:gesture), !marks.hiddenWords.contains(p) else { return }
            if !masked {
                heldWord = p
                heldPoint = gesture.location(in:self)
            }
            selectWord?(p)
        case .changed, .ended:
            defer { if gesture.state == .ended { heldWord = nil } }
            guard let start = heldWord, let end = word(at:gesture), !masked, !exam else { return }
            if !draggingMark {
                let point = gesture.location(in:self)
                guard start != end, hypot(point.x-heldPoint.x,point.y-heldPoint.y) > 10 else { return }
                draggingMark = true
                UISelectionFeedbackGenerator().selectionChanged()
            }
            extendPassage?(start,end)
        default: heldWord = nil
        }
    }

    @objc private func toggleZoom(_ gesture: UITapGestureRecognizer) {
        if zoomScale > 1.001 { setZoomScale(1, animated: true); return }
        let loc = gesture.location(in: canvas)
        zoom(to: CGRect(x: loc.x - bounds.width / 4, y: loc.y - bounds.height / 4,
                        width: bounds.width / 2, height: bounds.height / 2), animated: true)
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === turn else { return super.gestureRecognizerShouldBegin(gestureRecognizer) }
        let velocity = turn.velocity(in: self)
        return !exam && !settling && zoomScale <= 1.001 && !isZooming &&
            abs(velocity.x) > abs(velocity.y) && marks.number > 0
    }

    private func prepareTurn(_ direction: Int) {
        clearTurn()
        let number = marks.number + direction
        guard let atlas, (1...atlas.pages.count).contains(number), !exam else { return }
        let sheet = atlas.sheetNumber(page: number, tajwid: showingColors, night: paper.night)
        guard let page = (showingColors ? colored : document)?.page(at: sheet) else { return }
        let next = UIView(frame: bounds)
        next.isUserInteractionEnabled = false
        next.accessibilityElementsHidden = true
        next.backgroundColor = paper.night ? .black : .white
        let place = PageLayout(page: number, edition: atlas.edition, available: bounds.size)
        let window = place.window, ratio = place.scale
        let crop = UIView(frame: CGRect(x: (bounds.width - window.width * ratio) / 2,
                                        y: (bounds.height - window.height * ratio) / 2,
                                        width: window.width * ratio, height: window.height * ratio))
        crop.clipsToBounds = true
        let preview = Paper(frame: CGRect(x: -window.minX * ratio, y: -window.minY * ratio,
                                           width: place.size.width * ratio, height: place.size.height * ratio))
        preview.page = page
        preview.lead = place.lead
        preview.night = paper.night
        preview.setErrors(marks.flagged, regions:atlas.pages[number - 1], number:number)
        crop.addSubview(preview)
        next.addSubview(crop)
        preview.setHighlights(marks.passages,excluding:marks.draft?.editing,regions:atlas.pages[number - 1],number:number)
        if masked || marks.draft != nil {
            let mask = Marks(frame: preview.bounds)
            mask.backgroundColor = .clear
            mask.isOpaque = false
            mask.number = number
            mask.lead = place.lead
            mask.regions = atlas.pages[number - 1]
            if masked { mask.hiddenWords = Set(mask.regions.map(\.position)) }
            mask.draft = marks.draft
            mask.night = paper.night
            preview.addSubview(mask)
        }
        // Une ombre étroite suit exactement le bord de la feuille.
        let fold = CAGradientLayer()
        fold.frame = CGRect(x: direction > 0 ? bounds.width - 30 : -30, y: 0, width: 60, height: bounds.height)
        fold.startPoint = CGPoint(x: 0, y: 0.5)
        fold.endPoint = CGPoint(x: 1, y: 0.5)
        let shadow = paper.night ? UIColor.white : UIColor.black
        fold.colors = [0.0, 0.05, 0.21, 0.07, 0.0].map { shadow.withAlphaComponent(CGFloat($0)).cgColor }
        fold.locations = [0, 0.39, 0.5, 0.52, 1]
        next.layer.addSublayer(fold)
        addSubview(next)
        restingX = canvas.center.x
        neighbour = next
        turnDirection = direction
        moveTurn(0)
    }

    private func moveTurn(_ dx: CGFloat) {
        canvas.center.x = restingX + dx
        neighbour?.center.x = bounds.midX + dx - CGFloat(turnDirection) * bounds.width
    }

    private func clearTurn() {
        guard let next = neighbour else { return }
        neighbour = nil
        next.removeFromSuperview()
        canvas.center.x = restingX
        settling = false
        turnDirection = 0
    }

    @objc private func dragPage(_ pan: UIPanGestureRecognizer) {
        guard !settling, !exam, zoomScale <= 1.001 else { return }
        let x = pan.translation(in: self).x
        if pan.state == .began || pan.state == .changed {
            let direction = x > 0 ? 1 : -1
            if direction != turnDirection { prepareTurn(direction) }
            if neighbour != nil { moveTurn(min(bounds.width, max(-bounds.width, x))) }
            return
        }
        guard let next = neighbour else { return }
        let delta = turnDirection
        let projected = (x + 0.14 * pan.velocity(in: self).x) * CGFloat(delta)
        let commit = pan.state == .ended && projected >= bounds.width * 0.5
        settling = true
        let target = commit ? CGFloat(delta) * bounds.width : 0
        let duration = UIAccessibility.isReduceMotionEnabled ? 0 : 0.1 + 0.12 * abs(target - x) / bounds.width
        UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
            self.moveTurn(target)
        } completion: { [weak self] _ in
            guard let self, self.neighbour === next else { return }
            if commit {
                self.turnPage?(delta)
                // Laisser le nouvel exemplaire en place jusqu’à la mise à jour de SwiftUI.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                    if self?.neighbour === next { self?.clearTurn() }
                }
            } else { self.clearTurn() }
        }
    }

    override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        guard !exam, zoomScale <= 1.001, direction == .right || direction == .left else { return false }
        let delta = direction == .right ? 1 : -1
        guard (1...604).contains(marks.number + delta) else { return false }
        turnPage?(delta)
        return true
    }

    private func rebuildAccessibility() {
        let factor = paper.bounds.width / Mushaf.size.width
        paper.accessibilityElements = zip(marks.regions, marks.words).compactMap { area, word -> WordButton? in
            guard !marks.hiddenWords.contains(area.position) else { return nil }
            let element = WordButton(accessibilityContainer: paper)
            element.accessibilityLabel = word.arabic
            element.accessibilityLanguage = "ar"
            element.accessibilityTraits = .button
            element.accessibilityFrameInContainerSpace = area.rect(page: marks.number, lead: marks.lead)
                .applying(CGAffineTransform(scaleX: factor, y: factor))
            element.action = { [weak self] in self?.selectWord?(area.position) }
            return element
        }
    }
}

private final class WordButton: UIAccessibilityElement {
    var action: (() -> Void)?
    override func accessibilityActivate() -> Bool { action?(); return true }
}

private struct ReaderEvents: ViewModifier {
    let reader: Reader
    let voice: RecitationController
    let lensOpen: Bool
    @Binding var paperOpen: Bool
    func body(content: Content) -> some View {
        content
            .onAppear { WidgetSync.send(reader) }
            .onChange(of: voice.active) { _, active in if !active { reader.learning.flushWords(); WidgetSync.send(reader) } }
            .onChange(of: reader.position) { _, _ in
                if voice.interrupted != nil && !voice.active { voice.dismissResume() }
            }
            // Un mot entendu chez un autre n’entre pas dans son vocabulaire.
            .onChange(of: !voice.translating && (lensOpen || voice.state == .following)
                      ? reader.focusedWord(following:voice.state == .following) : nil) { _, word in
                if let word, !reader.study.masked && !reader.study.exam { reader.learning.encounter([word]) }
            }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { event in
                if let type = event.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                   type == AVAudioSession.InterruptionType.began.rawValue { voice.interrupt(reader) }
            }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { event in
                if let reason = event.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                   reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { voice.interrupt(reader) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .clipFailed)) { _ in
                voice.errorMessage = "Impossible d’enregistrer cet extrait sur l’iPhone."
            }
            .onOpenURL { url in
                guard url.scheme == "lafzya", !voice.active, !reader.study.exam else { return }
                if url.host == "reviser" { reader.panel = .program }
                if url.host == "lecture" { resume() }
            }
            // Le rappel touché, au lancement comme en cours de lecture.
            .onChange(of: ReminderDesk.shared.opened, initial: true) { _, goal in
                guard let goal else { return }
                ReminderDesk.shared.opened = nil
                guard !voice.active, !reader.study.exam else { return }
                switch goal {
                case .session: reader.panel = .planning
                case .words: reader.panel = .vocabulary
                case .reading: resume()
                }
            }
    }

    // Le widget et le rappel montrent sa propre page. Le Moushaf papier y ramène lui-même en se fermant.
    private func resume() {
        reader.panel = nil
        if paperOpen { paperOpen = false } else { reader.returnHome() }
    }
}
