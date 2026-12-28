import SwiftUI

struct TafsirView: View {
    let reader: Reader
    @AppStorage("tafsir.edition") private var edition: TafsirEdition = .french
    private var palette: Palette { Palette(night: reader.night) }

    var body: some View {
        let p = reader.position
        let request = TafsirRequest(chapter:p.chapter,verse:max(1,p.verse),edition:edition)
        VStack(spacing: 0) {
            HStack {
                Menu {
                    Picker("Commentaire",selection:$edition) {
                        ForEach(TafsirEdition.allCases) { item in Text(item.title).tag(item) }
                    }
                } label: {
                    HStack(spacing:6) {
                        Text(edition.title).font(.subheadline.bold())
                        Image(systemName:"chevron.down").font(.caption.bold())
                    }.frame(minHeight:44)
                }
                Spacer()
                step(1)
                step(-1)
            }.padding(.horizontal,18)
            Divider()
            CommentaryBody(request:request, meaning:reader.reading.verse(request.verse).meaning,
                           similar:reader.corpus.echoes(of:p).count, palette:palette).id(request)
        }
        .background(palette.paper)
        .navigationTitle("\(reader.reading.chapter.name) · \(request.verse)")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func step(_ delta:Int) -> some View {
        Button {
            if let p = reader.adjacentVerse(delta) {
                // La navigation entre sourates doit conserver le volet ouvert.
                reader.selectInPanel(p)
            }
        } label: {
            Image(systemName:delta > 0 ? "chevron.left" : "chevron.right")
                .frame(width:44,height:44).contentShape(Rectangle())
        }
        .disabled(reader.adjacentVerse(delta) == nil)
        .accessibilityLabel(delta > 0 ? "Verset suivant" : "Verset précédent")
    }
}

private struct CommentaryBody: View {
    let request: TafsirRequest
    let meaning: String
    let similar: Int
    let palette: Palette
    @State private var content: Commentary?
    @State private var failed = false
    @State private var attempt = 0
    @State private var entire = false

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                VStack(alignment:.leading,spacing:8) {
                    Text("Verset \(request.verse) · Muhammad Hamidullah")
                        .font(.caption.weight(.semibold)).foregroundStyle(palette.berry)
                    Text(meaning).font(.system(.callout,design:.serif)).lineSpacing(4)
                }
                .padding(12).frame(maxWidth:.infinity,alignment:.leading)
                .background(palette.panel,in:RoundedRectangle(cornerRadius:16))
                if similar > 0 {
                    NavigationLink(value:Panel.similar) {
                        HStack(spacing:8) {
                            Label("Versets semblables",systemImage:"arrow.triangle.branch")
                            Spacer(minLength:0)
                            Text("\(similar)").monospacedDigit().foregroundStyle(palette.muted)
                            Image(systemName:"chevron.right").font(.caption.bold()).foregroundStyle(palette.muted)
                        }.font(.subheadline.weight(.medium)).padding(.horizontal,12).frame(minHeight:46)
                            .background(palette.panel,in:RoundedRectangle(cornerRadius:16)).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                if let content {
                    VStack(alignment:.leading,spacing:4) {
                        Text("Tafsir · \(entire ? content.range : content.own?.range ?? content.range)").font(.system(.headline,design:.serif))
                        if request.edition == .saadiFrench {
                            Text("Kutub · Traduction initiale par IA, à vérifier").font(.caption).foregroundStyle(palette.muted)
                        } else if request.edition.isArabic {
                            Text("Quran.com · " + request.edition.title).font(.caption).foregroundStyle(palette.muted)
                        }
                    }
                    let arabic = request.edition.isArabic
                    let whole = entire || content.own == nil
                    Text(verbatim:whole ? content.text : content.own?.text ?? content.text)
                        .font(arabic ? .system(.title3) : .system(.callout,design:.serif))
                        .lineSpacing(arabic ? 7 : 3)
                        .frame(maxWidth:.infinity,alignment:.leading)
                        .environment(\.layoutDirection,arabic ? .rightToLeft : .leftToRight)
                        .textSelection(.enabled)
                    if content.own != nil {
                        Button { entire.toggle() } label: {
                            HStack(spacing:8) {
                                Text(entire ? "Revenir au verset \(request.verse)" : "Lire tout le passage")
                                Spacer(minLength:0)
                                if !entire { Text(content.range).foregroundStyle(palette.muted) }
                                Image(systemName:entire ? "chevron.up" : "chevron.down").font(.caption.bold()).foregroundStyle(palette.muted)
                            }.font(.subheadline.weight(.medium)).padding(.horizontal,12).frame(minHeight:46)
                                .background(palette.panel,in:RoundedRectangle(cornerRadius:16)).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    if let introduction = content.introduction {
                        Divider()
                        DisclosureGroup("Introduction à la sourate") {
                            Text(verbatim:introduction)
                                .font(.system(.callout,design:.serif))
                                .lineSpacing(3).textSelection(.enabled)
                                .frame(maxWidth:.infinity,alignment:.leading).padding(.top,10)
                        }
                    }
                } else if failed {
                    Text(request.hasBundledEdition
                         ? "Le commentaire de ce verset est illisible. Vérifiez l’installation de Lafzya."
                         : "Ce commentaire est indisponible. Vérifiez la connexion ou choisissez une autre édition.")
                        .foregroundStyle(palette.muted)
                    Button("Réessayer") { failed = false; attempt += 1 }.buttonStyle(.bordered)
                } else {
                    ProgressView("Chargement du tafsir…").frame(maxWidth:.infinity)
                }
            }.foregroundStyle(Color(uiColor:palette.ink)).padding(20)
        }
        .task(id:attempt) {
            do {
                let item = try await request.load()
                if !Task.isCancelled { content = item }
            } catch { if !Task.isCancelled { failed = true } }
        }
    }
}
