import SwiftUI
import FSRS

extension Reader {
    func reference(_ p: Position) -> String { "\(corpus.chapters[p.chapter-1].name) · \(p.verse)" }
    func label(_ range: Drill) -> String {
        if range.first.key == range.last.key { return reference(range.first) }
        return reference(range.first) + " – " + (range.first.chapter == range.last.chapter
            ? String(range.last.verse) : reference(range.last))
    }
}

struct SessionReport: View {
    let reader: Reader

    var body: some View {
        let log = reader.study.reviews
        List {
            if let report = log.last {
                Section {
                    Text(report.exam ? "Examen terminé" : "Séance terminée")
                        .font(.system(.title2, design: .serif))
                    LabeledContent("Versets complets distincts", value: "\(report.completed.count)")
                    LabeledContent("Signalements", value: "\(report.errors.count)")
                    if !report.exam { LabeledContent("Mots avec indice", value: "\(report.hints.count)") }
                } header: { Text(report.date.formatted(date: .abbreviated, time: .shortened)) }
                if let day = reader.course.today, day.total > 0 {
                    Button { reader.panel = .planning } label: {
                        HStack {
                            Label("Mon planning",systemImage:"calendar")
                            Spacer()
                            Text("\(day.done.count) / \(day.total)").monospacedDigit()
                            Image(systemName:"chevron.right").font(.caption)
                        }
                    }
                }
                if !report.errors.isEmpty {
                    Section("Mots à reprendre") {
                        let byWord = Dictionary(grouping: report.errors, by: \.position)
                        ForEach(byWord.keys.sorted { $0.order < $1.order }) { p in
                            if let items = byWord[p] {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(items.map { $0.kind.title }.joined(separator: " · "))
                                        .font(.caption.bold()).foregroundStyle(Palette(night: reader.night).berry)
                                    HistoryRow(reader: reader, position: p, events: items)
                                }
                            }
                        }
                    }
                }
                let redo = Set(report.errors.map { $0.position.key } + report.hints.keys.map(\.key)
                    + report.grades.filter { $0.value.rawValue <= 2 }.map(\.key)).sorted()
                if !redo.isEmpty {
                    Section("Réciter à nouveau") {
                        ForEach(redo, id: \.self) { key in
                            if let range = reader.drill(from: key, through: key) {
                                Button { reader.launch(range) } label: {
                                    Label(reader.label(range), systemImage: "mic")
                                }
                            }
                        }
                    }
                }
                if !report.grades.isEmpty {
                    Section {
                        ForEach(report.grades.keys.sorted(), id: \.self) { k in
                            VStack(alignment: .leading, spacing: 3) {
                                Picker(reader.reference(.first(k)), selection: Binding(
                                    get: { log.last?.grades[k] ?? .good },
                                    set: { log.adjust(k,$0) }
                                )) {
                                    ForEach(Grade.allCases, id: \.self) { Text($0.label).tag($0) }
                                }
                                if let date = log.cards[k]?.due {
                                    Text("À revoir \(date.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    } header: { Text("Notes de révision") } footer: {
                        Text("Touchez une note pour l’ajuster. La date de révision est recalculée à partir de la même tentative.")
                    }
                }
                if log.saveFailed { Text("Ce bilan n’a pas pu être enregistré.").foregroundStyle(.red) }
            }
        }.navigationTitle("Bilan")
    }
}

// Une réponse au choix. Une fois donnée, la bonne se marque en vert, une erreur en prune, le reste s’efface.
struct AnswerTile<Content: View>: View {
    enum Mark { case open, right, wrong, spare }
    let mark: Mark
    let palette: Palette
    var height: CGFloat = 62
    let action: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        let marked = mark == .right || mark == .wrong
        let tone = mark == .right ? palette.success : palette.berry
        Button(action: action) {
            HStack(spacing: 9) {
                content
                if marked { Image(systemName: mark == .right ? "checkmark" : "xmark").font(.footnote.bold()) }
            }
            .foregroundStyle(marked ? tone : Color(uiColor: palette.ink))
            .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: height)
            .background(marked ? tone.opacity(0.13) : Color.clear, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .lafzyaCard(palette, radius: 13).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(mark != .open).opacity(mark == .spare ? 0.5 : 1)
        .accessibilityValue(!marked ? "" : mark == .right ? "Bonne réponse" : "Votre réponse")
    }
}

// Les mêmes mots, deux suites : retrouver celle du verset demandé.
struct ForkPractice: View {
    let reader: Reader
    let forks: [Continuation]
    @State private var turn = 0
    @State private var found = 0
    @State private var picked: Bool?
    @State private var order = Bool.random() ? [true, false] : [false, true]
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var palette: Palette { Palette(night: reader.night) }

    var body: some View {
        VStack(spacing: 0) {
            ProgressView(value: Double(turn), total: Double(max(1, forks.count)))
                .tint(palette.berry).padding(.horizontal, 16).padding(.top, 6)
                .accessibilityLabel("Question \(min(turn + 1, forks.count)) sur \(forks.count)")
            if forks.indices.contains(turn) { question(forks[turn]) } else { result }
        }
        .foregroundStyle(Color(uiColor: palette.ink)).lafzyaPage(palette)
        .navigationTitle("Trouver la suite")
        .animation(reduced ? nil : .easeOut(duration: 0.14), value: picked)
        .onAppear {
            #if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("-Faux") { picked = false }
            #endif
        }
    }

    private func question(_ fork: Continuation) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 16) {
                    Text(reader.reference(fork.from)).font(.subheadline.weight(.semibold)).foregroundStyle(palette.berry)
                    Text(fork.prefix.map(\.arabic).joined(separator: " "))
                        .font(.custom(Typeface.hafs, fixedSize: 30)).lineSpacing(6)
                        .environment(\.layoutDirection, .rightToLeft)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(fork.at.index == 0 ? "Par quel mot commence le verset suivant ?" : "Quel mot vient ensuite ?")
                        .font(.footnote).foregroundStyle(palette.muted)
                    if picked != nil {
                        Divider()
                        suite(fork.at, fork.answer)
                        suite(fork.other, fork.alternative)
                    }
                }.multilineTextAlignment(.center).padding(18).frame(maxWidth: .infinity).lafzyaCard(palette).padding(16)
            }.id(turn)
            HStack(spacing: 8) {
                ForEach(order, id: \.self) { right in
                    AnswerTile(mark: picked == nil ? .open : right ? .right : picked == right ? .wrong : .spare, palette: palette) {
                        picked = right
                        if right { found += 1 }
                        AccessibilityNotification.Announcement(right ? "Bonne réponse" : "Réponse attendue : \(fork.answer.arabic)").post()
                    } content: {
                        Text((right ? fork.answer : fork.alternative).arabic)
                            .font(.custom(Typeface.hafs, fixedSize: 27)).lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: .infinity)
                    }
                }
            }.padding(.horizontal, 16)
                .sensoryFeedback(trigger: picked) { _, new -> SensoryFeedback? in new.map { $0 ? .success : .error } }
            Button("Réciter ce passage") {
                if let range = reader.drill(from: fork.from.key, through: fork.at.key) { reader.launch(range) }
            }
            .font(.footnote.weight(.medium)).foregroundStyle(palette.berry).frame(minHeight: 44)
            .opacity(picked == nil ? 0 : 1).disabled(picked == nil)
            StudyCommit(title: "Continuer", enabled: picked != nil) { turn += 1; prepare() }
        }
    }

    // La suite de chaque verset, avec son sens : c’est lui qui aide à ne plus les confondre.
    private func suite(_ p: Position, _ word: Word) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(reader.reference(p)).font(.caption).foregroundStyle(palette.muted)
                Text(word.french).font(.subheadline)
            }.multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Text(word.arabic).font(.custom(Typeface.hafs, fixedSize: 24)).lineLimit(1).minimumScaleFactor(0.6)
        }.accessibilityElement(children: .combine)
    }

    private var result: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "checkmark.circle").font(.title2).foregroundStyle(palette.berry)
            Text("\(found) sur \(forks.count) du premier coup").font(.system(.title3, design: .serif).bold())
            Spacer()
            StudyCommit(title: "Recommencer") { turn = 0; found = 0; prepare() }
        }
    }

    private func prepare() {
        picked = nil
        order.shuffle()
    }
}

// Les versets proches du verset ouvert : ce qui change se voit, et l’exercice les départage.
struct SimilarVerses: View {
    let reader: Reader
    let position: Position
    @State private var list: [SimilarVerse]?
    @State private var training = false
    private var palette: Palette { Palette(night: reader.night) }

    var body: some View {
        VStack(spacing: 0) {
            if let list {
                let twins = list.filter(\.identical), close = list.filter { !$0.identical }
                let long = (list.first?.own.verse.words.count ?? 0) > SimilarVerse.limit
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if list.isEmpty {
                            ContentUnavailableView("Aucun verset semblable", systemImage: "arrow.triangle.branch",
                                description: Text("La comparaison porte sur les mots arabes, sans les voyelles."))
                        } else {
                            if !long, let own = list.first?.own {
                                part(own, marked: false).padding(16).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            if !twins.isEmpty { repeated(twins) }
                            ForEach(close) { item in row(item, long: long) }
                            if !close.isEmpty {
                                Text("Les mots qui changent sont soulignés. Touchez un verset pour l’ouvrir dans le Moushaf.")
                                    .font(.footnote).foregroundStyle(palette.muted).padding(.horizontal, 4)
                            }
                        }
                    }.padding(16)
                }
                if list.contains(where: { $0.fork != nil }) {
                    StudyCommit(title: "Trouver la suite") { training = true }
                }
            } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .foregroundStyle(Color(uiColor: palette.ink)).lafzyaPage(palette)
        .navigationTitle("Versets semblables")
        .navigationDestination(isPresented: $training) {
            ForkPractice(reader: reader, forks: (list ?? []).compactMap(\.fork))
        }
        .task(id: position) {
            let corpus = reader.corpus, place = position
            list = await Task.detached {
                var books = [Int: Reading]()
                return (try? corpus.similar(to: place, books: &books)) ?? []
            }.value
            #if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("-Suite") { training = true }
            #endif
        }
    }

    private func row(_ item: SimilarVerse, long: Bool) -> some View {
        Button { reader.open(item.other.position.chapter, at: item.other.position) } label: {
            VStack(alignment: .leading, spacing: 12) {
                if long {
                    part(item.own, marked: true)
                    Divider()
                }
                part(item.other, marked: true)
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading).lafzyaCard(palette).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityHint("Ouvrir dans le Moushaf")
    }

    // Trente répétitions tiennent en une ligne par sourate.
    private func repeated(_ twins: [SimilarVerse]) -> some View {
        let chapters = Dictionary(grouping: twins.map(\.other.position), by: \.chapter)
        return VStack(alignment: .leading, spacing: 6) {
            Text("Répété mot pour mot").font(.subheadline.weight(.semibold))
            ForEach(chapters.keys.sorted(), id: \.self) { n in
                Text("\(reader.corpus.chapters[n - 1].name) · \(chapters[n]!.map { String($0.verse) }.joined(separator: ", "))")
                    .font(.subheadline).foregroundStyle(palette.muted)
            }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).lafzyaCard(palette)
    }

    private func part(_ part: SimilarVerse.Part, marked: Bool) -> some View {
        let words = part.verse.words, range = part.range
        var line = AttributedString(range.lowerBound > 0 ? "… " : "")
        for i in range {
            var word = AttributedString(words[i].arabic)
            if marked && part.changed.contains(i) {
                word.foregroundColor = palette.berry
                word.underlineStyle = .single
            }
            line.append(word)
            line.append(AttributedString(i + 1 < range.upperBound ? " " : range.upperBound < words.count ? " …" : ""))
        }
        return VStack(alignment: .leading, spacing: 7) {
            Text(reader.reference(part.position)).font(.caption.weight(.semibold)).foregroundStyle(palette.berry)
            Text(line).font(.custom(Typeface.hafs, fixedSize: 25)).lineSpacing(4)
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.layoutDirection, .rightToLeft)
                .fixedSize(horizontal: false, vertical: true)
            Text(part.verse.meaning).font(.system(.subheadline, design: .serif)).foregroundStyle(palette.muted)
                .lineLimit(words.count > SimilarVerse.limit ? 3 : nil).multilineTextAlignment(.leading)
        }
    }
}

struct Trend: View {
    let reader: Reader
    let position: Position
    var body: some View {
        let entries = reader.study.reviews.samples(position)
        let palette = Palette(night: reader.night)
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                Text("Séances masquées · de la plus ancienne à la plus récente").font(.caption)
                HStack(spacing: 6) {
                    ForEach(entries.indices, id: \.self) { i in
                        let point = entries[i]
                        let ok = point.value == 0
                        let label = !point.mistakes.isEmpty ? "Erreur" : (point.hint == 2 ? "Dévoilé" : (ok ? "Réussi" : "Indice"))
                        Image(systemName: !point.mistakes.isEmpty ? "xmark.circle.fill" :
                                (point.hint == 2 ? "eye.fill" : (ok ? "checkmark.circle" : "lightbulb.fill")))
                            .foregroundStyle(ok ? palette.accent : palette.berry)
                            .accessibilityLabel(label)
                    }
                }.font(.caption)
            }
        }
    }
}
