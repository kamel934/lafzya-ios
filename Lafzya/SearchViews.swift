import SwiftUI

struct LexicalResults: View {
    let reader: Reader
    let query: String
    // Rien ne porte exactement ce qui est tapé : l’écran peut alors proposer des sourates au nom voisin.
    @Binding var unknown: Bool
    @State private var limit = 12
    @State private var answer = SearchAnswer()
    @State private var loading = true
    @State private var failed = false

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            if loading && empty {
                ProgressView().frame(maxWidth: .infinity)
            } else if failed {
                Text("Index de recherche indisponible.").foregroundStyle(.secondary)
            } else if empty {
                Text("Aucun passage trouvé. Essayez un seul mot, en français ou en arabe.").foregroundStyle(.secondary)
            } else {
                if let note = answer.note { Text(note).font(.footnote).foregroundStyle(.secondary) }
                if !answer.words.hits.isEmpty {
                    section(answer.spoken ? "Mots qui se prononcent ainsi" : "Dans les mots", answer.words)
                }
                if !answer.verses.hits.isEmpty { section("Dans les versets", answer.verses) }
                if max(answer.words.count, answer.verses.count) > limit {
                    Button("Afficher la suite") { limit += 24 }.padding(.vertical, 10)
                }
            }
        }
        .padding(.vertical, 10)
        .onChange(of: query) { _,_ in limit = 12 }
        .task(id: "\(query)/\(limit)") {
            loading = true
            failed = false
            do {
                try await Task.sleep(for: .milliseconds(180))
                let result = try await reader.index.search(query, limit: limit)
                try Task.checkCancellation()
                answer = result
                unknown = result.note != nil || empty
            } catch {
                if Task.isCancelled { return }
                failed = true
            }
            loading = false
        }
    }

    private var empty: Bool { answer.words.hits.isEmpty && answer.verses.hits.isEmpty }

    // Le français du verset, avec les mots trouvés en gras.
    private func meaning(_ text: String, _ palette: Palette) -> Text {
        var result = Text(""), start = text.startIndex
        for range in Spelling.marks(answer.found, in: text) {
            result = result + Text(text[start..<range.lowerBound])
            result = result + Text(text[range]).bold().foregroundStyle(palette.accent)
            start = range.upperBound
        }
        return result + Text(text[start...])
    }

    private func section(_ title: String, _ part: SearchAnswer.Part) -> some View {
        let palette = Palette(night: reader.night)
        return Section {
            ForEach(part.hits) { row in
                let p = row.position
                Button {
                    reader.study.mask(false, at: p)
                    reader.open(p.chapter, at: p, focusWord:!row.arabic.isEmpty)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("\(reader.corpus.chapters[p.chapter-1].name) · \(p.chapter):\(p.verse)")
                            Spacer()
                            if !row.arabic.isEmpty { Text("Mot \(p.index+1)") }
                            Image(systemName: "arrow.up.right")
                        }.font(.caption.bold()).foregroundStyle(palette.berry)
                        if !row.arabic.isEmpty {
                            HStack {
                                Text(row.gloss).font(.system(.headline, design: .serif))
                                Spacer()
                                Text(row.arabic).font(.custom(Typeface.hafs, fixedSize: 28))
                            }.foregroundStyle(palette.accent)
                        }
                        Text(row.passage).font(.custom(Typeface.hafs, fixedSize: 23)).multilineTextAlignment(.trailing)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        meaning(row.meaning, palette).font(.system(.subheadline, design: .serif)).lineSpacing(3)
                    }.padding(.vertical, 6).contentShape(Rectangle())
                }.buttonStyle(.plain)
                Divider()
            }
        } header: {
            Text("\(title)  ·  \(part.count)").font(.subheadline.bold()).foregroundStyle(palette.muted)
                .accessibilityLabel("\(title), \(part.count) \(part.count > 1 ? "résultats" : "résultat")")
        }
    }
}
