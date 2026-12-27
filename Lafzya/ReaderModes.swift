import SwiftUI

private struct ReaderPressFeedback: ViewModifier {
    let pressed: Bool
    let scale: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduced

    func body(content: Content) -> some View {
        content
            .scaleEffect(pressed && !reduced ? scale : 1)
            .opacity(pressed && reduced ? 0.78 : 1)
            .animation(reduced ? nil : .easeOut(duration:pressed ? 0.075 : 0.13),value:pressed)
    }
}

struct ReaderControlStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .modifier(ReaderPressFeedback(pressed:configuration.isPressed,scale:0.96))
            .opacity(enabled ? 1 : 0.35)
            .contentShape(Rectangle())
    }
}

// Un seul panneau à la fois, posé sur la barre. Le Moushaf reste visible au-dessus.
// La fiche d’un mot laisse la phrase et la page actives : on passe d’un mot à l’autre sans la fermer.
// Pendant la traduction en direct, le verset entendu occupe le panneau, et la barre une fois replié.
enum ReaderSheet { case modes, options, listen, page, word, live }

// Un message court dans la première ligne, jamais sur la page.
private struct ReaderNote {
    struct Key: Identifiable {
        let title: String
        let action: () -> Void
        var id: String { title }
    }
    let id = UUID()
    let title: String
    let detail: String
    let keys: [Key]
}

private struct ReaderChoice: Identifiable {
    let title: String
    let symbol: String
    var on = false
    var dot = false
    var enabled = true
    let action: () -> Void
    var id: String { title }
}

// Pièces communes à la barre, au surlignage et au Moushaf papier.
struct BarMessage<Keys:View>: View {
    let ink: BarInk
    let title: String
    let detail: String
    var arabic = false
    var tap: (() -> Void)?
    @ViewBuilder let keys: () -> Keys

    var body: some View {
        HStack(spacing:6) {
            VStack(alignment:.leading,spacing:1) {
                Text(title).font(.system(size:16,weight:.bold)).foregroundStyle(ink.text)
                Text(detail).font(arabic ? .custom(Typeface.hafs,fixedSize:17) : .system(size:13.5,weight:.medium))
                    .foregroundStyle(ink.soft).frame(height:arabic ? 24 : nil)
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
            .contentShape(Rectangle())
            .onTapGesture { tap?() }
            .accessibilityElement(children:.combine)
            .accessibilityAddTraits(tap == nil ? [] : .isButton)
            keys()
        }
        .padding(.leading,24).padding(.trailing,14)
    }
}

struct BarKey: View {
    let ink: BarInk
    let title: String
    var hint = ""
    let action: () -> Void
    var body: some View {
        Button(action:action) {
            Text(title).font(.system(size:14.5,weight:.semibold)).lineLimit(1).fixedSize()
                .foregroundStyle(ink.text)
                .padding(.horizontal,13).frame(height:38)
                .background(ink.key,in:Capsule()).frame(height:44)
        }.accessibilityHint(hint)
    }
}

private struct BarRound: View {
    let ink: BarInk
    let symbol: String
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action:action) {
            Image(systemName:symbol).font(.system(size:14,weight:.bold)).foregroundStyle(ink.text)
                .frame(width:38,height:38).background(ink.key,in:Circle()).frame(width:40,height:44)
        }.accessibilityLabel(title)
    }
}

// Deux lignes de hauteur fixe. Leur contenu change, la page au-dessus ne bouge jamais.
struct ReaderDock: View {
    let reader: Reader
    let voice: RecitationController
    let speaker: SurahPlayer
    @Binding var lensOpen: Bool
    @Binding var showErrors: Bool
    @Binding var sheet: ReaderSheet?
    let focusedWord: Position?
    let translating: Bool
    let openHistory: () -> Void
    let openPaper: () -> Void
    @AppStorage("reciter") private var reciter = "ali-hudhaifi"
    @GestureState private var primaryPressed = false
    @State private var note: ReaderNote?
    @State private var draftReciter = ""
    @State private var draftFirst = 1
    @State private var draftLast = 1
    @State private var draftLoops = 1
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var ink: BarInk { Palette(night:reader.night).bar }
    private var study: Study { reader.study }
    private var running: Bool { voice.active || speaker.active }
    private var chapter: Chapter { reader.reading.chapter }

    var body: some View {
        ZStack(alignment:.bottom) {
            if let sheet {
                if sheet != .word {
                    Color.clear.contentShape(Rectangle())
                        .onTapGesture { show(behind) }
                        .accessibilityHidden(true)
                }
                panel(sheet)
                    .transition(reduced ? .opacity : .move(edge:.bottom).combined(with:.opacity))
            }
            bar
        }
        .buttonStyle(ReaderControlStyle())
        .foregroundStyle(ink.text)
        .onChange(of:running) { _,_ in
            if voice.translating { show(.live) }
            else {
                note = nil
                sheet = nil
            }
        }
        .onChange(of:lensOpen) { _,_ in note = nil }
        .onChange(of:focusedWord == nil) { _,none in if none && sheet == .word { show(nil) } }
        // La phrase du nouveau mot revient tout de suite, sans attendre la fin du message.
        .onChange(of:reader.position) { _,_ in if sheet == .word { note = nil } }
        .onChange(of:study.masked) { _,_ in note = nil }
        .task(id:note?.id) {
            guard note != nil else { return }
            try? await Task.sleep(for:.seconds(5))
            if !Task.isCancelled { note = nil }
        }
        #if DEBUG && targetEnvironment(simulator)
        .task {
            guard ProcessInfo.processInfo.arguments.contains("-Ecoute") else { return }
            do { try await Task.sleep(for:.milliseconds(400)) } catch { return }
            draftFirst = 1
            draftLast = chapter.count
            draftReciter = reciter
            sheet = .listen
        }
        #endif
    }

    private var bar: some View {
        VStack(spacing:0) {
            line
                .frame(maxWidth:.infinity).frame(height:ReaderLayout.line - 2).padding(.top,2)
                .opacity(covered ? 0 : 1)
                .allowsHitTesting(!covered)
                .accessibilityHidden(covered)
            controls.frame(height:ReaderLayout.row)
        }
        .background {
            // Panneau ouvert, son propre fond passe derrière les commandes.
            if sheet == nil {
                ink.page.overlay(alignment:.top) { ink.rule.frame(height:1).padding(.horizontal,20) }
            }
        }
    }

    private var covered: Bool { sheet != nil && sheet != .word }

    // Les options ouvertes pendant la traduction en direct se referment sur le grand texte.
    private var behind: ReaderSheet? { voice.translating && sheet == .options ? .live : nil }

    private func show(_ item:ReaderSheet?) {
        note = nil
        withAnimation(reduced ? nil : .easeOut(duration:0.2)) { sheet = item }
    }

    // MARK: Première ligne

    private var message: ReaderLine {
        ReaderLine(ReaderLine.State(
            microphone:voice.state, interrupted:voice.interrupted != nil, paused:voice.paused, flagged:study.latest != nil,
            undo:reader.markerUndo != nil && !running && !translating && !study.masked, note:note != nil,
            masked:study.masked, exam:study.exam, recognized:voice.translating ? voice.heard != nil : !study.spoken.isEmpty,
            translation:translating, away:!speaker.active && reader.homePage != reader.page, outcome:study.outcome != nil))
    }

    @ViewBuilder private var line: some View {
        switch message {
        case .resume:
            if let p = voice.interrupted {
                BarMessage(ink:ink,title:reader.place(p),detail:voice.context.isEmpty ? "Récitation interrompue" : voice.context,
                           arabic:!voice.context.isEmpty) {
                    BarKey(ink:ink,title:"Reprendre") { voice.continueFromPause(reader) }
                    BarRound(ink:ink,symbol:"xmark",title:"Fermer") { voice.dismissResume() }
                }
            }
        case .pause:
            BarMessage(ink:ink,title:study.latest?.kind.title ?? "Pause",detail:"Le suivi est en pause") {
                if study.masked { oneWord }
                BarKey(ink:ink,title:"Reprendre") { voice.resume(study) }
            }
        case .alert:
            if let issue = study.latest {
                BarMessage(ink:ink,title:issue.kind.title,detail:reader.place(issue.position) + ", mot \(issue.position.index + 1)",
                           tap:{ study.clearNotice() }) {
                    if study.masked { oneWord }
                }
            }
        case .undo:
            if let undo = reader.markerUndo {
                BarMessage(ink:ink,title:undo.message,detail:"Vous pouvez encore annuler") {
                    BarKey(ink:ink,title:"Favoris",hint:"Voir mes favoris et surlignages") { reader.panel = .bookmarks }
                    BarKey(ink:ink,title:"Annuler") { reader.undoMarker() }
                }
            }
        case .note:
            if let note {
                BarMessage(ink:ink,title:note.title,detail:note.detail) {
                    ForEach(note.keys) { key in BarKey(ink:ink,title:key.title,action:key.action) }
                }
            }
        case .hidden: hints
        case .preparing: BarMessage(ink:ink,title:"Préparation du micro",detail:"Un instant") { EmptyView() }
        case .searching:
            if voice.translating {
                BarMessage(ink:ink,title:voice.seeking ? "Lafzya cherche le verset" : "Lafzya écoute",
                           detail:voice.seeking ? "La voix est bien entendue" : "Approchez l’iPhone de la voix") { EmptyView() }
            } else {
                BarMessage(ink:ink,title:"Récitez",detail:drillPlace ?? "Lafzya trouve le passage") { EmptyView() }
            }
        case .ambiguous: BarMessage(ink:ink,title:"Continuez",detail:"Plusieurs passages se ressemblent") { EmptyView() }
        case .translation:
            VerseTranslation(reader:reader,tracking:running,focusedWord:focusedWord,
                             openPage:voice.translating ? { show(.live) } : voice.active ? nil : { show(.page) },
                             enlarge:voice.translating ? "Agrandir la traduction" : "Toute la page en français",
                             openWord:running || focusedWord == nil ? nil : { show(sheet == .word ? nil : .word) },
                             wordOpen:sheet == .word)
                // Ce verset n’est plus celui qu’on entend : il s’efface en attendant le suivant.
                .opacity(voice.seeking ? 0.4 : 1)
                .id(reader.position.key)
        case .away:
            BarMessage(ink:ink,title:"Votre lecture vous attend",
                       detail:"Page \(reader.homePage)" + (reader.home.map { ", " + reader.corpus.chapters[$0.chapter-1].name } ?? "")) {
                BarKey(ink:ink,title:"Revenir",hint:"Retrouver votre page") { reader.returnHome() }
                BarRound(ink:ink,symbol:"xmark",title:"Rester sur cette page") { reader.stayHere() }
            }
        case .outcome:
            if let end = study.outcome {
                BarMessage(ink:ink,title:end.title,detail:end.errors == 0 ? "Aucune erreur" : "Touchez le taux pour voir vos erreurs") {
                    BarRound(ink:ink,symbol:"xmark",title:"Fermer") { study.clearOutcome() }
                }
            }
        case .progress: progress
        }
    }

    private var oneWord: some View {
        BarKey(ink:ink,title:"Voir un mot",hint:"Dévoile le prochain mot") { reader.disclose(.word) }
    }

    private var hints: some View {
        HStack(spacing:14) {
            if let next = study.prompt {
                VStack(alignment:.leading,spacing:6) {
                    // Sur un petit iPhone, le numéro du verset suffit au-dessus de la jauge.
                    ViewThatFits(in:.horizontal) {
                        Text(goal(next))
                        Text("Verset \(next.verse)").minimumScaleFactor(0.7)
                    }
                    gauge(at:next)
                }.frame(maxWidth:.infinity,alignment:.leading)
                HStack(spacing:6) {
                    oneWord
                    BarKey(ink:ink,title:"Voir un verset",hint:"Dévoile jusqu’à la fin du verset masqué") { reader.disclose(.verse) }
                }
            } else {
                Text("Fin du Coran").frame(maxWidth:.infinity,alignment:.leading)
            }
        }
        .modifier(BarCaption(ink:ink)).padding(.trailing,14)
    }

    private var progress: some View {
        HStack(spacing:14) {
            Text(progressTitle).minimumScaleFactor(0.75).layoutPriority(1)
            gauge(at:reader.position)
            if !running {
                let today = ReadingLog.minutes(reader.readLog.todaySeconds)
                HStack(spacing:5) {
                    Image(systemName:"clock").font(.system(size:13,weight:.semibold))
                    Text(today).fixedSize()
                }
                .accessibilityElement(children:.ignore)
                .accessibilityLabel("Temps de lecture aujourd’hui").accessibilityValue(today)
            }
        }
        .modifier(BarCaption(ink:ink)).padding(.trailing,24)
    }

    private var drillPlace: String? {
        guard let drill = voice.drill, !study.exam else { return nil }
        return reader.place(drill.first,through:drill.last)
    }

    private var progressTitle: String {
        if let drillPlace { return drillPlace }
        let p = reader.position
        guard p.verse > 0 else { return chapter.name }
        return (running ? reader.place(p) : "Verset \(p.verse)") + " sur \(chapter.count)"
    }

    private func goal(_ p:Position) -> String {
        if let drill = voice.drill, drill.last.chapter == p.chapter {
            return "Verset \(p.verse)" + (drill.last.verse > p.verse ? ", jusqu’au \(drill.last.verse)" : "")
        }
        return "Verset \(p.verse) sur \(reader.corpus.chapters[p.chapter-1].count)"
    }

    // Un exercice du programme avance sur ses propres versets, la lecture sur la sourate.
    private func gauge(at p:Position) -> some View {
        var first = 1, last = reader.corpus.chapters[p.chapter-1].count
        if let drill = voice.drill, drill.first.chapter == p.chapter, drill.last.chapter == p.chapter {
            first = max(1,drill.first.verse)
            last = drill.last.verse
        }
        let part = CGFloat(max(0,p.verse - first + 1)) / CGFloat(max(1,last - first + 1))
        return GeometryReader { area in
            Capsule().fill(ink.rule).overlay(alignment:.leading) {
                Capsule().fill(ink.gauge).frame(width:area.size.width * min(1,part))
            }
        }
        .frame(height:4)
        .animation(reduced ? nil : .easeOut(duration:0.3),value:part)
        .accessibilityHidden(true)
    }

    // MARK: Seconde ligne

    // Fr, Options, l’œil et le micro gardent toujours la même place.
    private var controls: some View {
        HStack(spacing:0) {
            lead.frame(maxWidth:.infinity,alignment:.leading)
            if !study.exam {
                french
                if speaker.active {
                    adjust
                } else {
                    if voice.active && !voice.translating { errors } else { more }
                    eye.disabled(voice.translating)
                }
            }
            primary.padding(.leading,2)
        }.padding(.trailing,14)
    }

    @ViewBuilder private var lead: some View {
        if speaker.active { playback }
        else if voice.translating { source }
        else if voice.active { live }
        else if let end = study.outcome {
            board(errors:end.errors,average:end.errorsPerPage,percent:end.precisionPercent) { Text(end.clock) }
        }
        else if translating { verse }
        else { place }
    }

    private var place: some View {
        Button { reader.panel = .chapters } label: {
            VStack(alignment:.leading,spacing:1) {
                HStack(spacing:5) {
                    Text(chapter.name).font(.system(size:15.5,weight:.bold))
                    Image(systemName:"chevron.up").font(.system(size:10,weight:.heavy)).accessibilityHidden(true)
                    if reader.bookmarkHere != nil {
                        Image(systemName:"bookmark.fill").font(.system(size:11)).foregroundStyle(ink.gauge)
                            .accessibilityLabel("Page gardée")
                    }
                }
                Text(verbatim:"Page \(reader.page), Juz \(reader.section.juz), Hizb \(reader.section.hizb)")
                    .font(.system(size:12.5,weight:.medium)).monospacedDigit().foregroundStyle(ink.soft)
            }
            .lineLimit(1).minimumScaleFactor(0.75)
            .padding(.leading,24)
            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
        }
        .disabled(study.exam)
        .accessibilityHint("Choisir une page, une sourate ou un verset")
    }

    // Où en est la voix. Rien à toucher ici, pour ne pas l’interrompre par mégarde.
    private var source: some View {
        VStack(alignment:.leading,spacing:1) {
            Text(voice.heard == nil ? "En direct" : chapter.name).font(.system(size:15.5,weight:.bold))
            Group {
                if voice.heard == nil { Text(voice.startedAt,style:.timer) }
                else { Text(verbatim:"Page \(reader.page), Juz \(reader.section.juz), Hizb \(reader.section.hizb)") }
            }.font(.system(size:12.5,weight:.medium)).monospacedDigit().foregroundStyle(ink.soft)
        }
        .lineLimit(1).minimumScaleFactor(0.75).padding(.leading,24)
        .accessibilityElement(children:.combine)
    }

    private var verse: some View {
        HStack(spacing:0) {
            step(1)
            step(-1)
            Button(action:openTafsir) {
                Text("Tafsir").font(.system(size:14.5,weight:.semibold)).fixedSize()
                    .frame(width:66,height:38).background(ink.key,in:Capsule()).frame(width:70,height:ReaderLayout.row)
            }
        }.padding(.leading,8)
    }

    // Fiche ouverte, les flèches vont de mot en mot. Sinon, de verset en verset.
    private func step(_ delta:Int) -> some View {
        let word = sheet == .word
        let enabled = word ? (delta > 0 ? reader.hasNextWord : reader.hasPreviousWord) : reader.adjacentVerse(delta) != nil
        return Button {
            if word { reader.step(delta,focusWord:true) } else { reader.stepTranslation(delta) }
        } label: {
            Image(systemName:delta > 0 ? "chevron.left" : "chevron.right")
                .font(.system(size:18,weight:.bold)).frame(width:48,height:ReaderLayout.row)
        }
        .accessibilityLabel((word ? "Mot " : "Verset ") + (delta > 0 ? "suivant" : "précédent"))
        .disabled(!enabled)
    }

    private var playback: some View {
        let plan = speaker.plan
        return HStack(spacing:0) {
            transport("backward.end.fill","Verset précédent") { speaker.skip(-1) }
                .disabled(speaker.loading || speaker.current <= (plan?.first ?? 1))
            if speaker.loading {
                ProgressView().tint(ink.gauge).frame(width:56,height:ReaderLayout.row)
            } else {
                transport(speaker.paused ? "play.fill" : "pause.fill",speaker.paused ? "Reprendre" : "Pause") {
                    show(nil)
                    speaker.toggle()
                }
            }
            transport("forward.end.fill","Verset suivant") { speaker.skip(1) }
                .disabled(speaker.loading || speaker.current >= (plan?.last ?? 1))
        }.padding(.leading,6)
    }

    private func transport(_ symbol:String,_ title:String,action:@escaping ()->Void) -> some View {
        Button(action:action) {
            Image(systemName:symbol).font(.system(size:20,weight:.semibold)).frame(width:56,height:ReaderLayout.row)
        }.accessibilityLabel(title)
    }

    @ViewBuilder private var live: some View {
        if let count = study.visibleSessionErrors, let score = study.sessionMetrics(in:reader.corpus.mushaf) {
            board(errors:count,average:score.errorsPerPage,percent:score.precisionPercent) { stopwatch }
        } else {
            VStack(alignment:.leading,spacing:1) {
                // Page cachée, un exercice doit toujours nommer la sourate à réciter.
                Text(voice.drill != nil && !study.exam ? chapter.name : voice.state == .preparing ? "Préparation"
                     : voice.state == .ambiguous ? "Continuez" : "Je vous écoute")
                    .font(.system(size:15.5,weight:.bold))
                HStack(spacing:5) { stopwatch }.modifier(BarDetail(ink:ink))
            }
            .lineLimit(1).minimumScaleFactor(0.75).padding(.leading,24)
        }
    }

    @ViewBuilder private var stopwatch: some View {
        Text(voice.startedAt,style:.timer).fixedSize().accessibilityLabel("Durée de la récitation")
        Image(systemName:"waveform").font(.system(size:11,weight:.bold)).foregroundStyle(ink.wave)
            .symbolEffect(.variableColor.iterative,isActive:!reduced && !voice.paused)
            .accessibilityHidden(true)
    }

    // Le taux reste sous les yeux pendant la récitation. Un toucher ouvre l’historique.
    private func board<Clock:View>(errors:Int,average:Double,percent:Double,@ViewBuilder clock:()->Clock) -> some View {
        let word = errors > 1 ? "erreurs" : "erreur"
        return Button(action:openHistory) {
            HStack(spacing:0) {
                VStack(alignment:.leading,spacing:0) {
                    HStack(alignment:.firstTextBaseline,spacing:4) {
                        Text("\(errors)").font(.system(size:15.5,weight:.bold))
                        Text(word).font(.system(size:12.5,weight:.semibold))
                    }.frame(height:24)
                    Text(chapterNumber(average) + " / page").modifier(BarDetail(ink:ink))
                }.frame(width:75,alignment:.leading)
                VStack(alignment:.leading,spacing:0) {
                    RateBadge(percent:percent,night:reader.night)
                    HStack(spacing:5) { clock() }.modifier(BarDetail(ink:ink))
                }
            }
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            .padding(.leading,24)
            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
        }
        .accessibilityElement(children:.ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Historique de la sourate \(chapter.name)")
        .accessibilityValue("\(errors) \(word), \(chapterNumber(average)) par page, \(chapterNumber(percent)) % de mots corrects")
        .accessibilityAction { openHistory() }
    }

    private func slot<Content:View>(_ on:Bool,dot:Bool = false,@ViewBuilder content:()->Content) -> some View {
        content()
            .foregroundStyle(on ? ink.litText : ink.text)
            .frame(width:42,height:42)
            .background(on ? ink.lit : Color.clear,in:Circle())
            .overlay(alignment:.topTrailing) {
                if dot { Circle().fill(ink.alert).frame(width:8,height:8).padding(6) }
            }
            .frame(width:44,height:ReaderLayout.row)
            .animation(reduced ? nil : .easeOut(duration:0.12),value:on)
    }

    // Le seul interrupteur de la traduction. Son état est conservé pour le micro et l’écoute.
    private var french: some View {
        let on = !study.masked && (voice.translating ? sheet == .live : running ? reader.translateWhileReciting : lensOpen)
        return Button {
            if voice.translating { show(on ? nil : .live); return }
            if sheet != nil { show(nil) }
            if running { reader.translateWhileReciting.toggle() }
            else {
                study.clearOutcome()
                lensOpen.toggle()
            }
        } label: {
            slot(on) { Text("Fr").font(.system(size:18,weight:.bold)) }
        }
        .disabled(study.masked)
        .accessibilityLabel("Traduction en français")
        .accessibilityValue(on ? "Affichée" : "Cachée")
    }

    private var more: some View {
        Button { show(sheet == .options ? behind : .options) } label: {
            slot(sheet == .options,dot:sheet != .options && !study.unresolved.isEmpty) {
                Image(systemName:"square.grid.2x2").font(.system(size:19,weight:.semibold))
            }
        }
        .accessibilityLabel("Options")
        .accessibilityValue(sheet == .options ? "Ouvertes" : "")
    }

    private var errors: some View {
        Button { showErrors.toggle() } label: {
            slot(false,dot:showErrors && (study.visibleSessionErrors ?? 0) > 0) {
                Image(systemName:"exclamationmark.circle").font(.system(size:20,weight:.semibold))
                    .opacity(showErrors ? 1 : 0.35)
            }
        }
        .accessibilityLabel("Colorer les erreurs dans le texte")
        .accessibilityValue(showErrors ? "Activé" : "Désactivé")
    }

    private var eye: some View {
        Button {
            if sheet != nil { show(nil) }
            lensOpen = false
            if !study.masked && voice.state == .following {
                study.maskDuringRecitation(at:reader.position,in:reader.reading)
            } else { reader.toggleMask() }
        } label: {
            slot(study.masked) {
                Image(systemName:study.masked ? "eye" : "eye.slash").font(.system(size:18,weight:.semibold))
                    .contentTransition(.opacity)
            }
        }
        .accessibilityLabel(study.masked ? "Afficher les versets" : "Cacher les versets")
    }

    private var adjust: some View {
        let open = sheet == .listen
        return Button {
            if open { show(nil); return }
            if !speaker.paused { speaker.toggle() }
            draftFirst = max(1,speaker.current)
            draftLast = max(draftFirst,speaker.plan?.last ?? draftFirst)
            draftLoops = speaker.plan?.loops ?? 1
            draftReciter = reciter
            show(.listen)
        } label: {
            Text("Régler").font(.system(size:14.5,weight:.semibold)).fixedSize()
                .foregroundStyle(open ? ink.litText : ink.text)
                .frame(width:80,height:40).background(open ? ink.lit : ink.key,in:Capsule())
                .frame(width:88,height:ReaderLayout.row)
        }
        .disabled(speaker.loading)
        .accessibilityLabel("Récitateur et passage")
    }

    private var primary: some View {
        Image(systemName:running ? "stop.fill" : ReaderMode.recite.symbol)
            .font(.system(size:21,weight:.semibold)).foregroundStyle(Palette.mulberry)
            .contentTransition(.opacity)
            .animation(reduced ? nil : .easeOut(duration:0.13),value:running)
            .frame(width:50,height:50).background(Palette.sunrise,in:Circle())
            .modifier(ReaderPressFeedback(pressed:primaryPressed && sheet != .modes,scale:0.93))
            .contentShape(Rectangle())
            .gesture(LongPressGesture(minimumDuration:0.38).exclusively(before:TapGesture()).onEnded { value in
                switch value {
                case .first: showModes()
                case .second: activate()
                }
            })
            // Le contact pilote uniquement le dessin. Le geste exclusif décide de l’action.
            .simultaneousGesture(DragGesture(minimumDistance:0).updating($primaryPressed) { _, pressed, _ in
                pressed = true
            })
            .sensoryFeedback(.impact(weight:.light),trigger:sheet == .modes) { _, opened in opened }
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(running ? "Arrêter" : ReaderMode.recite.rawValue)
            .accessibilityHint(running ? "" : "Appui long pour écouter, passer un test ou traduire en direct")
            .accessibilityAction { activate() }
            .accessibilityAction(named:"Réciter, écouter, test ou traduire") { showModes() }
    }

    private func showModes() {
        guard !running else { return }
        show(.modes)
    }

    private func activate() {
        if sheet == .modes { show(nil) }
        else if speaker.active { speaker.stop() }
        else if voice.active { voice.stop(commitTail:true) }
        else { start(.recite) }
    }

    private func start(_ item:ReaderMode) {
        note = nil
        sheet = nil
        lensOpen = false
        study.clearOutcome()
        switch item {
        case .recite: voice.start(.anywhere,reader:reader)
        case .translate:
            if study.masked { reader.toggleMask() }
            voice.translate(reader)
        case .test: reader.panel = .quiz
        case .listen:
            if study.masked { reader.toggleMask() }
            play(max(1,reader.position.verse),chapter.count,1)
        }
    }

    private func play(_ from:Int,_ to:Int,_ repeatCount:Int) {
        speaker.start(ListeningPlan(chapter:reader.position.chapter,first:from,last:to,loops:repeatCount,reciter:reciter))
    }

    // MARK: Panneaux

    private func panel(_ item:ReaderSheet) -> some View {
        Group {
            switch item {
            case .modes: modes
            case .options: options
            case .listen: listening
            case .page:
                PageInFrench(reader:reader,ink:ink) { p in
                    show(nil)
                    guard !speaker.active else { return }
                    reader.select(p)
                    lensOpen = true
                }
            case .word: WordSheet(reader:reader,ink:ink) { added in learned(added) }
            case .live: LiveTranslation(reader:reader,voice:voice,ink:ink) { show(nil) }
            }
        }
        .frame(maxWidth:.infinity)
        .padding(.bottom,item == .word ? ReaderLayout.dock : ReaderLayout.row)
        .background {
            // Le fond descend jusqu’au bord de l’écran, sous les commandes.
            UnevenRoundedRectangle(topLeadingRadius:26,topTrailingRadius:26,style:.continuous)
                .fill(ink.sheet)
                .shadow(color:.black.opacity(reader.night ? 0.6 : 0.16),radius:22,y:-4)
                .padding(.bottom,-60)
        }
        .accessibilityElement(children:.contain)
        .accessibilityAction(.escape) { show(behind) }
    }

    private var modes: some View {
        HStack(spacing:6) {
            ForEach([ReaderMode.recite,.listen,.test,.translate],id:\.self) { item in
                tile(item.rawValue,item.symbol) { start(item) }
            }
        }.padding(.horizontal,14).padding(.top,12).padding(.bottom,8)
    }

    private func tile(_ title:String,_ symbol:String,on:Bool = false,action:@escaping ()->Void) -> some View {
        Button(action:action) {
            VStack(spacing:8) {
                Image(systemName:symbol).font(.system(size:23,weight:.semibold)).frame(height:28)
                Text(title).font(.system(size:15,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(on ? ink.litText : ink.text)
            .padding(.horizontal,6).frame(maxWidth:.infinity).frame(height:84)
            .background(on ? ink.lit : ink.key,in:RoundedRectangle(cornerRadius:22,style:.continuous))
        }
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var choices: [ReaderChoice] {
        let kept = reader.bookmarkHere != nil
        let marked = lensOpen && reader.highlights.contains { $0.contains(reader.position) }
        return [
            ReaderChoice(title:"Écouter",symbol:"headphones",enabled:!voice.translating) { start(.listen) },
            ReaderChoice(title:"Accueil",symbol:"house") { reader.panel = .home },
            ReaderChoice(title:"Tafsir",symbol:"text.book.closed") { openTafsir() },
            ReaderChoice(title:marked ? "Modifier" : "Surligner",symbol:"highlighter",on:marked,enabled:!study.masked && !voice.translating) {
                reader.beginMarker(at:lensOpen ? reader.position : nil)
            },
            ReaderChoice(title:"Erreurs",symbol:"exclamationmark.circle",on:showErrors,dot:!study.unresolved.isEmpty) { colorErrors(true) },
            ReaderChoice(title:"Progrès",symbol:"chart.xyaxis.line") {
                show(nil)
                openHistory()
            },
            ReaderChoice(title:"Programme",symbol:"calendar") { reader.panel = .program },
            ReaderChoice(title:"Test",symbol:ReaderMode.test.symbol) { start(.test) },
            ReaderChoice(title:"Aller à",symbol:"magnifyingglass") { reader.panel = .chapters },
            ReaderChoice(title:"Garder",symbol:kept ? "bookmark.fill" : "bookmark",on:kept) { toggleKept() },
            ReaderChoice(title:"Vocabulaire",symbol:"rectangle.on.rectangle") { reader.panel = .vocabulary },
            ReaderChoice(title:"Réglages",symbol:"slider.horizontal.3") { reader.panel = .options }
        ]
    }

    private var options: some View {
        VStack(spacing:14) {
            HStack(spacing:8) {
                tile("Traduire en direct",ReaderMode.translate.symbol,on:voice.translating) {
                    if voice.translating { voice.stop() } else { start(.translate) }
                }
                tile("Moushaf papier","text.viewfinder") {
                    show(nil)
                    openPaper()
                }.disabled(voice.translating)
            }.padding(.horizontal,8)
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:0),count:4),spacing:6) {
                ForEach(choices) { item in
                    Button(action:item.action) {
                        VStack(spacing:7) {
                            Image(systemName:item.symbol).font(.system(size:20,weight:.semibold))
                                .foregroundStyle(item.on ? ink.litText : ink.text)
                                .frame(width:54,height:46).background(item.on ? ink.lit : ink.key,in:Capsule())
                                .overlay(alignment:.topTrailing) {
                                    if item.dot { Circle().fill(ink.alert).frame(width:8,height:8).padding(.top,8).padding(.trailing,11) }
                                }
                            Text(item.title).font(.system(size:13,weight:.medium)).lineLimit(1).minimumScaleFactor(0.8)
                        }.frame(maxWidth:.infinity).frame(height:84)
                    }
                    .disabled(!item.enabled)
                    .accessibilityLabel(item.title)
                    .accessibilityAddTraits(item.on ? .isSelected : [])
                }
            }
            HStack(spacing:8) {
                flip("Tajwid",Binding(get:{ reader.tajwid },set:{ reader.tajwid = $0 }))
                flip("Nuit",Binding(get:{ reader.night },set:{ reader.night = $0 }))
            }.padding(.horizontal,8)
        }.padding(.horizontal,10).padding(.top,16).padding(.bottom,10)
    }

    private func flip(_ title:String,_ value:Binding<Bool>) -> some View {
        Toggle(title,isOn:value).font(.system(size:14.5,weight:.semibold)).tint(ink.gauge)
            .padding(.leading,16).padding(.trailing,11)
            .frame(maxWidth:.infinity).frame(height:52).background(ink.key,in:Capsule())
    }

    private func openTafsir() {
        if reader.position.verse == 0 { reader.select(Position(chapter:reader.position.chapter,verse:1,index:0)) }
        reader.panel = .tafsir
    }

    // Toucher « Erreurs » les montre toujours. Les cacher se décide ensuite dans la barre.
    private func colorErrors(_ shown:Bool) {
        let count = study.unresolved.count
        showErrors = shown
        show(nil)
        if shown {
            note = ReaderNote(title:count == 0 ? "Aucune erreur à reprendre" : "\(count) " + (count > 1 ? "erreurs" : "erreur") + " à reprendre",
                              detail:count == 0 ? "Les prochaines seront colorées" : "En couleur dans le texte",
                              keys:[.init(title:"Voir") { reader.panel = .history },
                                    .init(title:"Cacher") { colorErrors(false) }])
        } else {
            note = ReaderNote(title:"Erreurs cachées",detail:"Elles restent dans vos progrès",
                              keys:[.init(title:"Afficher") { colorErrors(true) }])
        }
    }

    private func learned(_ added:Bool) {
        note = ReaderNote(title:added ? "Ajouté à votre vocabulaire" : "Retiré de votre vocabulaire",
                          detail:added ? "Dans le paquet « Choisis par vous »" : "Vous pouvez le remettre quand vous voulez",
                          keys:added ? [.init(title:"Voir") { reader.panel = .vocabulary }] : [])
    }

    private func toggleKept() {
        let kept = reader.bookmarkHere == nil
        reader.toggleBookmark()
        show(nil)
        note = ReaderNote(title:kept ? "Page gardée" : "Page retirée",detail:"\(chapter.name), page \(reader.page)",
                          keys:[.init(title:"Favoris") { reader.panel = .bookmarks }])
    }

    private var listening: some View {
        let count = chapter.count
        return VStack(spacing:14) {
            HStack(spacing:6) {
                reciterChoice("Ali Al-Houdhaïfi","ali-hudhaifi")
                reciterChoice("Mahmoud Al-Husary","mahmoud-husary")
            }
            HStack(spacing:12) {
                bound("Du",$draftFirst,in:1...count)
                    .onChange(of:draftFirst) { _,n in draftLast = max(n,draftLast) }
                bound("au",$draftLast,in:draftFirst...max(draftFirst,count))
            }
            HStack(spacing:10) {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal,showsIndicators:false) {
                        HStack(spacing:8) {
                            ForEach(1...20,id:\.self) { n in
                                Button { draftLoops = n } label: { chip("\(n)",on:draftLoops == n).frame(width:44) }
                                    .accessibilityLabel(n == 1 ? "1 lecture" : "\(n) lectures")
                                    .accessibilityAddTraits(draftLoops == n ? .isSelected : [])
                            }
                        }
                    }.onAppear { proxy.scrollTo(draftLoops,anchor:.center) }
                }
                Text("fois").font(.system(size:16,weight:.semibold)).accessibilityHidden(true)
            }
            Button {
                reciter = draftReciter
                sheet = nil
                play(draftFirst,max(draftFirst,draftLast),draftLoops)
            } label: {
                Text("Écouter ce passage").font(.system(size:16.5,weight:.bold)).foregroundStyle(Palette.mulberry)
                    .frame(maxWidth:.infinity).frame(height:50).background(Palette.sunrise,in:Capsule())
            }
        }.padding(.horizontal,22).padding(.top,18).padding(.bottom,16)
    }

    // Le bouton système répète le changement tant qu’il reste appuyé.
    private func bound(_ title:String,_ value:Binding<Int>,in range:ClosedRange<Int>) -> some View {
        Stepper(value:value,in:range) {
            HStack(spacing:6) {
                Text(title).font(.system(size:16,weight:.semibold))
                Text("\(value.wrappedValue)").font(.system(size:20,weight:.bold)).monospacedDigit()
            }.lineLimit(1).minimumScaleFactor(0.7)
        }
        .accessibilityLabel(title == "Du" ? "Premier verset" : "Dernier verset")
        .accessibilityValue("\(value.wrappedValue)")
    }

    private func reciterChoice(_ name:String,_ id:String) -> some View {
        Button { draftReciter = id } label: { chip(name,on:draftReciter == id).frame(maxWidth:.infinity) }
            .accessibilityAddTraits(draftReciter == id ? .isSelected : [])
    }

    private func chip(_ title:String,on:Bool) -> some View {
        Text(title).font(.system(size:14.5,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            .foregroundStyle(on ? ink.litText : ink.text)
            .padding(.horizontal,8).frame(maxWidth:.infinity).frame(height:44)
            .background(on ? ink.lit : ink.key,in:Capsule())
    }
}

private struct BarCaption: ViewModifier {
    let ink: BarInk
    func body(content:Content) -> some View {
        content.font(.system(size:14,weight:.semibold)).monospacedDigit().lineLimit(1)
            .foregroundStyle(ink.soft).padding(.leading,24)
    }
}

private struct BarDetail: ViewModifier {
    let ink: BarInk
    func body(content:Content) -> some View {
        content.font(.system(size:12.5,weight:.medium)).monospacedDigit()
            .foregroundStyle(ink.soft).frame(height:18)
    }
}

// Tous les versets de la page en français, sans quitter le Moushaf.
private struct PageInFrench: View {
    let reader: Reader
    let ink: BarInk
    let choose: (Position) -> Void
    @State private var rows: [Row] = []

    private struct Row: Identifiable {
        let start: Position
        let text: String
        let title: String?
        var id: Int { start.key }
    }

    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            Text("Page \(reader.page) en français").font(.system(size:17,weight:.bold))
                .padding(.horizontal,24).padding(.top,18).padding(.bottom,8)
                .accessibilityAddTraits(.isHeader)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:0) {
                        ForEach(rows) { row in
                            if let title = row.title {
                                Text(title).font(.system(size:16,weight:.bold)).padding(.horizontal,24)
                                    .padding(.top,row.id == rows.first?.id ? 2 : 18).padding(.bottom,4)
                                    .accessibilityAddTraits(.isHeader)
                            }
                            verse(row)
                        }
                    }.padding(.bottom,12)
                }
                .onAppear {
                    load()
                    DispatchQueue.main.async { proxy.scrollTo(reader.position.key,anchor:.center) }
                }
                .onChange(of:reader.page) { _,_ in load() }
                .onChange(of:reader.position.key) { _,key in
                    if rows.contains(where:{ $0.id == key }) { proxy.scrollTo(key,anchor:.center) } else { load() }
                }
            }
        }.frame(height:400)
    }

    private func verse(_ row:Row) -> some View {
        let here = row.id == reader.position.key
        return Button { choose(row.start) } label: {
            HStack(alignment:.firstTextBaseline,spacing:10) {
                Text("\(row.start.verse)").font(.system(size:13.5,weight:.bold)).monospacedDigit()
                    .foregroundStyle(here ? ink.litText : ink.soft).frame(width:28,alignment:.leading)
                Text(row.text).font(.system(size:16.5)).lineSpacing(4).multilineTextAlignment(.leading)
                    .frame(maxWidth:.infinity,alignment:.leading)
            }
            .padding(.horizontal,24).padding(.vertical,9)
            .background(here ? ink.lit.opacity(0.55) : Color.clear)
        }
        .id(row.id)
        .accessibilityAddTraits(here ? .isSelected : [])
    }

    private func load() {
        var book = reader.reading
        rows = reader.pageVerses.compactMap { p in
            let change = p.chapter != book.chapter.id
            if change, let next = try? reader.corpus.read(p.chapter) { book = next }
            guard book.contains(p) else { return nil }
            return Row(start:p,text:book.verse(p.verse).meaning,title:nil)
        }
        // Le nom d’une sourate précède son premier verset sur la page.
        rows = rows.enumerated().map { i,row in
            guard i == 0 || rows[i-1].start.chapter != row.start.chapter else { return row }
            return Row(start:row.start,text:row.text,title:reader.corpus.chapters[row.start.chapter-1].name)
        }
    }
}

extension MarkerTone {
    var ink: UIColor {
        switch self {
        case .honey: return UIColor(rgb:0xFFBD2E)
        case .rose: return UIColor(rgb:0xFF769B)
        case .sky: return UIColor(rgb:0x54C7F5)
        case .violet: return UIColor(rgb:0xB28BFA)
        }
    }
}

struct MarkerControls: View {
    let reader: Reader
    let draft: MarkerDraft
    private var ink: BarInk { Palette(night:reader.night).bar }

    private var prompt: String {
        if draft.anchor == nil { return reader.highlights.isEmpty ? "Touchez le premier mot" : "Touchez un mot ou un surlignage" }
        if draft.end == nil { return "Touchez le dernier mot" }
        return "Touchez un mot pour ajuster la fin"
    }

    var body: some View {
        VStack(spacing:0) {
            BarMessage(ink:ink,title:draft.selection.map { reader.place($0.first,through:$0.last) } ?? "Surligner",detail:prompt) {
                if let id = draft.editing {
                    BarRound(ink:ink,symbol:"trash",title:"Retirer le surlignage") { reader.eraseMarker(id) }
                } else {
                    BarRound(ink:ink,symbol:"bookmark",title:"Mes favoris et surlignages") { reader.panel = .bookmarks }
                }
                BarRound(ink:ink,symbol:"xmark",title:"Annuler") { reader.marker = nil }
            }.frame(height:ReaderLayout.line - 2).padding(.top,2)
            HStack(spacing:0) {
                ForEach(MarkerTone.allCases,id:\.self) { tone in
                    let chosen = draft.tone == tone
                    Button { reader.marker?.tone = tone } label: {
                        Circle().fill(Color(uiColor:tone.ink))
                            .frame(width:28,height:28)
                            .overlay { if chosen { Image(systemName:"checkmark").font(.system(size:12,weight:.bold)).foregroundStyle(Palette.mulberry) } }
                            .overlay { if chosen { Circle().stroke(ink.text,lineWidth:1.8).padding(-3) } }
                            .frame(width:44,height:ReaderLayout.row)
                    }
                    .accessibilityLabel(tone.name)
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
                Spacer(minLength:0)
                Button { reader.selectWholeVerse() } label: {
                    Text("Verset entier").font(.system(size:14.5,weight:.semibold)).lineLimit(1).fixedSize()
                        .padding(.horizontal,12).frame(height:38).background(ink.key,in:Capsule()).frame(height:ReaderLayout.row)
                }.disabled(draft.anchor == nil).accessibilityLabel("Sélectionner le verset entier")
                Spacer(minLength:0)
                Button { reader.saveMarker() } label: {
                    Image(systemName:"checkmark").font(.system(size:19,weight:.bold)).foregroundStyle(Palette.mulberry)
                        .frame(width:50,height:50).background(Palette.sunrise,in:Circle())
                }.accessibilityLabel("Enregistrer le surlignage").disabled(draft.anchor == nil)
            }.padding(.leading,16).padding(.trailing,14).frame(height:ReaderLayout.row)
        }
        .foregroundStyle(ink.text)
        .buttonStyle(ReaderControlStyle())
        .background { ink.page.overlay(alignment:.top) { ink.rule.frame(height:1).padding(.horizontal,20) } }
        .accessibilityAction(.escape) { reader.marker = nil }
        .sensoryFeedback(.selection,trigger:draft.tone)
    }
}
