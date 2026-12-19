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
            .opacity(enabled ? 1 : 0.4)
            .contentShape(Rectangle())
    }
}

struct ReaderDock: View {
    let reader: Reader
    let voice: RecitationController
    let speaker: SurahPlayer
    @Binding var lensOpen: Bool
    @Binding var showErrors: Bool
    let mode: ReaderMode
    @Binding var choices: Bool
    @Binding var selectedMode: ReaderMode?
    let focusedWord: Position?
    let translating: Bool
    @AppStorage("reciter") private var reciter = "ali-hudhaifi"
    @Binding var settings: Bool
    let openHistory: () -> Void
    @GestureState private var primaryPressed = false
    @State private var sessionTranslation: Bool?
    @State private var draftReciter = ""
    @State private var draftFirst = 1
    @State private var draftLast = 1
    @State private var draftLoops = 1
    @State private var first = 1
    @State private var last = 1
    @State private var loops = 1
    static let height: CGFloat = 100
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var palette: Palette { Palette(night:reader.night) }
    private var running: Bool { voice.active || speaker.active }
    private var recitingWithTranslation: Bool {
        voice.state == .following && !reader.study.masked && !reader.study.exam
            && (sessionTranslation ?? translating)
    }

    var body: some View {
        VStack(spacing:0) {
            // Le contenu change dans deux zones fixes, sans déplacer le Moushaf.
            contextLine
                .frame(maxWidth:.infinity).frame(height:44)
                .padding(.top,4).padding(.bottom,4)
                .animation(reduced ? nil : .easeOut(duration:0.12),value:reader.study.masked)
                .animation(reduced ? nil : .easeOut(duration:0.12),value:translating)
            HStack(spacing:recitingWithTranslation ? 2 : 4) {
                if speaker.active { playback }
                else if translating && !voice.active { navigation }
                else {
                    readingControls
                    primary
                }
            }
            .padding(.horizontal,8).frame(height:48)
        }
        .buttonStyle(ReaderControlStyle())
        .foregroundStyle(palette.accent)
        .background(palette.paper.ignoresSafeArea(edges:.bottom))
        .overlay(alignment:.top) { Divider().padding(.horizontal,16) }
        .onChange(of:voice.active) { _,_ in sessionTranslation = nil }
        .onChange(of:reader.translateWhileReciting) { _,_ in sessionTranslation = nil }
        .onChange(of:selectedMode) { _,item in
            if let item { selectedMode = nil; start(item) }
        }
        .navigationDestination(isPresented:$settings) { audioSettings }
        #if DEBUG && targetEnvironment(simulator)
        .task {
            guard ProcessInfo.processInfo.arguments.contains("-Ecoute") else { return }
            do { try await Task.sleep(for:.milliseconds(400)) } catch { return }
            draftFirst = 1
            draftLast = reader.reading.chapter.count
            draftReciter = reciter
            settings = true
        }
        #endif
    }

    @ViewBuilder private var contextLine: some View {
        if let undo = reader.markerUndo, !running, !translating, !reader.study.masked, !reader.study.exam {
            HStack {
                Button { reader.panel = .bookmarks } label: {
                    Label(undo.message,systemImage:"bookmark").lineLimit(1).frame(height:44)
                }.accessibilityHint("Voir mes favoris")
                Spacer()
                Button("Annuler") { reader.undoMarker() }.foregroundStyle(palette.berry).frame(height:44)
            }.font(.subheadline.weight(.semibold)).padding(.horizontal,16)
        } else if recitingWithTranslation {
            VerseTranslation(reader:reader,tracking:true,focusedWord:focusedWord,
                             dismissInline:{ sessionTranslation = false })
                .id(reader.position.key)
                .accessibilityAction(named:"Masquer la traduction") { sessionTranslation = false }
        } else if voice.active {
            HStack(spacing:6) {
                if let count = reader.study.visibleSessionErrors {
                    counters(count)
                }
                Spacer(minLength:0)
                sessionTimer(compact:false)
            }.padding(.horizontal,14)
        } else if reader.study.exam {
            Color.clear
        } else if translating {
            VerseTranslation(reader:reader,tracking:running,focusedWord:focusedWord)
                .id(reader.position.key)
        } else {
            HStack(spacing:10) {
                Image(systemName:"book.pages").foregroundStyle(palette.berry)
                Text(reader.position.verse == 0 ? reader.reading.chapter.name : "Verset \(reader.position.verse) sur \(reader.reading.chapter.count)")
                    .lineLimit(1).minimumScaleFactor(0.8)
                ProgressView(value:Double(reader.position.verse),total:Double(reader.reading.chapter.count))
                    .tint(palette.berry).accessibilityHidden(true)
                Label(ReadingLog.elapsed(reader.readLog.todaySeconds),systemImage:"clock")
                    .accessibilityLabel("Temps de lecture aujourd’hui")
                    .accessibilityValue(ReadingLog.elapsed(reader.readLog.todaySeconds))
            }
            .font(.caption.weight(.medium)).monospacedDigit()
            .padding(.horizontal,18).foregroundStyle(palette.muted)
        }
    }

    private func sessionTimer(compact:Bool) -> some View {
        HStack(spacing:compact ? 4 : 6) {
            Circle().fill(Palette.guava).frame(width:7,height:7)
            Text(voice.startedAt,style:.timer).fixedSize()
        }
        .font(.system(size:compact ? 13 : 14,weight:.semibold,design:.rounded)).monospacedDigit()
        .padding(.horizontal,compact ? 2 : 10).frame(height:29).fixedSize()
        .background(compact ? Color.clear : palette.panel,in:Capsule())
        .accessibilityElement(children:.ignore).accessibilityLabel("Durée de la récitation")
        .accessibilityValue(Text(voice.startedAt,style:.timer))
    }

    @ViewBuilder private var readingControls: some View {
        if reader.study.exam {
            Spacer(minLength:0)
        } else {
            Button { showErrors.toggle() } label: {
                tool("exclamationmark.circle",active:showErrors)
            }
            .accessibilityLabel("Colorer les erreurs dans le texte")
            .accessibilityValue(showErrors ? "Activé" : "Désactivé")
            if !voice.active {
                Button(action:openHistory) { tool("chart.xyaxis.line") }
                    .accessibilityLabel("Historique de la sourate \(reader.reading.chapter.name)")
            }

            if reader.study.masked {
                Spacer(minLength:0)
                RevealBar(reader:reader)
            } else if recitingWithTranslation {
                if let count = reader.study.visibleSessionErrors {
                    counters(count,compact:true).frame(maxWidth:.infinity)
                } else { Spacer(minLength:0) }
                sessionTimer(compact:true)
            } else {
                Button {
                    if voice.active { sessionTranslation = true }
                    else { lensOpen = true }
                } label: { tool("book") }
                .accessibilityLabel("Afficher la traduction")
                .disabled(voice.active && voice.state != .following)
                if !voice.active {
                    Button { reader.beginMarker() } label: { tool("highlighter") }
                        .accessibilityLabel("Surligner un passage")
                        .accessibilityHint("Touchez le premier puis le dernier mot")
                }
                Spacer(minLength:0)
            }

            Button {
                lensOpen = false
                if !reader.study.masked && voice.state == .following {
                    reader.study.maskDuringRecitation(at:reader.position,in:reader.reading)
                } else { reader.toggleMask() }
            } label: {
                tool(reader.study.masked ? "eye" : "eye.slash")
                    .contentTransition(.opacity)
                    .animation(reduced ? nil : .easeOut(duration:0.12),value:reader.study.masked)
            }
            .accessibilityLabel(reader.study.masked ? "Afficher les versets" : "Masquer les versets")
        }
    }

    private func counters(_ count:Int, compact:Bool = false) -> some View {
        let metrics = reader.study.sessionMetrics(in:reader.corpus.mushaf)
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...1)).locale(Locale(identifier:"fr_FR"))
        let average = metrics.map { value in
            value.errorsPerPage > 0 && value.errorsPerPage < 0.1 ? "< 0,1" :
                value.errorsPerPage.formatted(format)
        } ?? "–"
        let accuracy = metrics.map { $0.precisionPercent.formatted(format) + " %" } ?? "– %"
        let scoreColor = palette.precisionColor(metrics?.precisionPercent)
        let total = "\(count) " + (count > 1 ? "erreurs" : "erreur")
        return Button(action:openHistory) {
            HStack(spacing: compact ? 4 : 6) {
                HStack(spacing:3) {
                    Image(systemName:"exclamationmark.circle").font(.system(size:12,weight:.medium))
                    Text(String(count))
                }
                .padding(.horizontal,compact ? 5 : 8).frame(height:27)
                .foregroundStyle(count > 0 ? palette.berry : palette.muted)
                .background(count > 0 ? palette.selection : palette.panel,in:Capsule())
                .fixedSize()
                ViewThatFits(in:.horizontal) {
                    metricPill(average + " / page",accuracy,scoreColor,fontSize:compact ? 12 : 14)
                        .fixedSize()
                    metricPill(average + "/page",accuracy,scoreColor,fontSize:11)
                        .fixedSize()
                    metricPill(average + "/p.",accuracy,scoreColor,fontSize:11)
                }.layoutPriority(1)
            }
            .frame(minHeight:44).contentShape(Rectangle())
        }
        .accessibilityLabel("Historique de la sourate \(reader.reading.chapter.name)")
        .accessibilityValue(metrics == nil ? total : "\(total), \(average) erreurs par page, \(accuracy) de mots corrects")
        .font(.system(size:compact ? 12 : 14,weight:.semibold,design:.rounded)).monospacedDigit()
        .lineLimit(1).minimumScaleFactor(0.75)
    }

    private func metricPill(_ average:String,_ accuracy:String,_ score:Color,fontSize:CGFloat) -> some View {
        HStack(spacing:5) {
            Text(average)
            Rectangle().fill(palette.muted.opacity(0.3)).frame(width:1,height:12)
            Text(accuracy).foregroundStyle(score)
        }
        .font(.system(size:fontSize,weight:.semibold,design:.rounded)).monospacedDigit()
        .padding(.horizontal,6).frame(height:27)
        .background(palette.accent.opacity(0.065),in:Capsule())
    }

    private func tool(_ symbol:String,active:Bool = false) -> some View {
        Image(systemName:symbol)
            .font(.system(size:19,weight:.medium))
            .foregroundStyle(active ? palette.berry : palette.accent)
            .frame(width:42,height:42)
            .background(active ? palette.selection : palette.paper,in:Circle())
            .overlay(Circle().stroke(palette.rule,lineWidth:0.7))
            .shadow(color:.black.opacity(0.05),radius:3,y:2)
            .animation(reduced ? nil : .easeOut(duration:0.12),value:active)
            .frame(width:44,height:44).contentShape(Rectangle())
    }

    private func start(_ item:ReaderMode) {
        lensOpen = false
        switch item {
        case .recite: voice.start(.anywhere,reader:reader)
        case .test: reader.panel = .quiz
        case .listen:
            if reader.study.masked { reader.toggleMask() }
            first = max(1,reader.position.verse)
            last = reader.reading.chapter.count
            loops = 1
            play(first,last,loops)
        }
    }

    private func play(_ from:Int,_ to:Int,_ repeatCount:Int) {
        speaker.start(ListeningPlan(chapter:reader.position.chapter,first:from,last:to,loops:repeatCount,reciter:reciter))
    }

    private var primary: some View {
        Image(systemName:running ? "stop.fill" : mode.symbol)
            .font(.system(size:21,weight:.semibold)).foregroundStyle(Palette.mulberry)
            .contentTransition(.opacity)
            .animation(reduced ? nil : .easeOut(duration:0.13),value:running)
            .frame(width:46,height:46).background(Palette.sunrise,in:Circle())
            .shadow(color:Palette.guava.opacity(0.26),radius:6,y:3)
            .modifier(ReaderPressFeedback(pressed:primaryPressed && !choices,scale:0.93))
            .frame(width:52,height:48).contentShape(Rectangle())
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
            .sensoryFeedback(.impact(weight:.light),trigger:choices) { _, opened in opened }
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(running ? "Arrêter" : mode.rawValue)
            .accessibilityHint("Appui long pour choisir le mode")
            .accessibilityAction { activate() }
            .accessibilityAction(named:"Mode de lecture") { showModes() }
    }

    private func showModes() {
        guard !running else { return }
        withAnimation(reduced ? nil : .easeOut(duration:0.14)) { choices = true }
    }

    private func activate() {
        if speaker.active { speaker.stop() }
        else if voice.active { voice.stop(commitTail:true) }
        else { start(mode) }
    }

    private var navigation: some View {
        Group {
            icon("xmark","Fermer") { lensOpen = false }
            let existing = reader.highlights.contains { $0.contains(reader.position) }
            Button { reader.beginMarker(at:reader.position) } label: {
                DockAction(title:existing ? "Modifier" : "Surligner",symbol:"highlighter").frame(width:56)
            }.accessibilityLabel(existing ? "Modifier le surlignage" : "Surligner ce passage")
            Spacer(minLength:0)
            step(1)
            Text("\(reader.position.chapter):\(reader.position.verse)")
                .font(.subheadline.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75).frame(minWidth:48)
            step(-1)
            Spacer(minLength:0)
            Button {
                if reader.position.verse == 0 { reader.select(Position(chapter:reader.position.chapter,verse:1,index:0)) }
                reader.panel = .tafsir
            } label: { DockAction(title:"Tafsir",symbol:"text.book.closed").frame(width:58) }
        }
    }

    private func step(_ delta:Int) -> some View {
        Button { reader.stepTranslation(delta) } label: {
            Image(systemName:delta > 0 ? "chevron.left" : "chevron.right")
                .font(.title3.bold()).frame(width:46,height:46)
                .background(palette.panel,in:RoundedRectangle(cornerRadius:14))
        }
        .accessibilityLabel(delta > 0 ? "Verset suivant" : "Verset précédent")
        .disabled(reader.adjacentVerse(delta) == nil)
    }

    private func icon(_ symbol:String,_ title:String,action:@escaping ()->Void) -> some View {
        Button(action:action) {
            Image(systemName:symbol).font(.title3).foregroundStyle(palette.accent)
                .frame(width:44,height:46).contentShape(Rectangle())
        }.accessibilityLabel(title)
    }

    private var playback: some View {
        Group {
            icon("slider.horizontal.3","Récitateur et passage") {
                if !speaker.paused { speaker.toggle() }
                draftFirst = max(1,speaker.current)
                draftLast = max(draftFirst,last)
                draftLoops = loops
                draftReciter = reciter
                settings = true
            }.disabled(speaker.loading)
            Spacer(minLength:0)
            if speaker.loading { ProgressView().tint(palette.berry) }
            else {
                icon("backward.end.fill","Verset précédent") { speaker.skip(-1) }.disabled(speaker.current <= (speaker.plan?.first ?? 1))
                icon(speaker.paused ? "play.fill" : "pause.fill",speaker.paused ? "Reprendre" : "Pause") { speaker.toggle() }
                icon("forward.end.fill","Verset suivant") { speaker.skip(1) }.disabled(speaker.current >= last)
            }
            Spacer(minLength:0)
            primary
        }
    }

    private var audioSettings: some View {
        VStack(spacing:0) {
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    StudyBanner(title:reader.reading.chapter.name,
                                detail:draftFirst == draftLast ? "Verset \(draftFirst)" : "Versets \(draftFirst) à \(draftLast)",symbol:"headphones")
                    VStack(alignment:.leading,spacing:4) {
                        Text("Récitateur").font(.system(.title3,design:.serif).bold())
                        reciterRow("Ali Al-Houdhaïfi","ali-hudhaifi")
                        Divider()
                        reciterRow("Mahmoud Al-Husary","mahmoud-husary")
                    }.padding(16).lafzyaCard(palette)
                    VStack(spacing:11) {
                        Stepper("Du verset \(draftFirst)",value:$draftFirst,in:1...reader.reading.chapter.count)
                            .onChange(of:draftFirst) { _,n in draftLast = max(n,draftLast) }
                        Divider()
                        Stepper("Au verset \(draftLast)",value:$draftLast,in:draftFirst...max(draftFirst,reader.reading.chapter.count))
                        Divider()
                        Stepper(draftLoops == 1 ? "1 lecture" : "\(draftLoops) lectures",value:$draftLoops,in:1...20)
                    }.padding(16).lafzyaCard(palette)
                }.padding(.horizontal,18).padding(.bottom,12)
            }
            StudyCommit(title:"Écouter le passage") {
                first = draftFirst
                last = max(first,draftLast)
                loops = draftLoops
                reciter = draftReciter
                settings = false
                play(first,last,loops)
            }
        }.foregroundStyle(palette.accent)
            .navigationTitle("Écouter")
            .lafzyaPage(palette)
    }

    private func reciterRow(_ name:String,_ id:String) -> some View {
        Button { draftReciter = id } label: {
            HStack {
                Image(systemName:"waveform").foregroundStyle(palette.berry)
                Text(name).font(.body.weight(draftReciter == id ? .semibold : .regular))
                Spacer()
                Image(systemName:draftReciter == id ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(draftReciter == id ? palette.berry : palette.muted.opacity(0.35))
            }.frame(minHeight:44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(draftReciter == id ? .isSelected : [])
    }
}

struct ModeChoices: View {
    let mode:ReaderMode
    let choose:(ReaderMode?)->Void
    var body: some View {
        ZStack(alignment:.bottomTrailing) {
            Color.black.opacity(0.65).ignoresSafeArea().onTapGesture { choose(nil) }
            VStack(alignment:.trailing,spacing:22) {
                VStack(alignment:.trailing,spacing:0) {
                    ForEach(ReaderMode.allCases,id:\.self) { item in
                        Button { choose(item) } label: {
                            HStack(spacing:17) {
                                Text(item.rawValue).font(.headline).foregroundStyle(Color.white)
                                Image(systemName:item.symbol).font(.title3.bold())
                                    .foregroundStyle(Palette.mulberry)
                                    .frame(width:48,height:48)
                                    .background(item == mode ? Palette.apricot : Color.white,in:Circle())
                            }.frame(height:58).contentShape(Rectangle())
                        }.accessibilityAddTraits(item == mode ? .isSelected : [])
                    }
                }.background(alignment:.trailing) {
                    Capsule().fill(Color.white.opacity(0.85)).frame(width:58).offset(x:5)
                }
                Button { choose(nil) } label: {
                    Image(systemName:"xmark").font(.title3.bold()).foregroundStyle(Palette.mulberry)
                        .frame(width:48,height:48).background(Palette.sunrise,in:Circle())
                }.accessibilityLabel("Fermer")
            }.padding(.trailing,20)
        }
        .buttonStyle(ReaderControlStyle())
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { choose(nil) }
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
    private var palette: Palette { Palette(night:reader.night) }

    private var prompt: String {
        if draft.anchor == nil { return "Touchez le premier mot" }
        if draft.end == nil { return "Touchez le dernier mot" }
        return "Touchez un mot pour ajuster la fin"
    }

    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:0) {
                Button { reader.marker = nil } label: {
                    Image(systemName:"xmark").frame(width:44,height:44).contentShape(Rectangle())
                }.accessibilityLabel("Annuler")
                VStack(spacing:2) {
                    Text(draft.selection?.reference ?? "Surligner").font(.subheadline.bold()).monospacedDigit()
                    Text(draft.anchor == nil && !reader.highlights.isEmpty ? "Touchez un mot ou un surlignage" : prompt)
                        .font(.caption).foregroundStyle(palette.muted)
                }
                .lineLimit(1).minimumScaleFactor(0.75).frame(maxWidth:.infinity)
                if let id = draft.editing {
                    Button { reader.eraseMarker(id) } label: {
                        Image(systemName:"trash").foregroundStyle(palette.berry).frame(width:44,height:44)
                    }.accessibilityLabel("Retirer le surlignage")
                } else {
                    Button { reader.panel = .bookmarks } label: {
                        Image(systemName:"bookmark").frame(width:44,height:44)
                    }.accessibilityLabel("Mes favoris et surlignages")
                }
            }
            HStack(spacing:0) {
                ForEach(MarkerTone.allCases,id:\.self) { tone in
                    let chosen = draft.tone == tone
                    Button { reader.marker?.tone = tone } label: {
                        Circle().fill(Color(uiColor:tone.ink))
                            .frame(width:26,height:26)
                            .overlay { if chosen { Image(systemName:"checkmark").font(.system(size:12,weight:.bold)).foregroundStyle(Palette.mulberry) } }
                            .overlay { if chosen { Circle().stroke(palette.accent,lineWidth:1.6).padding(-3) } }
                            .frame(width:44,height:46).contentShape(Rectangle())
                    }
                    .accessibilityLabel(tone.name)
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
                Spacer(minLength:0)
                Button { reader.selectWholeVerse() } label: {
                    DockAction(title:"Verset",symbol:"text.alignright").frame(width:55)
                }.accessibilityLabel("Sélectionner le verset entier").disabled(draft.anchor == nil)
                Spacer(minLength:0)
                Button { reader.saveMarker() } label: {
                    Image(systemName:"checkmark").font(.system(size:17,weight:.bold))
                        .frame(width:40,height:40).foregroundStyle(palette.paper)
                        .background(palette.accent,in:Circle())
                        .frame(width:48,height:48).contentShape(Rectangle())
                }.accessibilityLabel("Enregistrer le surlignage").disabled(draft.anchor == nil)
            }
        }
        .padding(.horizontal,10)
        .foregroundStyle(palette.accent)
        .buttonStyle(ReaderControlStyle())
        .background(palette.paper.ignoresSafeArea(edges:.bottom))
        .overlay(alignment:.top) { Divider().padding(.horizontal,16) }
        .accessibilityAction(.escape) { reader.marker = nil }
        .sensoryFeedback(.selection,trigger:draft.tone)
    }
}
