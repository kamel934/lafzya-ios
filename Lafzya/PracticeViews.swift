import SwiftUI
import FSRS

private extension Reader {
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

struct ForkExercise: View {
    let reader: Reader
    let start: Position
    let pair: Echo
    @State private var fork: Continuation?
    @State private var chosen: Bool?
    @State private var reverse = Bool.random()
    @State private var loaded = false

    var body: some View {
        List {
            if let fork {
                Section(reader.reference(start)) {
                    Text(fork.prefix).font(.custom(Typeface.hafs, fixedSize: 30))
                        .frame(maxWidth: .infinity, alignment: .trailing).padding(.vertical, 14)
                }
                Section("Quel mot vient ensuite ?") {
                    ForEach([reverse, !reverse], id: \.self) { correct in
                        let word = correct ? fork.answer : fork.alternative
                        Button { chosen = correct } label: {
                            HStack {
                                if chosen != nil {
                                    Image(systemName: correct ? "checkmark.circle.fill" : "arrow.turn.down.right")
                                    Text(reader.reference(correct ? fork.at : fork.other)).font(.caption)
                                }
                                Spacer()
                                Text(word.arabic).font(.custom(Typeface.hafs, fixedSize: 28))
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
                if let chosen {
                    Section(chosen ? "Bonne réponse" : "À retenir") {
                        Text("\(fork.answer.arabic) · \(fork.answer.french)")
                        Text("\(fork.alternative.arabic) · \(fork.alternative.french)")
                        if let range = reader.drill(from: start.key, through: fork.at.key) {
                            Button("Réciter ce passage") { reader.launch(range) }
                        }
                        Button("Réessayer") { self.chosen = nil; reverse.toggle() }
                    }
                }
            } else if loaded {
                Text("Ces passages se ressemblent sans avoir deux suites distinctes après les mots communs.")
                if let a = try? reader.corpus.read(start.chapter), let b = try? reader.corpus.read(pair.chapter) {
                    Section(reader.reference(start)) {
                        Text(a.verse(start.verse).words.map(\.arabic).joined(separator: " "))
                            .font(.custom(Typeface.hafs, fixedSize: 24))
                        Text(a.verse(start.verse).meaning)
                    }
                    Section(reader.reference(.first(Study.key(pair.chapter,pair.verse)))) {
                        Text(b.verse(pair.verse).words.map(\.arabic).joined(separator: " "))
                            .font(.custom(Typeface.hafs, fixedSize: 24))
                        Text(b.verse(pair.verse).meaning)
                    }
                }
                Button("Lire le passage") { reader.open(start.chapter, at: start) }
            } else { ProgressView() }
        }
        .navigationTitle("Trouver la suite")
        .task {
            fork = try? Continuation.make(start, pair: pair, corpus: reader.corpus)
            loaded = true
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
