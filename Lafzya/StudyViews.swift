import SwiftUI
import Charts

private func chapterNumber(_ n: Double) -> String {
    if n > 0 && n < 0.1 { return "< 0,1" }
    return n.formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier:"fr_FR")))
}

private extension ChapterSummary {
    var rate: String { score.map { chapterNumber($0.precisionPercent) + " %" } ?? "—" }
    var average: String { score.map { chapterNumber($0.errorsPerPage) } ?? "—" }
    var pageCount: String { chapterNumber(pages) + (pages >= 2 ? " pages" : " page") }
    var errorCount: String { score == nil ? "Non évaluée" : "\(errors.count) " + (errors.count > 1 ? "erreurs" : "erreur") }
}

// L’historique reste au-dessus du lecteur pour conserver la séance et la position.
struct ChapterHistory: View {
    let reader: Reader
    let chapter: Chapter
    let voice: RecitationController
    let close: () -> Void
    private var palette: Palette { Palette(night:reader.night) }
    @State private var archive: [ChapterSummary] = []
    @State private var expanded: UUID?
    @State private var book: Reading?
    @State private var older: [ReviewItem] = []
    @State private var showOlder = false
    @State private var showLive = false
    @State private var mastery: ChapterMastery?

    var body: some View {
        let current = reader.study.liveSummary(for:chapter.id,in:reader.corpus.mushaf)
        VStack(spacing:0) {
            HStack(spacing:10) {
                Button(action:close) {
                    Image(systemName:"chevron.left").font(.body.bold()).frame(width:44,height:44)
                }.accessibilityLabel("Retour au Moushaf")
                VStack(alignment:.leading,spacing:1) {
                    Text(chapter.name).font(.system(.title3,design:.serif).bold())
                    Text("Historique de récitation").font(.caption).foregroundStyle(palette.muted)
                }
                Spacer()
                if voice.active {
                    Button { voice.stop(commitTail:true) } label: {
                        HStack(spacing:7) {
                            Image(systemName:"stop.fill")
                            Text(voice.startedAt,style:.timer).fixedSize()
                        }.font(.subheadline.bold()).monospacedDigit()
                        .padding(.horizontal,12).frame(height:34)
                        .background(palette.selection,in:Capsule()).frame(minHeight:44)
                    }.accessibilityLabel("Arrêter la récitation")
                }
            }
            .padding(.leading,4).padding(.trailing,16).padding(.vertical,7)
            .background(palette.paper)
            ScrollView {
                LazyVStack(alignment:.leading,spacing:14) {
                    if let current { liveCard(current) }
                    else if voice.active {
                        Label("Aucun mot évalué dans cette sourate pour le moment.",systemImage:"waveform")
                            .font(.subheadline).foregroundStyle(palette.muted)
                    }
                    masteryCard
                    if archive.contains(where:{ $0.score != nil }) {
                        ChapterTrend(sessions:archive,palette:palette)
                    }
                    HStack {
                        Text("Séances précédentes").font(.headline)
                        Spacer()
                        Text(String(archive.count)).font(.subheadline.bold()).foregroundStyle(palette.muted)
                    }
                    if archive.isEmpty {
                        Label("Tes séances au micro apparaîtront ici une fois terminées.",systemImage:"clock.arrow.circlepath")
                            .font(.subheadline).foregroundStyle(palette.muted).padding(16)
                            .frame(maxWidth:.infinity,alignment:.leading).lafzyaCard(palette)
                    }
                    ForEach(archive.reversed()) { session in
                        row(session)
                    }
                    if !older.isEmpty {
                        DisclosureGroup("Autres signalements · \(older.count)",isExpanded:$showOlder) {
                            if showOlder { details(older,dated:true) }
                        }.font(.subheadline.bold()).padding(15).lafzyaCard(palette)
                    }
                    if reader.study.reviews.saveFailed {
                        Text("L’enregistrement du dernier bilan a échoué.").foregroundStyle(.red)
                    }
                }.padding(16)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(palette.accent)
        .background(palette.canvas.ignoresSafeArea())
        .accessibilityAction(.escape) { close() }
        .onAppear { book = try? reader.corpus.read(chapter.id); load() }
        .onChange(of:voice.active) { _,_ in load() }
    }

    private func load() {
        let study = reader.study
        let records = study.reviews.logs(for:chapter.id)
        let linked = Set(records.flatMap(\.issueIDs)).union(study.sessionErrors.map(\.id))
        older = study.history.filter { $0.position.chapter == chapter.id && !linked.contains($0.id) }
        archive = study.chapterHistory(chapter.id,in:reader.corpus.mushaf)
        mastery = study.reviews.mastery(chapter,known:study.memorized)
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-HistoriqueSourate"), let book {
            showLive = ProcessInfo.processInfo.arguments.contains("-Detail")
            mastery = ChapterMastery(measured:chapter.count,percent:92)
            archive = [3,2,4,1,2,1,0,2,0,1,0,0].enumerated().compactMap { offset,n in
                var sample = Attempt()
                sample.started = Date().addingTimeInterval(-Double(12-offset)*86400)
                for v in 1...book.chapter.count {
                    for i in book.verse(v).words.indices {
                        sample.spoken.insert(Position(chapter:chapter.id,verse:v,index:i))
                    }
                }
                for i in 0..<n {
                    let p = Position(chapter:chapter.id,verse:i+1,index:0)
                    sample.errors[String(i)] = ReviewItem(id:String(i),position:p,kind:.wrong,date:sample.started,manual:false)
                }
                return ChapterLog(chapter:chapter.id,attempt:sample).summary(in:reader.corpus.mushaf,issues:sample.errors)
            }
        }
        #endif
    }

    private var masteryCard: some View {
        DisclosureGroup {
            Text("Estimation du rappel dans 24 h pour les versets évalués en entier, texte masqué. Elle évolue avec l’espacement des séances, les erreurs, les indices et les pauses répétées.")
                .font(.footnote).foregroundStyle(palette.muted)
                .frame(maxWidth:.infinity,alignment:.leading).padding(.top,8)
        } label: {
            HStack(spacing:10) {
                Image(systemName:"brain.head.profile").font(.title3).foregroundStyle(palette.berry)
                VStack(alignment:.leading,spacing:3) {
                    Text("Maîtrise estimée").font(.subheadline.bold())
                    Text(mastery.map { "\($0.measured) sur \(chapter.count) versets évalués" } ?? "Récite de mémoire pour l’estimer")
                        .font(.caption).foregroundStyle(palette.muted)
                }
                Spacer(minLength:2)
                if let mastery {
                    Text("\(mastery.percent) %").font(.system(.title3,design:.rounded).bold()).monospacedDigit()
                }
            }.frame(minHeight:44)
        }.padding(.horizontal,16).padding(.vertical,9).lafzyaCard(palette)
    }

    // Une séance sans faute reste aussi lisible que les séances dépliables.
    @ViewBuilder private func errorControl<Content:View>(_ item:ChapterSummary, expanded:Binding<Bool>,
                                                         @ViewBuilder label:() -> Content) -> some View {
        if item.errors.isEmpty {
            label()
        } else {
            Button { expanded.wrappedValue.toggle() } label: { label() }
                .accessibilityValue(expanded.wrappedValue ? "Détails affichés" : "Détails masqués")
        }
    }

    private func liveCard(_ item:ChapterSummary) -> some View {
        VStack(alignment:.leading,spacing:13) {
            HStack {
                VStack(alignment:.leading,spacing:6) {
                    Label("Séance en cours",systemImage:"waveform").font(.subheadline.bold()).foregroundStyle(palette.berry)
                    Text(item.rangeLabel).font(.headline)
                    Text(item.pageCount).font(.caption).foregroundStyle(palette.muted)
                }
                Spacer()
                ZStack {
                    Circle().stroke(palette.rule,lineWidth:6)
                    Circle().trim(from:0,to:CGFloat((item.score?.precisionPercent ?? 0)/100))
                        .stroke(palette.berry,style:StrokeStyle(lineWidth:6,lineCap:.round))
                        .rotationEffect(.degrees(-90))
                    Text(item.rate).font(.system(.body,design:.rounded).bold()).monospacedDigit()
                        .foregroundStyle(palette.precisionColor(item.score?.precisionPercent))
                        .lineLimit(1).minimumScaleFactor(0.7).padding(5)
                }.frame(width:80,height:80).accessibilityLabel("Précision \(item.rate)")
            }
            Divider()
            errorControl(item, expanded:$showLive) {
                HStack {
                    Text(item.errorCount).foregroundStyle(palette.berry)
                    Spacer()
                    Text(item.average + " / page")
                    if !item.errors.isEmpty { Image(systemName:showLive ? "chevron.up" : "chevron.down") }
                }.font(.subheadline.bold()).frame(minHeight:40).contentShape(Rectangle())
            }
            if showLive { details(item.errors) }
        }.padding(16).lafzyaCard(palette)
    }

    private func row(_ item:ChapterSummary) -> some View {
        let open = expanded == item.id
        return VStack(alignment:.leading,spacing:10) {
            errorControl(item, expanded:Binding(get:{ open },set:{ expanded = $0 ? item.id : nil })) {
                HStack(spacing:10) {
                    VStack(alignment:.leading,spacing:5) {
                        Text(item.date.formatted(.dateTime.day().month(.abbreviated).year().hour().minute().locale(Locale(identifier:"fr_FR"))))
                            .font(.caption).foregroundStyle(palette.muted)
                        Text(item.rangeLabel).font(.subheadline.bold()).lineLimit(open ? nil : 1)
                        Text(item.pageCount + " · " + item.errorCount).font(.caption).foregroundStyle(palette.muted)
                    }
                    Spacer(minLength:0)
                    VStack(alignment:.trailing,spacing:5) {
                        Text(item.rate).font(.headline)
                            .foregroundStyle(palette.precisionColor(item.score?.precisionPercent))
                        Text(item.average + " / page").font(.caption).foregroundStyle(palette.muted)
                    }.monospacedDigit().fixedSize()
                    if !item.errors.isEmpty {
                        Image(systemName:open ? "chevron.up" : "chevron.down").font(.caption)
                    } else {
                        Image(systemName:item.score == nil ? "minus" : "checkmark").font(.caption)
                    }
                }.contentShape(Rectangle())
            }
            if open { details(item.errors) }
        }.padding(14).lafzyaCard(palette,radius:16)
    }

    private func details(_ items:[ReviewItem], dated:Bool = false) -> some View {
        ForEach(items) { item in
            let p = item.position
            Divider()
            HStack {
                VStack(alignment:.leading,spacing:3) {
                    Text("Verset \(p.verse) · \(item.kind.title)").font(.subheadline.weight(.medium))
                    if dated { Text(item.date.formatted(date:.abbreviated,time:.shortened)).font(.caption) }
                    if let note = item.vowelDetail { Text(note).font(.caption) }
                }
                Spacer()
                if item.kind != .skipped && item.kind != .foreign, let book, book.contains(p) {
                    Text(book.verse(p.verse).words[p.index].arabic).font(.custom(Typeface.hafs,fixedSize:26))
                        .foregroundStyle(palette.berry)
                }
            }
        }
    }
}

private struct ChapterTrend: View {
    let sessions: [ChapterSummary]
    let palette: Palette
    @State private var period = TrendPeriod.month
    @State private var accuracy = false
    @State private var selection: Int?
    private var amber: Color { palette.night ? Palette.apricot : Color(uiColor:UIColor(rgb:0xA65414)) }

    var body: some View {
        let series = TrendPoint.series(sessions,period:period,accuracy:accuracy)
        VStack(alignment:.leading,spacing:13) {
            HStack {
                Text("Évolution").font(.headline)
                Spacer()
                Menu {
                    Picker("Période",selection:$period) {
                        ForEach(TrendPeriod.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                    }
                } label: {
                    HStack(spacing:6) {
                        Text(period.rawValue)
                        Image(systemName:"chevron.down").font(.caption2.bold())
                    }.font(.subheadline.weight(.medium)).padding(.horizontal,11).frame(height:31)
                        .background(palette.panel,in:Capsule()).frame(minHeight:40)
                }.accessibilityLabel("Période, \(period.rawValue)")
            }
            Picker("Indicateur",selection:$accuracy) {
                Text("Erreurs / page").tag(false)
                Text("Précision").tag(true)
            }.pickerStyle(.segmented)
            if series.isEmpty {
                Text("Aucune séance évaluée sur cette période.").font(.subheadline)
                    .foregroundStyle(palette.muted).padding(.vertical,24)
            } else {
                let item = series[min(max(selection ?? series.count-1,0),series.count-1)]
                HStack {
                    Text(item.session.date.formatted(.dateTime.day().month(.abbreviated).year().hour().minute().locale(Locale(identifier:"fr_FR"))))
                        .font(.caption).foregroundStyle(palette.muted)
                    Spacer()
                    Text(accuracy ? item.session.rate : item.session.average + " / page")
                        .font(.subheadline.bold()).foregroundStyle(accuracy ? palette.precisionColor(item.value) : palette.berry)
                }.monospacedDigit()
                graph(series,selected:item)
                HStack {
                    if let average = item.average {
                        RoundedRectangle(cornerRadius:1).fill(amber).frame(width:14,height:3)
                        Text("Moy. 5 séances")
                        Text(chapterNumber(average) + (accuracy ? " %" : " / page")).bold()
                            .foregroundStyle(accuracy ? palette.precisionColor(average) : amber)
                    } else {
                        Text("Séance \(item.index+1) sur \(series.count)")
                    }
                    Spacer(minLength:2)
                    Text(item.session.rangeLabel).lineLimit(1)
                }.font(.caption).foregroundStyle(palette.muted)
            }
        }
        .padding(.horizontal,16).padding(.top,10).padding(.bottom,16).lafzyaCard(palette)
        .onChange(of:period) { _,_ in selection = nil }
    }

    private func graph(_ series:[TrendPoint],selected:TrendPoint) -> some View {
        let top = accuracy ? 100.0 : max(1.0,ceil(series.map(\.value).max() ?? 1))
        let bottom = accuracy ? max(0.0,min(90.0,floor((series.map(\.value).min() ?? 0)/10)*10)) : 0.0
        return Chart {
            ForEach(series) { point in
                LineMark(x:.value("Séance",point.index),y:.value("Résultat",point.value),
                         series:.value("Série","Résultat"))
                    .foregroundStyle(palette.berry).lineStyle(StrokeStyle(lineWidth:1.8,lineJoin:.round))
                if let mean = point.average {
                    LineMark(x:.value("Séance",point.index),y:.value("Moyenne",mean),
                             series:.value("Série","Moyenne"))
                        .foregroundStyle(amber).lineStyle(StrokeStyle(lineWidth:2,lineCap:.round,dash:[4,4]))
                }
                if point.index == selected.index || series.count < 50 {
                    PointMark(x:.value("Séance",point.index),y:.value("Résultat",point.value))
                        .foregroundStyle(palette.berry).symbolSize(point.index == selected.index ? 58 : 13)
                }
            }
            RuleMark(x:.value("Sélection",selected.index)).foregroundStyle(palette.berry.opacity(0.22))
        }
        .chartXAxis(.hidden)
        .chartXScale(domain:0...max(1,series.count-1),range:.plotDimension(startPadding:6,endPadding:6))
        .chartYScale(domain:bottom...top,range:.plotDimension(startPadding:6,endPadding:6))
        .chartYAxis { AxisMarks(position:.leading,values:.automatic(desiredCount:4)) }
        .chartXSelection(value:$selection)
        .frame(height:120)
        .accessibilityLabel(accuracy ? "Précision par séance en pourcentage" : "Erreurs par page au fil des séances")
    }
}

struct DockAction: View {
    let title: String
    let symbol: String

    var body: some View {
        VStack(spacing:3) {
            Image(systemName:symbol).font(.system(size:17,weight:.medium))
            Text(title).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth:.infinity,minHeight:44).contentShape(Rectangle())
    }
}

struct RevealBar: View {
    let reader: Reader
    private var palette: Palette { Palette(night:reader.night) }

    var body: some View {
        if reader.study.prompt != nil {
            HStack(spacing:0) {
                revealButton(.word,"Dévoiler le prochain mot")
                Rectangle().fill(palette.rule).frame(width:1,height:18)
                revealButton(.verse,"Dévoiler jusqu’à la fin du verset masqué")
            }.background(palette.panel,in:Capsule())
        } else {
            Text("Fin du Coran").font(.footnote).foregroundStyle(palette.muted)
        }
    }

    private func revealButton(_ choice: Reveal, _ hint: String) -> some View {
        Button { reader.disclose(choice) } label: {
            Image(systemName:choice == .word ? "chevron.left" : "chevron.left.2")
                .font(.system(size:17,weight:.semibold)).foregroundStyle(palette.berry)
                .frame(width:45,height:36)
                .frame(height:44).contentShape(Rectangle())
        }.accessibilityLabel(hint)
    }
}

struct StudySettings: View {
    @Bindable var reader: Reader
    @Bindable var study: Study

    var body: some View {
        ExtrasSettings(learning: reader.learning, translateWhileReciting: $reader.translateWhileReciting)
        Section {
            Toggle("Erreurs et oublis", isOn: $study.checks)
            if study.checks {
                Picker("Sur erreur confirmée", selection: $study.feedback) {
                    ForEach(Feedback.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                if study.feedback.sounds {
                    Text("Un son bref accompagne la vibration. Elle est plus marquée pour un saut de verset ou de sourate.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                DisclosureGroup("Contrôles avancés") {
                    Toggle("Prononciation et tajwid", isOn: $study.vowels)
                    Text("Tilawa V5 vérifie les voyelles, la chadda, certaines lettres et règles de tajwid. Ces indications sont expérimentales et ne changent pas tes dates de révision.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        } header: { Text("Récitation et corrections") } footer: {
            Text("En mode Test, les corrections apparaissent uniquement au bilan. Une pause suspend le suivi jusqu’à « Reprendre ». Le micro reste actif.")
        }
        Section {
            Toggle("Masquer les versets", isOn: Binding(get: { study.masked },
                set: { study.mask($0, at: reader.position) }))

            NavigationLink("Sourates que je connais") { KnownChapters(reader: reader) }
        } header: { Text("Mémorisation et indices") } footer: {
            Text("Récitez un verset entier en mode masqué pour le marquer comme mémorisé. Les indices seuls ne comptent pas.")
        }
        Section {
            DisclosureGroup("Comment sont choisies les dates ?") {
                Text("FSRS 6 vise 90 % de rappel. Le programme privilégie les versets que tu risques d’oublier avant ta prochaine séance. Les erreurs et les indices rapprochent la révision. Une pause de 4 à 12 secondes entre deux mots du même verset peut aussi la rapprocher si elle se répète sur deux jours de pratique. Elle ne compte jamais comme erreur. Tu peux modifier la note dans le bilan.").font(.footnote)
            }
        } header: { Text("Révisions") }
    }
}

struct KnownChapters: View {
    let reader: Reader
    @State private var query = ""
    @State private var selected: Int?
    private var study: Study { reader.study }
    private var palette: Palette { Palette(night: reader.night) }

    var body: some View {
        let chapters = reader.corpus.chapters
        let counts = chapters.map { study.count($0) }
        List {
            Section {
                Text("Cochez une sourate entière ou touchez son nom pour sélectionner des versets.")
                    .font(.subheadline).foregroundStyle(palette.muted)
            }
            Section("Mes sourates") {
                ForEach(chapters.filter { $0.matches(query) }) { c in
                    let count = counts[c.id - 1]
                    HStack(spacing: 12) {
                        Button { study.setKnown(c, count != c.count) } label: {
                            Image(systemName: count == c.count ? "checkmark.circle.fill" :
                                    (count > 0 ? "minus.circle" : "circle"))
                                .font(.title2).foregroundStyle(palette.accent)
                                .frame(width: 38, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(count == c.count ? "Décocher \(c.name)" : "Je connais \(c.name)")
                        Button { selected = c.id } label: {
                            HStack {
                                Text("\(c.id) · \(c.name)").font(.body)
                                Spacer()
                                Text("\(count)/\(c.count)").font(.caption).foregroundStyle(.secondary)
                                Image(systemName: "chevron.right").font(.caption2)
                            }.contentShape(Rectangle()).frame(minHeight: 44)
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "Retrouver une sourate")
        .navigationTitle("Sourates connues")
        .navigationDestination(item:$selected) { number in
            let chapter = chapters[number-1]
            List {
                Section {
                    Toggle("Je connais toute la sourate", isOn: Binding(
                        get: { study.count(chapter) == chapter.count },
                        set: { study.setKnown(chapter, $0) }))
                }
                Section("Versets mémorisés") {
                    ForEach(1...chapter.count, id: \.self) { n in
                        HStack {
                            Button {
                                let p = Position(chapter: chapter.id, verse: n, index: 0)
                                reader.open(chapter.id, at: p)
                            } label: { Label("Verset \(n)", systemImage: "book") }
                                .buttonStyle(.borderless)
                            Spacer()
                            Toggle("Verset \(n) mémorisé", isOn: Binding(
                                get: { study.known(chapter.id, n) },
                                set: { study.setKnown(chapter, $0, verse: n) })).labelsHidden()
                        }
                    }
                }
            }
            .navigationTitle(chapter.name)
            .navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden)
            .lafzyaPage(palette)
        }
    }

}

struct WordHistory: View {
    let reader: Reader

    var body: some View {
        let recent = reader.study.reviews.difficulties()
        let history = reader.study.history
        let grouped = Dictionary(grouping: history, by: \.position)
        let words = grouped.keys.sorted {
            let a = grouped[$0]!, b = grouped[$1]!
            return a.count == b.count ? a[0].date > b[0].date : a.count > b.count
        }
        List {
            if !recent.isEmpty {
                Section {
                    ForEach(recent.keys.sorted { recent[$0]! > recent[$1]! }) { p in
                        HistoryRow(reader: reader, position: p, events: grouped[p] ?? [])
                    }
                } header: { Text("À revoir") } footer: {
                    Text("Les 12 dernières séances masquées par mot comptent, avec plus de poids pour les plus récentes. Une ampoule indique un indice, un œil un mot dévoilé.")
                }
            }
            if words.isEmpty && recent.isEmpty {
                ContentUnavailableView("Aucun mot à revoir", systemImage: "checkmark.circle",
                    description: Text("Les erreurs de récitation confirmées apparaîtront ici."))
            } else if !words.isEmpty {
                Section {
                    ForEach(words) { p in
                        if let events = grouped[p] {
                            HistoryRow(reader: reader, position: p, events: events)
                        }
                    }
                } header: {
                    Text("\(words.count) mots · \(history.count) signalements")
                } footer: {
                    Text("Ouvrez un mot pour consulter les dates ou retirer une fausse alerte. La réécoute se configure dans Réglages. Maintenez le bouton de lecture pour effacer un extrait.")
                }
            }
        }
        .navigationTitle("Erreurs par mot")
    }
}

struct HistoryRow: View {
    let reader: Reader
    let position: Position
    let events: [ReviewItem]
    @State private var word: Word?

    var body: some View {
        DisclosureGroup {
            Trend(reader: reader, position: position)
            ForEach(events) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.kind.title + (item.manual ? " · Manuel" : " · Micro"))
                        if let detail = item.vowelDetail { Text(detail).font(.footnote) }
                        Text(item.date.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    ClipButton(id:item.id)
                    Button { VoiceClips.delete(item.id); reader.study.remove(item.id) } label: {
                        Image(systemName: "trash").frame(width: 44, height: 44)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Retirer ce signalement")
                }
            }
            if let range = reader.drill(from: position.key, through: position.key) {
                Button("Réciter le verset") { reader.launch(range) }.buttonStyle(.borderless)
            }
            Button("Relire dans le Moushaf") {
                reader.study.mask(false, at: position)
                reader.open(position.chapter, at: position, focusWord:true)
            }.buttonStyle(.borderless)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(position.chapter):\(position.verse) · Mot \(position.index + 1)")
                        .font(.subheadline.weight(.medium))
                    Text((events.isEmpty ? "Indice · " : "\(events.count) fois · ") + (word?.french ?? ""))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(word?.arabic ?? "").font(.custom(Typeface.hafs, fixedSize: 26))
            }
        }.task(id: position) {
            if let book = try? reader.corpus.read(position.chapter), book.contains(position) {
                word = book.verse(position.verse).words[position.index]
            }
        }
    }
}

struct EchoList: View {
    let reader: Reader

    var body: some View {
        let key = "\(reader.position.chapter):\(reader.position.verse)"
        let matches = reader.corpus.echoes[key] ?? []
        List {
            if matches.isEmpty {
                ContentUnavailableView("Aucun rapprochement trouvé", systemImage: "text.magnifyingglass",
                    description: Text("L’index compare les mots communs. D’autres ressemblances peuvent exister."))
            } else {
                Section {
                    ForEach(matches) { match in
                        NavigationLink("Trouver la suite") {
                            ForkExercise(reader: reader, start: reader.position, pair: match)
                        }
                        EchoPair(reader: reader, match: match)
                    }
                } header: {
                    Text("\(key) · \(matches.count) rapprochements")
                } footer: {
                    Text("Comparaison automatique du vocabulaire, sans les signes de vocalisation. Les mots soulignés diffèrent. Le sens français de chaque verset est donné pour le contexte.")
                }
            }
        }
        .navigationTitle("Versets similaires")
    }
}

private struct EchoPair: View {
    let reader: Reader
    let match: Echo
    @State private var other: Verse?
    @State private var failed = false

    var body: some View {
        let p = Position(chapter: match.chapter, verse: match.verse, index: 0)
        VStack(alignment: .leading, spacing: 12) {
            if let other {
                if match.left.isEmpty && match.right.isEmpty {
                    Text("Mêmes mots").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
                excerpt(reader.verse, chapter: reader.position.chapter, changed: match.left)
                Divider()
                excerpt(other, chapter: match.chapter, changed: match.right)
                Button("Ouvrir le verset \(match.id)") {
                    reader.open(match.chapter, at: p)
                }.buttonStyle(.borderless)
            } else if failed { Text("Passage indisponible") }
            else { ProgressView() }
        }
        .padding(.vertical, 8)
        .task(id: match.id) {
            if let book = try? reader.corpus.read(p.chapter), book.contains(p) {
                other = book.verse(p.verse)
            } else { failed = true }
        }
    }

    private func excerpt(_ verse: Verse, chapter: Int, changed: [Int]) -> some View {
        let palette = Palette(night: reader.night)
        var line = AttributedString()
        for (i,word) in verse.words.enumerated() {
            if i > 0 { line.append(AttributedString(" ")) }
            var part = AttributedString(word.arabic)
            if changed.contains(i) {
                part.foregroundColor = palette.berry
                part.underlineStyle = .single
            }
            line.append(part)
        }
        return VStack(alignment: .leading, spacing: 6) {
            Text("\(reader.corpus.chapters[chapter - 1].name) · \(verse.id)")
                .font(.caption.weight(.semibold)).foregroundStyle(palette.berry)
            Text(line).font(.custom(Typeface.hafs, fixedSize: 25))
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.layoutDirection, .rightToLeft)
            Text(verse.meaning).font(.system(.subheadline, design: .serif))
        }
    }
}

struct ReadingLogView: View {
    let reader: Reader
    @State private var today = false
    private var palette: Palette { Palette(night: reader.night) }
    private var log: ReadingLog { reader.readLog }

    var body: some View {
        let verses = reader.pageVerses
        let multiple = Set(verses.map(\.chapter)).count > 1
        let recited = reader.study.totals.unique
        let count = verses.filter { recited.contains($0.key) }.count
        let total = reader.corpus.chapters.reduce(0) { $0 + $1.count }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("Période", selection: $today) {
                    Text("Aujourd’hui").tag(true)
                    Text("Depuis le début").tag(false)
                }.pickerStyle(.segmented)
                counters
                NavigationLink(value: Panel.history) {
                    HStack(spacing: 12) {
                        Label("Historique des erreurs", systemImage: "clock.arrow.circlepath").font(.headline)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.bold())
                    }
                    .padding(16).background(palette.panel, in: RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(.plain)
                .accessibilityHint("Afficher les erreurs par mot")
                CalendarSection(learning: reader.learning)
                VStack(spacing: 8) {
                    HStack {
                        Text("Coran").fontWeight(.semibold)
                        Spacer()
                        Text("\(recited.count) / \(total) versets").monospacedDigit()
                    }.font(.subheadline)
                    ProgressView(value: Double(recited.count), total: Double(total)).tint(palette.berry)
                }
                Divider()
                HStack {
                    Text("Page \(reader.page)")
                    Spacer()
                    Text("\(count) / \(verses.count) lus")
                }.font(.headline)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: multiple ? 4 : 5), spacing: 9) {
                    ForEach(verses) { p in
                        verseCell(p, multiple: multiple, marked: recited.contains(p.key))
                    }
                }
                Group {
                    Text("Sans micro, seul le temps de lecture est compté. Au micro, un verset est validé dès que tous ses mots sont reconnus.")
                    Text("Chaque répétition complète ajoute un verset et ses lettres aux compteurs. La progression du Coran ne compte chaque verset qu’une fois.")
                    Text("Le temps actif s’arrête quand vous quittez la lecture, masquez les versets ou restez une minute sans interaction.")
                }
                .font(.subheadline).foregroundStyle(palette.muted).lineSpacing(3)
            }
            .padding(20)
        }
        .background(palette.paper)
        .foregroundStyle(palette.accent)
        .navigationTitle("Ma lecture")
    }

    private var counters: some View {
        let stats = reader.study.totals
        let day = stats.today
        let completed = today ? day.completed : stats.completed
        let letters = today ? day.letters : stats.letters
        return HStack(spacing: 0) {
            counter(completed.formatted(), completed == 1 ? "Verset récité" : "Versets récités")
            Divider().overlay(Color.white.opacity(0.2))
            counter(letters.formatted(), "Lettres lues")
            Divider().overlay(Color.white.opacity(0.2))
            counter(ReadingLog.elapsed(today ? log.todaySeconds : log.seconds), "Temps actif")
        }
        .padding(.vertical, 17)
        .background(Palette.mulberry, in: RoundedRectangle(cornerRadius: 18))
    }

    private func counter(_ value: String, _ title: String) -> some View {
        VStack(spacing: 6) {
            Text(value).font(.system(size: 23, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(Palette.apricot)
            Text(title).font(.caption.weight(.medium)).foregroundStyle(.white)
        }
        .lineLimit(1).minimumScaleFactor(0.55).padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func verseCell(_ p: Position, multiple: Bool, marked: Bool) -> some View {
        let current = p.key == reader.position.key
        let shape = RoundedRectangle(cornerRadius: 13)
        return HStack(spacing: 4) {
            Text(multiple ? "\(p.chapter):\(p.verse)" : String(p.verse))
                .font(.system(size: multiple ? 15 : 17, weight: .semibold))
            if marked { Image(systemName: "checkmark").font(.caption2.bold()) }
        }
        .lineLimit(1).minimumScaleFactor(0.72)
        .frame(maxWidth: .infinity, minHeight: 47)
        .foregroundStyle(marked ? Palette.apricot : palette.accent)
        .background(marked ? Palette.mulberry : palette.panel, in: shape)
        .overlay { if current { shape.strokeBorder(palette.berry, lineWidth: 2) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sourate \(p.chapter), verset \(p.verse)")
        .accessibilityValue(marked ? "Récité" : "Non récité")
    }
}

struct StatisticsView: View {
    let reader: Reader

    var body: some View {
        let study = reader.study
        let stats = study.totals
        let total = reader.corpus.chapters.reduce(0) { $0 + $1.count }
        let palette = Palette(night: reader.night)
        List {
            Section {
                NavigationLink {
                    ReadingLogView(reader: reader)
                } label: {
                    Label("Ma lecture", systemImage: "book.pages")
                }
                meter("Achèvement du Coran", stats.unique.count, total, palette.accent)
                meter("Mémorisation", study.memorized.count, total, palette.berry)
            } footer: {
                Text("L’achèvement compte chaque verset récité en entier une seule fois. La mémorisation inclut vos sélections et les versets récités en mode masqué.")
            }
            Section {
                LabeledContent("Versets récités", value: String(stats.completed))
                LabeledContent("Dont répétitions", value: String(stats.completed - stats.unique.count))
                LabeledContent("Temps estimé", value: stats.duration)
            } header: {
                Text("Récitation au micro")
            } footer: {
                Text("Le temps estimé repose sur les changements de mot reconnus, avec au plus trois secondes par intervalle. Les indices et les pages simplement consultées ne comptent pas.")
            }
            Section {
                NavigationLink("Mon programme") { CourseView(reader:reader) }
                if study.reviews.last != nil {
                    NavigationLink("Dernier bilan") { SessionReport(reader: reader) }
                }
            }
        }
        .navigationTitle("Statistiques")
    }

    private func meter(_ name: String, _ n: Int, _ total: Int, _ color: Color) -> some View {
        let fraction = Double(n) / Double(total)
        return VStack(alignment: .leading, spacing: 10) {
            Text(name).font(.headline)
            HStack(alignment: .firstTextBaseline) {
                Text("\(n) / \(total)").font(.system(.title2, design: .serif))
                Spacer()
                Text(fraction.formatted(.percent.precision(.fractionLength(1))))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(color)
            }
            ProgressView(value: fraction).tint(color)
        }.padding(.vertical, 9)
    }
}

struct BookmarksView: View {
    let reader: Reader
    @State private var tone: MarkerTone?
    private var palette: Palette { Palette(night:reader.night) }

    var body: some View {
        List {
            if reader.highlights.isEmpty && reader.bookmarks.isEmpty {
                ContentUnavailableView("Vos favoris",systemImage:"bookmark",
                    description:Text("Touchez le ruban en haut pour garder une page. Pour surligner, maintenez un mot puis glissez jusqu’au dernier."))
            }
            if let undo = reader.markerUndo {
                Button { reader.undoMarker() } label: {
                    HStack { Text(undo.message).foregroundStyle(palette.muted); Spacer(); Text("Annuler").bold() }
                        .font(.subheadline)
                }.task(id:undo.id) {
                    try? await Task.sleep(for:.seconds(5))
                    if !Task.isCancelled && reader.markerUndo?.id == undo.id { reader.markerUndo = nil }
                }
            }
            if !reader.highlights.isEmpty {
                Section {
                    ForEach(reader.highlights.filter { tone == nil || $0.tone == tone }) { mark in
                        Button {
                            if reader.study.masked { reader.toggleMask() }
                            reader.open(mark.first.chapter,at:mark.first)
                        } label: {
                            MarkPreview(reader:reader,mark:mark)
                        }
                        .buttonStyle(.plain)
                        .swipeActions(allowsFullSwipe:false) {
                            Button("Retirer",role:.destructive) { reader.eraseMarker(mark.id) }
                        }
                    }
                } header: {
                    HStack {
                        Text("Surlignages").font(.headline)
                        Spacer()
                        Menu {
                            Picker("Couleur",selection:$tone) {
                                Text("Toutes").tag(nil as MarkerTone?)
                                ForEach(MarkerTone.allCases,id:\.self) { color in
                                    Text(color.name).tag(Optional(color))
                                }
                            }
                        } label: {
                            Label(tone?.name ?? "Toutes",systemImage:"line.3.horizontal.decrease.circle")
                                .font(.subheadline).foregroundStyle(palette.berry)
                        }
                    }.textCase(nil)
                }
                .onChange(of:reader.highlights) { _, marks in
                    if !marks.contains(where: { $0.tone == tone }) { tone = nil }
                }
            }
            if !reader.bookmarks.isEmpty {
                Section {
                    ForEach(reader.bookmarks) { p in
                        if let page = reader.corpus.mushaf.page(of:p) {
                            Button { reader.open(p.chapter,at:p) } label: {
                                HStack(spacing:14) {
                                    Image(systemName:"bookmark.fill").foregroundStyle(palette.berry)
                                    VStack(alignment:.leading,spacing:4) {
                                        Text(reader.corpus.chapters[p.chapter - 1].name).font(.headline)
                                        Text(p.verse == 0 ? "Basmala" : "Verset \(p.verse) · Mot \(p.index + 1)")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text("Page \(page)").font(.subheadline)
                                }.padding(.vertical,6).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .swipeActions {
                                Button("Retirer",role:.destructive) { reader.removeBookmark(p) }
                            }
                        }
                    }
                } header: { Text("Marque-pages").font(.headline).textCase(nil) }
            }
        }
        .navigationTitle("Favoris")
    }
}

private struct MarkPreview: View {
    let reader: Reader
    let mark: PassageMark
    @State private var excerpt = ""

    var body: some View {
        VStack(spacing:5) {
            HStack(spacing:8) {
                Circle().fill(Color(uiColor:mark.tone.ink)).frame(width:12,height:12)
                    .accessibilityLabel(mark.tone.name)
                Text(reader.corpus.chapters[mark.first.chapter-1].name)
                    .font(.subheadline.bold()).lineLimit(1)
                Text(mark.reference).font(.caption).monospacedDigit()
                Spacer(minLength:0)
                if let page = reader.corpus.mushaf.page(of:mark.first) {
                    Text("p. \(page)").font(.caption).foregroundStyle(.secondary)
                }
                Image(systemName:"chevron.right").font(.caption2).foregroundStyle(.secondary)
            }
            Text(excerpt).font(.custom(Typeface.hafs,fixedSize:23)).lineLimit(2)
                .frame(maxWidth:.infinity,alignment:.trailing)
        }
        .padding(.vertical,6).contentShape(Rectangle())
        .task(id:mark.id) { excerpt = mark.excerpt(in:reader.corpus) }
    }
}
