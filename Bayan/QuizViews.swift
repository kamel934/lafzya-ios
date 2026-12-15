import SwiftUI

struct QuizView: View {
    let reader: Reader
    @Environment(\.scenePhase) private var phase
    @State private var config = QuizConfig()
    @State private var voice = RecitationController()
    @State private var saved: Position?
    @State private var wasMasked = false
    @State private var countdown = 0
    @State private var paused = false
    @State private var skip = false
    @State private var quitting = false
    @State private var ending = false
    @State private var source = QuizSource.random
    @State private var customizing = false
    @State private var replaying = false
    @AppStorage("quiz.history") private var history = Data()
    @AppStorage("quiz.ranges") private var ranges = Data()
    @State private var rangeName = ""
    private var savedRanges:[String:QuizConfig] { (try? JSONDecoder().decode([String:QuizConfig].self,from:ranges)) ?? [:] }
    private var scores:[String] { (try? JSONDecoder().decode([String].self,from:history)) ?? [] }
    private var bounded:Bool { replaying || config.duration == .rounds }
    private var clock:Int { !replaying && config.duration == .time ? max(0,config.minutes*60-quiz.elapsed) : quiz.elapsed }
    @State private var note: String?
    @State private var setupOpen = false
    @AppStorage("quiz.config") private var stored = Data()
    private var quiz: QuizSession { reader.quiz }
    private var palette: Palette { Palette(night:reader.night) }

    var body: some View {
        Group {
            if quiz.running, let q = quiz.current {
                round(q)
            } else if !quiz.results.isEmpty {
                report
            } else {
                setup
            }
        }
        .navigationTitle(quiz.running ? "Test de mémoire" : "Test")
        .interactiveDismissDisabled(quiz.running)
        .onAppear {
            if saved == nil {
                saved = reader.position
                wasMasked = reader.study.masked
                quiz.prepare([])
                #if DEBUG && targetEnvironment(simulator)
                let args = ProcessInfo.processInfo.arguments
                if args.contains("-Manche") {
                    let ps = reader.corpus.mushaf.pages[602].map(\.position).filter { $0.chapter == 111 && $0.verse >= 3 }
                    config.lines = 2
                    quiz.prepare([Question(words:ps,cue:2)])
                    quiz.spoken = Set(ps.prefix(4))
                    paused = true
                }
                if args.contains("-Parametres") { customizing = true }
                #endif
                if let old = try? JSONDecoder().decode(QuizConfig.self,from:stored) { config = old }
            }
        }
        .onDisappear {
            if quiz.running { voice.stop(); restore() }
        }
        .onChange(of:phase) { _,state in
            if state == .background && quiz.running { pause() }
        }
        .onChange(of:voice.active) { _,active in
            guard !active, quiz.running else { return }
            if quitting { restore(); reader.panel = nil }
            else if ending || skip || voice.finishedRange { advance() }
            else {
                paused = true
                if let failure = voice.errorMessage { note = failure }
            }
        }
        .task(id:countdown) {
            guard countdown > 0 else { return }
            do { try await Task.sleep(for:.seconds(1)) } catch { return }
            countdown -= 1
            if countdown == 0 && !paused { startRound() }
        }
        .task(id:quiz.running) {
            while quiz.running && !Task.isCancelled {
                do { try await Task.sleep(for:.seconds(1)) } catch { return }
                if !paused && voice.active && !ending {
                    quiz.elapsed += 1
                    if !replaying && config.duration == .time && clock == 0 { finish() }
                }
            }
        }
        .sheet(isPresented:$customizing) { preferences }
        .alert("Test",isPresented:Binding(get:{ note != nil },set:{ if !$0 { note = nil } })) {
            Button("Fermer",role:.cancel) {}
        } message: { Text(note ?? "") }
    }

    private var setup: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                Button { customizing = true } label: {
                    HStack {
                        Label(durationText,systemImage:"timer")
                        Spacer()
                        Label(config.lineTitle,systemImage:"text.alignleft")
                        Spacer()
                        Image(systemName:"slider.horizontal.3")
                    }.font(.subheadline.bold()).padding(16).background(palette.panel,in:RoundedRectangle(cornerRadius:18))
                }
                if config.temporary { Label("Séance temporaire",systemImage:"hourglass").font(.footnote) }
                Text("Mes suggestions").font(.system(.title2,design:.serif).bold())
                ScrollView(.horizontal,showsIndicators:false) {
                    HStack(spacing:12) {
                        suggestion(.warm,"Mes versets familiers")
                        suggestion(.weak,"Mes erreurs à corriger")
                        suggestion(.random,"Tous mes acquis")
                    }
                }
                Text("Choisir un passage").font(.system(.title3,design:.serif).bold())
                if !reader.course.keys.isEmpty {
                    Button { launch(.goal) } label: { Label("Mon programme",systemImage:"calendar").frame(minHeight:44) }
                }
                Button { launch(.random) } label: {
                    Label("Ma mémorisation · \(reader.study.memorized.count) versets",systemImage:"brain.head.profile").frame(minHeight:44)
                }
                ForEach(savedRanges.keys.sorted(),id:\.self) { name in
                    HStack {
                        Button {
                            if let plan = savedRanges[name], let selection = QuizSource(rawValue:plan.selection) {
                                config.first = plan.first; config.last = plan.last; config.chapter = plan.chapter
                                config.chapters = plan.chapters; config.selection = plan.selection
                                launch(selection)
                            }
                        } label: { Label(name,systemImage:"play.circle").frame(minHeight:44) }
                        Spacer()
                        Button {
                            var items = savedRanges
                            items.removeValue(forKey:name)
                            ranges = (try? JSONEncoder().encode(items)) ?? Data()
                        } label: { Image(systemName:"trash").frame(width:44,height:44) }.accessibilityLabel("Supprimer la plage")
                    }
                }
                DisclosureGroup("Sourates, pages ou versets",isExpanded:$setupOpen) { custom }
                    .padding(16).background(palette.panel,in:RoundedRectangle(cornerRadius:16))
                if !scores.isEmpty {
                    DisclosureGroup("Derniers tests") {
                        ForEach(scores.indices,id:\.self) { i in Text(scores[i]).font(.subheadline).padding(.vertical,4) }
                    }
                }
                Text("Le début du passage apparaît. Récite la suite sans indice. Tu verras tes erreurs au bilan. Si la sélection offre moins de départs, le test sera plus court.")
                    .font(.footnote).foregroundStyle(palette.muted)
            }.padding(18)
        }
    }

    private var durationText:String { config.durationTitle }

    private var preferences: some View {
        QuizPreferences(draft:config,palette:palette) { next in
            config = next
            stored = (try? JSONEncoder().encode(next)) ?? Data()
            customizing = false
        }
    }

    private func suggestion(_ source:QuizSource,_ subtitle:String) -> some View {
        let color = UIColor(rgb:source == .weak ? 0xA43950 : source == .warm ? 0x955130 : 0x574671)
        return Button { launch(source) } label: {
            VStack(alignment:.leading,spacing:10) {
                Image(systemName:source.symbol).font(.title2).foregroundStyle(Palette.apricot)
                Text(source.rawValue).font(.system(.title3,design:.serif).bold())
                Text(subtitle).font(.subheadline)
                Label("Commencer",systemImage:"play.circle.fill")
                    .font(.subheadline.bold()).padding(10).background(Color.white.opacity(0.15),in:Capsule())
            }.padding(18).frame(width:224,alignment:.leading).foregroundStyle(Color.white)
                .background(LinearGradient(colors:[Color(uiColor:color),Palette.mulberry],startPoint:.topTrailing,endPoint:.bottomLeading),in:RoundedRectangle(cornerRadius:22))
        }
    }

    private var custom: some View {
        let source = QuizSource(rawValue:config.selection) ?? .chapters
        let limit = source == .pages ? 604 : source == .juz ? 30 : source == .hizb ? 60 : reader.corpus.chapters[config.chapter-1].count
        return VStack(spacing:12) {
            Picker("Plage",selection:$config.selection) {
                ForEach([QuizSource.chapters,.pages,.juz,.hizb,.passage],id:\.self) { Text($0.rawValue).tag($0.rawValue) }
            }.onChange(of:config.selection) { _,_ in config.first = 1; config.last = 1 }
            if source == .chapters {
                NavigationLink("Sourates · \(config.chapters.count)") { ChapterChoice(reader:reader,selected:$config.chapters) }
            } else {
                if source == .passage {
                    ChapterMenu(reader:reader,chapter:$config.chapter).onChange(of:config.chapter) { _,c in
                        config.first = 1
                        config.last = reader.corpus.chapters[c-1].count
                    }
                }
                Stepper("Début · \(config.first)",value:$config.first,in:1...config.last)
                Stepper("Fin · \(config.last)",value:$config.last,in:config.first...max(config.first,limit))
            }
            TextField("Nom de la plage",text:$rangeName).textFieldStyle(.roundedBorder)
            if !rangeName.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                Button("Enregistrer la plage") {
                    var items = savedRanges
                    items[rangeName] = config
                    ranges = (try? JSONEncoder().encode(items)) ?? Data()
                    rangeName = ""
                }.disabled(source == .chapters && config.chapters.isEmpty)
            }
            Button("Commencer le test") { launch(source) }.buttonStyle(.borderedProminent)
        }.padding(.top)
    }

    private func launch(_ source:QuizSource) {
        stored = (try? JSONEncoder().encode(config)) ?? Data()
        let list = config.questions(source,reader:reader)
        guard !list.isEmpty else { note = "Aucun passage disponible ici. Sélectionne une sourate ou une autre plage."; return }
        self.source = source
        begin(list)
    }

    private func begin(_ list:[Question],retry:Bool = false) {
        replaying = retry
        ending = false
        quiz.temporary = config.temporary
        quiz.prepare(list)
        paused = false
        skip = false
        quitting = false
        countdown = 3
    }

    private func startRound() {
        guard let q = quiz.current, !voice.active, quiz.running else { return }
        reader.selectInPanel(q.start)
        voice.start(.fromVerse,reader:reader,guided:q.drill)
    }

    private func pause() {
        paused = true
        countdown = 0
        if voice.active { voice.stop(commitTail:true) }
    }

    private func advance() {
        quiz.finishRound(passed:skip)
        skip = false
        if quiz.current == nil && !bounded && !ending {
            quiz.questions += config.questions(source,reader:reader)
        }
        if quiz.current == nil || ending {
            if !config.temporary {
                let score = "\(Date().formatted(date:.abbreviated,time:.shortened)) · \(quiz.results.filter(\.success).count)/\(quiz.results.count) réussis"
                history = (try? JSONEncoder().encode([score]+Array(scores.prefix(19)))) ?? Data()
            }
            restore()
        }
        else if !paused { startRound() }
    }

    private func finish() {
        ending = true
        countdown = 0
        if voice.active { voice.stop(commitTail:true) }
        else { advance() }
    }

    private func restore() {
        countdown = 0
        quiz.running = false
        if let saved {
            reader.selectInPanel(saved)
            reader.study.mask(wasMasked,at:saved)
        }
    }

    private func round(_ q:Question) -> some View {
        VStack(spacing:18) {
            HStack {
                Text(bounded ? "Manche \(quiz.results.count+1) sur \(quiz.questions.count)" : "Manche \(quiz.results.count+1)").bold()
                Spacer()
                Text(String(format:"%02d:%02d",clock/60,clock%60)).monospacedDigit()
            }
            ProgressView(value:Double(quiz.results.count),total:Double(quiz.questions.count)).tint(Palette.guava)
            VStack(alignment:.leading,spacing:14) {
                if countdown > 0 {
                    Spacer()
                    Text("Prêt à réciter ?").font(.title2.bold()).frame(maxWidth:.infinity)
                    ZStack {
                        Circle().stroke(Palette.apricot.opacity(0.3),lineWidth:10)
                        Circle().trim(from:0,to:CGFloat(countdown)/3)
                            .stroke(Palette.guava,style:StrokeStyle(lineWidth:10,lineCap:.round))
                            .rotationEffect(.degrees(-90)).animation(.linear(duration:0.9),value:countdown)
                        Text("\(countdown)").font(.system(size:78,weight:.bold,design:.rounded))
                            .contentTransition(.numericText())
                    }.frame(height:170).frame(maxWidth:.infinity)
                    Spacer()
                } else {
                    passage(q)
                    Text("\(reader.corpus.chapters[q.start.chapter-1].name) · Verset \(q.start.verse)").font(.headline)
                }
            }.padding(22).frame(maxWidth:.infinity,maxHeight:.infinity)
                .background(LinearGradient(colors:[Palette.apricot.opacity(0.23),palette.panel,Palette.guava.opacity(0.14)],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:28))
                .background(RoundedRectangle(cornerRadius:26).fill(Palette.guava.opacity(0.13)).padding(.horizontal,12).offset(y:-8))
            HStack {
                Button("Arrêter") {
                    if countdown == 0 && (voice.active || !quiz.spoken.isEmpty || !quiz.results.isEmpty) { finish(); return }
                    quitting = true
                    if voice.active { voice.stop() }
                    else { restore(); reader.panel = nil }
                }
                Spacer()
                Button {
                    if paused { paused = false; startRound() } else { pause() }
                } label: {
                    Image(systemName:paused ? "play.fill" : "pause.fill")
                        .foregroundStyle(Palette.mulberry).frame(width:54,height:54).background(Palette.sunrise,in:Circle())
                }.accessibilityLabel(paused ? "Reprendre" : "Pause")
                Spacer()
                Button("Passer") {
                    skip = true
                    if voice.active { voice.stop(commitTail:true) } else { advance() }
                }.disabled(countdown > 0 || paused)
            }.disabled(voice.state == .stopping)
        }.padding(20)
    }

    private func passage(_ q:Question) -> some View {
        let spoken = quiz.spoken.union(reader.study.spoken)
        let visible = spoken.union(q.words.prefix(q.cue))
        let words = q.words.filter(visible.contains)
        let remaining = max(0,q.words.count - words.count)
        let lines = Int(ceil(Double(remaining) * Double(config.lines) / Double(q.words.count)))
        let active = words.last(where:spoken.contains)
        return ScrollViewReader { proxy in
            ScrollView {
                if let book = try? reader.corpus.read(q.start.chapter) {
                    let text = words.reduce(Text("")) { fragment,p in
                        let value = book.verse(p.verse).words[p.index].arabic
                        return fragment + Text(value + " ").foregroundColor(p == active ? palette.berry : palette.accent)
                    }
                    text.font(.custom(Typeface.hafs,fixedSize:32)).lineSpacing(10)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth:.infinity,alignment:.trailing)
                }
                Color.clear.frame(height:1).id("cursor")
                ForEach(0..<lines,id:\.self) { i in
                    RoundedRectangle(cornerRadius:8).fill(palette.muted.opacity(0.11))
                        .frame(height:34).padding(.leading,i == lines-1 ? 56 : 0).padding(.top,10)
                        .accessibilityHidden(true)
                }
            }
            .onChange(of:active) { _,_ in proxy.scrollTo("cursor",anchor:.bottom) }
        }.id(q.id)
    }

    private var report: some View {
        let failed = quiz.results.filter { !$0.success }
        return List {
            Section("Bilan") {
                Text("\((quiz.results.count-failed.count)*100/max(1,quiz.results.count)) % de passages réussis")
                    .font(.system(.title2,design:.serif).bold())
                if !failed.isEmpty { Button("Reprendre les passages difficiles") { begin(failed.map(\.question),retry:true) } }
                Button("Nouveau test") { quiz.prepare([]) }
            }
            ForEach(failed.indices,id:\.self) { index in
                let result = failed[index]
                let p = result.question.start
                Section("\(reader.corpus.chapters[p.chapter-1].name) · \(p.verse)") {
                    if result.passed { Text("Passage passé") }
                    ForEach(result.errors) { event in
                        Text("\(event.kind.title) · \(event.position.verse), mot \(event.position.index+1)")
                    }
                    if !result.missed.isEmpty, let book = try? reader.corpus.read(p.chapter) {
                        Text("Mots non reconnus").font(.caption)
                        Text(result.question.words.filter(result.missed.contains).map { book.verse($0.verse).words[$0.index].arabic }.joined(separator:" "))
                            .font(.custom(Typeface.hafs,fixedSize:26))
                    }
                }
            }
        }
    }
}


private struct QuizPreferences: View {
    @State var draft: QuizConfig
    let palette: Palette
    let commit: (QuizConfig) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing:0) {
            HStack {
                Text("Réglages du test").font(.system(.title,design:.serif).bold())
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName:"xmark").font(.subheadline.bold())
                        .frame(width:44,height:44).background(palette.panel,in:Circle())
                }.accessibilityLabel("Annuler")
            }.padding(.horizontal,18).padding(.vertical,10)
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    StudyBanner(title:draft.durationTitle,detail:"\(draft.lineTitle) par passage · \(draft.temporary ? "Sans historique" : "Avec historique")",symbol:"target")
                    duration
                    length
                    Toggle(isOn:$draft.temporary) {
                        VStack(alignment:.leading,spacing:5) {
                            Label("Séance temporaire",systemImage:"hourglass").font(.headline)
                            Text("Garde le bilan à l’écran sans modifier tes acquis, tes statistiques ou tes erreurs.")
                                .font(.footnote).foregroundStyle(palette.muted).fixedSize(horizontal:false,vertical:true)
                        }
                    }.padding(16).background(palette.panel,in:RoundedRectangle(cornerRadius:20))
                }.padding(.horizontal,18).padding(.bottom,8)
            }.scrollBounceBehavior(.basedOnSize)
            StudyCommit(title:"Appliquer les réglages") { commit(draft) }
        }
        .background(palette.paper.ignoresSafeArea()).foregroundStyle(palette.accent).tint(palette.berry)
    }

    private var duration: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Durée de la séance").font(.headline)
            HStack(spacing:4) {
                ForEach(QuizDuration.allCases,id:\.self) { item in
                    let selected = item == draft.duration
                    Button { draft.duration = item } label: {
                        VStack(spacing:5) {
                            Image(systemName:item == .rounds ? "square.stack" : item == .time ? "timer" : "infinity")
                                .font(.system(size:18,weight:.medium))
                            Text(item.rawValue).font(.footnote.bold()).lineLimit(1).minimumScaleFactor(0.75)
                        }
                        .frame(maxWidth:.infinity,minHeight:56)
                        .foregroundStyle(selected ? .white : palette.muted)
                        .background(selected ? Palette.mulberry : palette.paper,in:RoundedRectangle(cornerRadius:13))
                    }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            if draft.duration == .unlimited {
                Text("Tu décides quand terminer. Le bilan apparaît à l’arrêt du test.")
                    .font(.subheadline).foregroundStyle(palette.muted)
            } else {
                let timed = draft.duration == .time
                let value = timed ? $draft.minutes : $draft.count
                StudyAmount(value:value,bounds:1...(timed ? 90 : 100),
                            unit:timed ? (draft.minutes == 1 ? "minute" : "minutes") : (draft.count == 1 ? "question" : "questions"),palette:palette)
                HStack(spacing:8) {
                    ForEach([5,10,15,20],id:\.self) { n in
                        Button { value.wrappedValue = n } label: {
                            Text(timed ? "\(n) min" : "\(n)").font(.subheadline.bold())
                                .frame(maxWidth:.infinity,minHeight:34)
                                .foregroundStyle(value.wrappedValue == n ? palette.berry : palette.muted)
                                .background(value.wrappedValue == n ? palette.selection : palette.paper,in:Capsule())
                                .frame(minHeight:42).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityAddTraits(value.wrappedValue == n ? .isSelected : [])
                    }
                }
            }
        }.padding(15).background(palette.panel,in:RoundedRectangle(cornerRadius:20))
    }

    private var length: some View {
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Text("Longueur du passage").font(.headline)
                Spacer()
                Text(draft.lineTitle).font(.subheadline.bold()).monospacedDigit().foregroundStyle(palette.berry)
            }
            Slider(value:Binding(get:{ Double(draft.lines) },set:{ draft.lines = Int($0.rounded()) }),in:1...15,step:1)
                .accessibilityLabel("Lignes par passage").accessibilityValue(draft.lineTitle)
            HStack {
                ForEach([2,5,10,15],id:\.self) { n in
                    Button { draft.lines = n } label: {
                        Text(n == 2 ? "Court" : n == 5 ? "Moyen" : n == 10 ? "Long" : "15 lignes")
                            .font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.7)
                            .foregroundStyle(n == draft.lines ? palette.berry : palette.muted)
                            .frame(maxWidth:.infinity,minHeight:34)
                            .background(n == draft.lines ? palette.selection : palette.paper,in:Capsule())
                            .frame(minHeight:42).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityValue("\(n) lignes")
                }
            }
            Divider()
            Toggle("Finir le dernier verset",isOn:$draft.wholeVerse).font(.subheadline.weight(.medium))
        }.padding(16).background(palette.panel,in:RoundedRectangle(cornerRadius:20))
    }
}
