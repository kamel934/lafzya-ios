import SwiftUI

struct Elsewhere: View {
    let reader: Reader

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Text(reader.word.arabic).font(.custom(Typeface.hafs, fixedSize: 36))
                Text(reader.word.french).font(.system(.title3, design: .serif))
                Text("Ici · \(reader.reading.chapter.name) \(reader.position.verse)")
                    .font(.caption).foregroundStyle(.secondary)
                Text(reader.verse.meaning).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                LexicalResults(reader: reader, query: reader.word.arabic, concordance: true)
            }.padding()
        }.navigationTitle("Ce mot ailleurs")
    }
}

struct LexicalResults: View {
    let reader: Reader
    let query: String
    var concordance = false
    @State private var variants = false
    @State private var limit = 12
    @State private var first: [SearchHit] = []
    @State private var second: [SearchHit] = []
    @State private var loading = true
    @State private var failed = false

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            if concordance {
                Picker("Forme", selection: $variants) {
                    Text("À l’identique").tag(false)
                    Text("Variantes").tag(true)
                }.pickerStyle(.segmented)
                if variants {
                    Text("Autres graphies après retrait des signes et des voyelles. Le sens et la racine peuvent différer.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if loading && first.isEmpty && second.isEmpty {
                ProgressView().frame(maxWidth: .infinity)
            } else if failed {
                Text("Index de recherche indisponible.").foregroundStyle(.secondary)
            } else if first.isEmpty && second.isEmpty {
                Text(concordance ? "Aucune autre occurrence pour cette forme." : "Aucun passage trouvé.")
                    .foregroundStyle(.secondary)
            } else {
                if !first.isEmpty {
                    section(concordance ? "Autres passages" : "Dans les mots", first)
                }
                if !second.isEmpty { section("Dans les versets", second) }
                if max(first.count, second.count) > limit {
                    Button("Afficher la suite") { limit += 24 }.padding(.vertical, 10)
                }
            }
        }
        .padding(.vertical, 10)
        .onChange(of: query) { _,_ in limit = 12 }
        .onChange(of: variants) { _,_ in limit = 12 }
        .task(id: "\(query)/\(variants)/\(limit)") {
            let path = reader.corpus.mushaf.pdf.deletingLastPathComponent().appendingPathComponent("recherche.sqlite")
            let text = query, matching = concordance, count = limit + 2, variant = variants
            let here = reader.position
            loading = true
            failed = false
            if limit == 12 { first = []; second = [] }
            do {
                if !matching { try await Task.sleep(for: .milliseconds(220)) }
                let results = try await Task.detached(priority: .userInitiated) {
                    let scope: LocalSearch.Scope = matching ? (variant ? .variants : .identical) : .word
                    let a = try LocalSearch.find(text, in: path, scope: scope, limit: count)
                    let b = matching ? [] : try LocalSearch.find(text, in: path, scope: .translation, limit: count)
                    return (a,b)
                }.value
                try Task.checkCancellation()
                first = results.0.filter { !matching || $0.position != here }
                second = results.1
            } catch {
                if Task.isCancelled { return }
                failed = true
            }
            loading = false
        }
    }

    private func section(_ title: String, _ hits: [SearchHit]) -> some View {
        let palette = Palette(night: reader.night)
        return Section {
            ForEach(hits.prefix(limit)) { row in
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
                        Text(row.passage).font(.custom(Typeface.hafs, fixedSize: 23))
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        Text(row.meaning).font(.system(.subheadline, design: .serif)).lineSpacing(3)
                    }.padding(.vertical, 6).contentShape(Rectangle())
                }.buttonStyle(.plain)
                Divider()
            }
        } header: {
            Text(title).font(.subheadline.bold()).foregroundStyle(palette.muted)
        }
    }
}
