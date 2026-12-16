import SwiftUI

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
    @State private var settings = false
    @State private var draftReciter = ""
    @State private var draftFirst = 1
    @State private var draftLast = 1
    @State private var draftLoops = 1
    @State private var first = 1
    @State private var last = 1
    @State private var loops = 1
    private var simple: Bool { !translating && !reader.study.masked && voice.state.status == nil }
    private var palette: Palette { Palette(night:reader.night) }
    private var running: Bool { voice.active || speaker.active }

    var body: some View {
        VStack(spacing:0) {
            if voice.active && reader.study.masked && !reader.study.exam {
                counters(horizontal:true).frame(height:32).padding(.horizontal,18)
                    .background(palette.paper)
            } else if !translating && (voice.state.status == nil || reader.study.masked) {
                HStack(spacing:12) {
                    Image(systemName:"book.pages").foregroundStyle(palette.berry)
                    Text(reader.position.verse == 0 ? reader.reading.chapter.name : "Verset \(reader.position.verse) sur \(reader.reading.chapter.count)")
                    ProgressView(value:Double(reader.position.verse),total:Double(reader.reading.chapter.count))
                        .tint(palette.berry).frame(maxWidth:112).accessibilityHidden(true)
                    Spacer()
                    if voice.active {
                        Image(systemName:"waveform")
                        Text(voice.startedAt,style:.timer).fixedSize()
                    } else {
                        Image(systemName:"clock")
                        Text(ReadingLog.elapsed(reader.readLog.todaySeconds))
                    }
                }
                .font(.caption.weight(.medium)).monospacedDigit()
                .frame(height:32).padding(.horizontal,18)
                .foregroundStyle(Palette(night:reader.night).muted)
                .background(palette.paper)
            }
            if translating && !reader.study.exam {
                VerseTranslation(reader:reader,tracking:running,focusedWord:focusedWord)
                    .id(reader.position.key).frame(height:44)
            } else if let status = voice.state.status, !reader.study.masked {
                Text(status).font(.subheadline).frame(height:32)
            }
            HStack(spacing:4) {
                if speaker.active { playback }
                else if translating && !voice.active { navigation }
                else {
                    if voice.active && !reader.study.masked && !reader.study.exam {
                        counters(horizontal:false).frame(width:130)
                    }
                    if reader.study.masked {
                        HintBar(reader:reader,status:voice.state.status)
                    } else {
                        Button { showErrors.toggle() } label: {
                            if simple {
                                tool("Erreurs",icon:"highlighter",active:showErrors)
                            } else { DockAction(title:"Erreurs",symbol:"highlighter").opacity(showErrors ? 1 : 0.6) }
                        }.accessibilityValue(showErrors ? "Surlignées" : "Masquées")
                    }
                    if simple { Divider().frame(height:26) }
                    Button {
                        lensOpen = false
                        if !reader.study.masked && voice.state == .following {
                            reader.study.maskDuringRecitation(at:reader.position,in:reader.reading)
                        } else { reader.toggleMask() }
                    } label: {
                        if reader.study.masked {
                            DockAction(title:"Afficher",symbol:"eye.slash",compact:true).frame(width:55)
                        } else if simple { tool("Masquer",icon:"eye.slash",active:false) }
                        else { DockAction(title:"Masquer",symbol:"eye") }
                    }
                    primary
                }
            }
            .padding(.horizontal,12).frame(height:translating ? 52 : 64)
        }
        .buttonStyle(.plain).foregroundStyle(Color.white)
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.bottom)
        .background((simple ? palette.paper : Palette.mulberry).ignoresSafeArea(edges:.bottom))
        .overlay(alignment:.top) { if simple { Divider().padding(.horizontal,16) } }
        .onChange(of:selectedMode) { _,item in
            if let item { selectedMode = nil; start(item) }
        }
        .sheet(isPresented:$settings) { audioSettings }
        #if DEBUG && targetEnvironment(simulator)
        .onAppear {
            let args = ProcessInfo.processInfo.arguments
            choices = args.contains("-Modes")
            if args.contains("-Ecoute") {
                draftFirst = 1
                draftLast = reader.reading.chapter.count
                draftReciter = reciter
                settings = true
            }
        }
        #endif
    }

    private func counters(horizontal:Bool) -> some View {
        let metrics = reader.study.sessionMetrics(in:reader.corpus.mushaf)
        let ink = horizontal ? palette.accent : Color.white
        return HStack(spacing:6) {
            if reader.study.visibleSessionErrors != nil {
                let average = metrics.map { value in
                    value.errorsPerPage > 0 && value.errorsPerPage < 0.1 ? "< 0,1" :
                    value.errorsPerPage.formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier:"fr_FR")))
                } ?? "–"
                Text("\(average) err./page")
                    .frame(width:horizontal ? nil : 79,alignment:.trailing)
                    .accessibilityLabel("\(average) erreurs par page")
                Rectangle().fill(ink.opacity(0.25)).frame(width:1,height:13)
                Text(metrics.map { "\($0.percent) %" } ?? "– %")
                    .frame(width:horizontal ? nil : 38,alignment:.leading)
                    .foregroundStyle(horizontal ? palette.berry : Palette.apricot)
                    .accessibilityLabel(metrics.map { "\($0.percent) pour cent de mots corrects" } ?? "En attente de récitation")
            } else if !horizontal {
                Image(systemName:"waveform")
            }
            if horizontal { Spacer(minLength:0) }
            if horizontal || reader.study.visibleSessionErrors == nil {
                Text(voice.startedAt,style:.timer).fixedSize()
            }
        }
        .font(.system(size:12,weight:.semibold,design:.rounded)).monospacedDigit()
        .foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.78)
    }

    private func tool(_ title:String,icon:String,active:Bool) -> some View {
        HStack(spacing:8) {
            Image(systemName:icon).font(.system(size:16,weight:.semibold))
                .foregroundStyle(active ? palette.berry : palette.accent)
                .frame(width:34,height:34)
                .background(active ? Palette.guava.opacity(0.19) : palette.panel,in:Circle())
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(palette.accent)
                .lineLimit(1).minimumScaleFactor(0.75)
        }.frame(maxWidth:.infinity,minHeight:48).contentShape(Rectangle())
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
            .frame(width:46,height:46).background(Palette.sunrise,in:Circle())
            .shadow(color:Palette.guava.opacity(0.26),radius:6,y:3)
            .frame(width:64,height:48).contentShape(Rectangle())
            .gesture(LongPressGesture(minimumDuration:0.38).exclusively(before:TapGesture()).onEnded { value in
                switch value {
                case .first: if !running { withAnimation(.easeOut(duration:0.14)) { choices = true } }
                case .second: activate()
                }
            })
            .sensoryFeedback(.impact(weight:.light),trigger:choices) { _, opened in opened }
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(running ? "Arrêter" : mode.rawValue)
            .accessibilityHint("Appui long pour choisir le mode")
            .accessibilityAction { activate() }
            .accessibilityAction(named:"Mode de lecture") { if !running { choices = true } }
    }

    private func activate() {
        if speaker.active { speaker.stop() }
        else if voice.active { voice.stop(commitTail:true) }
        else { start(mode) }
    }

    private var navigation: some View {
        Group {
            icon("xmark","Fermer") { lensOpen = false }
            Spacer(minLength:0)
            step(1)
            Text("\(reader.position.chapter):\(reader.position.verse)")
                .font(.subheadline.bold()).monospacedDigit().frame(minWidth:55)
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
                .font(.title3.bold()).frame(width:52,height:46)
                .background(Color.white.opacity(0.12),in:RoundedRectangle(cornerRadius:14))
        }
        .accessibilityLabel(delta > 0 ? "Verset suivant" : "Verset précédent")
        .disabled(reader.adjacentVerse(delta) == nil)
    }

    private func icon(_ symbol:String,_ title:String,action:@escaping ()->Void) -> some View {
        Button(action:action) {
            Image(systemName:symbol).font(.title3).foregroundStyle(Palette.apricot)
                .frame(width:44,height:50).contentShape(Rectangle())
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
            if speaker.loading { ProgressView().tint(.white) }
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
            SheetTitle(title:"Écouter",palette:palette) { settings = false }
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
        }.foregroundStyle(palette.accent).presentationDetents([.height(620),.large]).lafzyaSheet(palette)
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
            }.padding(.trailing,20).padding(.bottom,8)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { choose(nil) }
    }
}
