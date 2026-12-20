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
    @State private var editingAudio = false
    @State private var historyChapter: Chapter?
    @State private var safeInsets = EdgeInsets()
    @State private var choices = false
    @State private var selectedMode: ReaderMode?
    @AppStorage("reader.mode") private var mode = ReaderMode.recite
    @State private var speaker = SurahPlayer()
    @AppStorage("showErrorMarks") private var showErrors = true
    private var chromeAnimation: Animation? { reduceMotion ? nil : .easeOut(duration:0.13) }
    private var canRead: Bool {
        scenePhase == .active && welcomeCompleted && !editingAudio && historyChapter == nil &&
        reader.panel == nil && !reader.study.masked && !reader.study.exam
    }
    private var visiblePassages: [PassageMark] {
        reader.study.exam || reader.study.masked ? [] : reader.highlights
    }
    private var translating: Bool {
        reader.showsTranslation(manual:lensOpen, playback:speaker.active, microphone:voice.state)
    }
    private var palette: Palette { Palette(night: reader.night) }
    private var focusedWord: Position? { speaker.active ? (speaker.word == nil ? nil : reader.position) : reader.focusedWord(following: voice.state == .following) }

    private var page: some View {
        GeometryReader { area in
            let insets = expanded ? safeInsets : area.safeAreaInsets
            readingSurface
                .padding(.top,insets.top)
                // Conserver au moins 20 points devant l’indicateur d’accueil.
                .padding(.bottom,insets.bottom > 0 ? max(20,insets.bottom - 12) : 4)
                .ignoresSafeArea(.container,edges:.vertical)
                .onChange(of:area.safeAreaInsets,initial:true) { _, value in
                    if !expanded { safeInsets = value }
                }
        }
        .statusBarHidden(expanded)
        .persistentSystemOverlays(expanded ? .hidden : .automatic)
        .background(palette.paper.ignoresSafeArea())
        .foregroundStyle(Color(uiColor:palette.ink))
    }

    private var readingSurface: some View {
        VStack(spacing: 0) {
            toolbar.disabled(reader.study.exam || reader.marker != nil)
                .modifier(ReaderChrome(hidden:expanded,offset:-8,animation:chromeAnimation))
            PrintedPage(reader: reader, number: reader.page, selection: reader.position,
                        tajwid: reader.tajwid, night: reader.night,
                        highlightWord: !reader.study.masked && focusedWord != nil,
                        highlight: !reader.study.masked && (voice.state == .following || translating || reader.locator == reader.position),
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
                        reveal: { speaker.stop(); voice.stop(); setFullScreen(false); lensOpen = true }, toggle: { setFullScreen(!expanded) },
                        manualTurn: { speaker.stop(); voice.stop() })
                .id(reader.edition)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .top) {
                    if let p = voice.interrupted, !voice.active {
                        HStack(spacing: 10) {
                            Button { voice.continueFromPause(reader) } label: {
                                VStack {
                                    Label("Reprendre · \(p.chapter):\(p.verse)",systemImage:"mic.fill").font(.subheadline.bold())
                                    if !voice.context.isEmpty { Text(voice.context).font(.custom(Typeface.hafs, fixedSize:21)) }
                                }
                            }
                            Button { voice.dismissResume() } label: {
                                Image(systemName:"xmark").frame(width:44,height:44)
                            }.accessibilityLabel("Fermer")
                        }
                        .buttonStyle(.plain).padding(.leading,16).padding(.vertical,6)
                        .foregroundStyle(.white).background(Palette.mulberry,in:RoundedRectangle(cornerRadius:20))
                    } else if voice.paused {
                        Button { voice.resume(reader.study) } label: {
                            Label((reader.study.latest?.kind.title ?? "Pause") + " · Reprendre", systemImage: "play.fill")
                                .font(.subheadline.bold()).padding(12)
                                .foregroundStyle(.white).background(Palette.mulberry, in: Capsule())
                        }.padding(.top, 5)
                    } else if let issue = reader.study.latest, !reader.study.exam {
                        Button { reader.study.clearNotice() } label: {
                            Label("\(issue.kind.title) · \(issue.position.chapter):\(issue.position.verse) · mot \(issue.position.index + 1)",
                                  systemImage: "exclamationmark.circle")
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .foregroundStyle(.white).background(Palette.mulberry, in: Capsule())
                        }
                        .padding(.top, 5)
                        .task(id: issue.id) {
                            try? await Task.sleep(for: .seconds(3))
                            if !Task.isCancelled && reader.study.latest?.id == issue.id { reader.study.clearNotice() }
                        }
                    }
                }
                .accessibilityAction(.escape) { setFullScreen(false) }
            Group {
                if let draft = reader.marker { MarkerControls(reader:reader,draft:draft) }
                else { dock }
            }.frame(height:ReaderDock.height)
                .modifier(ReaderChrome(hidden:expanded,offset:8,animation:chromeAnimation))
        }
        .overlay {
            if expanded {
                VStack(spacing:0) {
                    Color.clear.frame(height:48).contentShape(Rectangle()).onTapGesture { setFullScreen(false) }
                    Spacer()
                    Color.clear.frame(height:ReaderDock.height).contentShape(Rectangle()).onTapGesture { setFullScreen(false) }
                }.accessibilityHidden(true)
            }
        }
        .overlay(alignment:.bottomTrailing) {
            if choices {
                ModeChoices(mode:mode) { selection in
                    withAnimation(chromeAnimation) { choices = false }
                    if let selection { mode = selection; selectedMode = selection }
                }.transition(.opacity)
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
        .modifier(ReaderEvents(reader:reader, voice:voice, lensOpen:lensOpen))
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
            else if args.contains("-Modes") { choices = true }
            else if args.contains("-Reglages") { reader.panel = .options }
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
                reader.study.begin(at: reader.position, temporary:true)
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
                }
                voice.simulateLock()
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
        .task(id: reader.locator) {
            guard reader.locator != nil else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { reader.locator = nil }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { speaker.stop(); voice.interrupt(reader); reader.learning.flushWords(); WidgetSync.send(reader) }
        }
        .onChange(of:reader.marker != nil) { _, editing in
            if editing {
                expanded = false
                lensOpen = false
                choices = false
                reader.locator = nil
            }
        }
        .onChange(of: reader.panel) { _, panel in
            if panel != nil {
                reader.marker = nil
                reader.markerUndo = nil
                choices = false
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
        ReaderDock(reader:reader, voice:voice, speaker:speaker, lensOpen:$lensOpen,
                   showErrors:$showErrors, mode:mode, choices:$choices, selectedMode:$selectedMode, focusedWord:focusedWord, translating:translating, settings:$editingAudio,
                   openHistory:{ historyChapter = reader.reading.chapter })
            .onChange(of:speaker.playhead) { _, head in
                guard let head, speaker.active else { return }
                let fallback = Position(chapter:head.chapter,verse:head.verse,index:0)
                reader.select(head.position(in:reader.corpus.mushaf) ?? fallback)
            }
            .alert("Écoute", isPresented:Binding(get:{ speaker.message != nil },set:{ if !$0 { speaker.message = nil } })) {
                Button("Fermer",role:.cancel) {}
            } message: { Text(speaker.message ?? "") }
    }

    private var toolbarDetail: String {
        if let drill = voice.drill, drill.courseTail != nil {
            let from = drill.first.verse, to = drill.last.verse
            let verses = from == to ? "Verset \(from)" : "Versets \(from) à \(to)"
            return "\(verses)  ·  Page \(reader.page)"
        }
        return "Page \(reader.page)  ·  Juz \(reader.section.juz)  ·  Hizb \(reader.section.hizb)"
    }

    private var toolbar: some View {
        HStack(spacing: 0) {
            optionsMenu
            Button { reader.panel = .chapters } label: {
                VStack(spacing: 1) {
                    HStack(spacing: 7) {
                        Text(reader.reading.chapter.name)
                            .font(.system(size: 21, weight: .bold, design: .serif))
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(palette.berry)
                    }
                    Text(toolbarDetail)
                        .font(.system(size: 12, weight: .medium)).monospacedDigit()
                        .foregroundStyle(palette.muted)
                }
                .lineLimit(1).minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("\(reader.reading.chapter.name), \(toolbarDetail)")
            .accessibilityHint("Choisir une page, une sourate ou un verset")
            Button { reader.toggleBookmark() } label: {
                Image(systemName: reader.bookmarkHere == nil ? "bookmark" : "bookmark.fill")
                    .foregroundStyle(reader.bookmarkHere == nil ? palette.accent : palette.berry)
                    .contentTransition(.opacity)
                    .animation(chromeAnimation,value:reader.bookmarkHere != nil)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(ReaderControlStyle())
            .accessibilityLabel(reader.bookmarkHere == nil ? "Ajouter un marque-page" : "Retirer le marque-page")
        }
        .font(.system(size: 18, weight: .medium))
        .buttonStyle(.plain)
        .foregroundStyle(palette.accent)
        .padding(.horizontal, 12)
        .frame(height: 48)
    }

    private var optionsMenu: some View {
        Button { reader.panel = .home } label: {
            Image(systemName: "line.3.horizontal").frame(width: 44, height: 44).contentShape(Rectangle())
        }.accessibilityLabel("Accueil, statistiques et réglages")
    }
}

// Ces deux barres gardent leur place dans la pile pendant le fondu.
private struct ReaderChrome: ViewModifier {
    let hidden: Bool
    let offset: CGFloat
    let animation: Animation?
    func body(content: Content) -> some View {
        content.opacity(hidden ? 0 : 1)
            .offset(y:hidden ? offset : 0)
            .animation(animation,value:hidden)
            .allowsHitTesting(!hidden)
            .accessibilityHidden(hidden)
    }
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
    private var highlightPage = 0
    private var highlights: [PassageMark] = []
    private var bands: [(MarkerTone,CGRect)] = []

    func setHighlights(_ all:[PassageMark], excluding edited:UUID?, regions:[WordRegion], number:Int) {
        guard let first = regions.first?.position, let last = regions.last?.position else { return }
        let here = all.filter { $0.id != edited && $0.last.order >= first.order && $0.first.order <= last.order }
        guard highlightPage != number || here != highlights else { return }
        highlightPage = number
        highlights = here
        bands = here.flatMap { passage in
            WordRegion.markerBands(for:passage,on:number,regions:regions).map { (passage.tone,$0) }
        }
        setNeedsDisplay()
    }

    private var current: [CGRect] = []
    private var previous: [CGRect] = []
    private var recitedFrame: CGRect?

    func setRecitedWord(_ position: Position?, regions: [WordRegion], number: Int) {
        let next = position.flatMap { p in
            regions.first(where: { $0.position == p })?.rect(page:number).insetBy(dx:0, dy:-2.5)
        }
        guard next != recitedFrame else { return }
        let old = recitedFrame
        recitedFrame = next
        // Restaurer la calligraphie du mot précédent et colorer uniquement le nouveau.
        let scale = bounds.width / Mushaf.size.width
        guard scale > 0 else { setNeedsDisplay(); return }
        for area in [old, next].compactMap({ $0 }) {
            setNeedsDisplay(area.applying(CGAffineTransform(scaleX:scale,y:scale)).integral)
        }
    }

    func setErrors(_ errors: ErrorMarks, regions: [WordRegion], number: Int) {
        var red: [CGRect] = [], gold: [CGRect] = []
        for region in regions {
            guard let ink = errors.ink(at: region.position) else { continue }
            // Inclure les signes vocaliques sans atteindre la ligne voisine.
            let frame = region.rect(page:number).insetBy(dx:-1, dy:-2.5)
            if ink == .current { red.append(frame) } else { gold.append(frame) }
        }
        guard current != red || previous != gold else { return }
        current = red
        previous = gold
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), let page else { return }
        let scale = bounds.width / Mushaf.size.width
        ctx.saveGState()
        // Préparer le fond avant l’inversion pour préserver les composantes RVB
        // du tajwid, y compris les bleus et les rouges aux canaux nuls.
        ctx.setFillColor((night ? UIColor(rgb: 0xE0EFDF) : UIColor.white).cgColor)
        ctx.fill(bounds)
        // Poser les couleurs sur le papier avant de tracer les lettres et les erreurs.
        ctx.saveGState()
        ctx.scaleBy(x:scale,y:scale)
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
        let tint = recitedFrame != nil || !current.isEmpty || !previous.isEmpty
        if tint { ctx.beginTransparencyLayer(auxiliaryInfo:nil) }
        ctx.saveGState()
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: scale, y: -scale)
        ctx.drawPDFPage(page)
        ctx.restoreGState()
        if tint {
            ctx.saveGState()
            ctx.scaleBy(x:scale,y:scale)
            ctx.setBlendMode(.sourceAtop)
            // La palette de nuit est inversée après composition de la page.
            if let recitedFrame {
                ctx.setFillColor(UIColor(rgb:night ? 0x992457 : 0x008552).cgColor)
                ctx.fill(recitedFrame)
            }
            ctx.setFillColor(UIColor(rgb:night ? 0x0029A5 : 0x966000).cgColor)
            for frame in previous { ctx.fill(frame) }
            ctx.setFillColor(UIColor(rgb:night ? 0x008782 : 0xCC1633).cgColor)
            for frame in current { ctx.fill(frame) }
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
    var regions: [WordRegion] = []
    var words: [Word] = []
    var selection: Position?
    var showSelection = false
    var showWord = false
    var hiddenWords: Set<Position> = []
    var flagged: ErrorMarks = ErrorMarks()
    var night = false

    var passages: [PassageMark] = []
    var draft: MarkerDraft?

    private func drawDraft(_ selection:PassageMark) {
        let color = selection.tone.ink
        color.withAlphaComponent(night ? 0.30 : 0.32).setFill()
        color.withAlphaComponent(0.95).setStroke()
        for rect in WordRegion.markerBands(for:selection,on:number,regions:regions) {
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
            let paperColor = UIColor(rgb: night ? 0x1F1020 : 0xffffff)
            let guide = UIColor(rgb: night ? 0x503047 : 0xF0E7EB)
            var lines: [CGRect] = []
            paperColor.setFill()
            for item in regions where hiddenWords.contains(item.position) {
                let frame = item.rect(page: number)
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
        guard showSelection, let selection, !hiddenWords.contains(selection),
              let area = regions.first(where: { $0.position == selection }) else { return }
        var excluded = hiddenWords
        for item in regions where item.position.key == selection.key && flagged.ink(at:item.position) != nil {
            excluded.insert(item.position)
        }
        let bands = WordRegion.verseBands(for: selection, on: number, regions: regions, hidden: excluded)
        UIColor(rgb: night ? 0xFFD4DC : 0xA6335C).withAlphaComponent(night ? 0.085 : 0.060).setFill()
        for band in bands {
            UIBezierPath(roundedRect: band.insetBy(dx: -1, dy: -1), cornerRadius: 5).fill()
        }
        guard showWord, !excluded.contains(selection) else { return }
        UIColor(rgb: 0xFF992E).withAlphaComponent(night ? 0.28 : 0.215).setFill()
        UIBezierPath(roundedRect: area.rect(page: number).insetBy(dx: -1, dy: -1), cornerRadius: 5).fill()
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
    private var previousWindow = CGRect.zero
    private var failedSheet: Int?
    private lazy var turn = UIPanGestureRecognizer(target: self, action: #selector(dragPage(_:)))
    private var neighbour: UIView?
    private var turnDirection = 0
    private var settling = false
    private var restingX: CGFloat = 0
    var exam = false
    var masked = false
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
        let visibleWord = recited.flatMap { p in
            hidden.contains(p) || flagged.ink(at:p) != nil ? nil : p
        }
        paper.setRecitedWord(visibleWord, regions:marks.regions, number:number)
        marks.night = night
        marks.selection = selection
        marks.showSelection = highlight
        marks.showWord = highlightWord
        marks.setNeedsDisplay()
        failedSheet = nil
        if changed || maskChanged { rebuildAccessibility() }
        if moved && zoomScale > 1, let area = marks.regions.first(where: { $0.position == selection }) {
            let target = area.rect(page: number)
            let scale = paper.bounds.width / Mushaf.size.width
            let local = target.applying(CGAffineTransform(scaleX: scale, y: scale))
            scrollRectToVisible(paper.convert(local, to: self).insetBy(dx: -10, dy: -10), animated: false)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard marks.number > 0, bounds.width > 0, bounds.height > 0 else { return }
        let window = Mushaf.window(page: marks.number)
        guard bounds.size != previousSize || previousWindow != window else { return }
        clearTurn()
        previousSize = bounds.size
        previousWindow = window
        setZoomScale(1, animated: false)
        let size = Mushaf.size
        let ratio = Mushaf.fit(page: marks.number, available: bounds.size)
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
        return atlas?.hit(CGPoint(x:loc.x * factor,y:loc.y * factor), on:marks.number)
    }

    @objc private func tap(_ gesture: UITapGestureRecognizer) {
        if marks.draft != nil {
            if let p = word(at:gesture) { selectWord?(p) }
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
        next.backgroundColor = paper.night ? UIColor(rgb: 0x1F1020) : .white
        let window = Mushaf.window(page: number)
        let ratio = Mushaf.fit(page: number, available: bounds.size)
        let crop = UIView(frame: CGRect(x: (bounds.width - window.width * ratio) / 2,
                                        y: (bounds.height - window.height * ratio) / 2,
                                        width: window.width * ratio, height: window.height * ratio))
        crop.clipsToBounds = true
        let preview = Paper(frame: CGRect(x: -window.minX * ratio, y: -window.minY * ratio,
                                           width: Mushaf.size.width * ratio, height: Mushaf.size.height * ratio))
        preview.page = page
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
            element.accessibilityFrameInContainerSpace = area.rect(page: marks.number)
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
    func body(content: Content) -> some View {
        content
            .onAppear { WidgetSync.send(reader) }
            .onChange(of: voice.active) { _, active in if !active { reader.learning.flushWords(); WidgetSync.send(reader) } }
            .onChange(of: reader.position) { _, _ in
                if voice.interrupted != nil && !voice.active { voice.dismissResume() }
            }
            .onChange(of: (lensOpen || voice.state == .following)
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
                if url.host == "lecture" { reader.panel = nil }
            }
    }
}
