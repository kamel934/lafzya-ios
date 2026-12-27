import SwiftUI

struct PanelView: View {
    @Bindable var reader: Reader
    let panel: Panel
    private var palette: Palette { Palette(night: reader.night) }

    var body: some View {
        screen(panel)
            .scrollContentBackground(.hidden)
            .lafzyaPage(palette)
    }

    @ViewBuilder private func screen(_ route: Panel) -> some View {
        switch route {
        case .home: HomeView(reader: reader)
        case .tafsir: TafsirView(reader:reader)
        case .chapters, .search:
            PassagePicker(reader: reader, startSearching: route == .search)
                .navigationTitle("Parcourir")
        case .options: options.navigationTitle("Réglages")
        case .program: CourseView(reader:reader)
        case .planning: CoursePlanner(reader:reader)
        case .quiz: QuizView(reader:reader)
        case .report: SessionReport(reader: reader)
        case .emptyReport:
            ContentUnavailableView("Aucun mot reconnu", systemImage: "mic.slash",
                description: Text("La séance n’a pas été évaluée.")).navigationTitle("Bilan")
        case .history: WordHistory(reader:reader)
        case .vocabulary: WordCardsHome(reader: reader)
        case .readingLog: ReadingLogView(reader: reader)
        case .similar: SimilarVerses(reader: reader, position: reader.position)
        case .bookmarks: BookmarksView(reader: reader)
        case .reminder: ReminderView(reader: reader)
        case .backup: BackupView(reader: reader)
        }
    }

    private var options: some View {
        Form {
            Section {
                LafzyaSignature(light: reader.night)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .listRowBackground(Color.clear)
            }
            Section("Lecture et apparence") {
                NavigationLink { appearance.navigationTitle("Lecture et apparence") } label: {
                    Label("Moushaf, tajwid et affichage", systemImage: "book")
                }
            }
            Section {
                NavigationLink(value: Panel.reminder) { ReminderRow() }
                NavigationLink(value: Panel.backup) { Label("Sauvegarde", systemImage: "externaldrive") }
            }
            StudySettings(reader: reader, study: reader.study)
            Section {
                Button {
                    reader.wantsGuide = true
                    reader.panel = nil
                } label: {
                    Label("Guide de démarrage", systemImage: "questionmark.circle")
                }
            }
        }
    }

    private var appearance: some View {
        Form {
            Section("Moushaf") {
                Picker("Édition · Hafs", selection: Binding(get: { reader.edition }, set: { reader.setEdition($0) })) {
                    ForEach(Edition.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Toggle("Tajwid en couleurs", isOn: $reader.tajwid)
            }
            Section {
                Toggle("Lecture de nuit", isOn: $reader.night)
            }
            Section {
                DisclosureGroup("Légende du tajwid") {
                    ForEach(Highlight.allCases, id: \.self) { item in
                        if item != .heavy || reader.edition == .madani1441 {
                            HStack(spacing: 14) {
                                Circle().fill(Color(uiColor: item.color(night: reader.night))).frame(width: 13, height: 13)
                                Text(item.rawValue).font(.subheadline)
                            }
                        }
                    }
                }
            } footer: {
                Text(reader.edition == .madani1441
                    ? "Le bleu pétrole indique le tafkhim sur la page 1441H. Le mot agrandi utilise des annotations distinctes, sans repère de tafkhim."
                    : "Cette édition ne signale pas le tafkhim. La calligraphie change légèrement avec le tajwid, les lignes restent en place.")
            }
            Section("Gestes") {
                Label("Touchez le micro pour réciter. Maintenez-le pour écouter, passer un test ou traduire en direct.", systemImage: "mic.fill")
                Label("« Traduire en direct » suit un imam, une radio ou une vidéo : le français s’allume mot à mot. Votre lecture vous attend à sa place.", systemImage: "captions.bubble")
                Label("« Moushaf papier », dans Options, reconnaît la page d’un Moushaf de Médine. Montrez un mot du doigt pour ouvrir sa fiche.", systemImage: "text.viewfinder")
                Label("En récitant, le taux est vert à 100 % et passe au rouge dès 96 %. Touchez-le pour ouvrir l’historique.", systemImage: "percent")
                Label("Touchez « Fr » pour afficher ou retirer la traduction. Glissez dessus pour changer de verset.", systemImage: "character.bubble")
                Label("Hors récitation, touchez la flèche au bout de la traduction pour lire toute la page en français.", systemImage: "text.alignleft")
                Label("Touchez l’œil pour cacher les versets. Le micro révèle le passage au fil de votre voix.", systemImage: "eye.slash")
                Label("« Voir un mot » dévoile le prochain mot. « Voir un verset » dévoile la suite jusqu’à la fin du verset.", systemImage: "text.magnifyingglass")
                Label("Maintenez le doigt sur un mot pour lire son sens dans le verset. Touchez ensuite le mot orange pour ouvrir sa fiche : sa racine, les autres mots de cette racine et tous ses passages.", systemImage: "hand.tap")
                Label("Dans le tafsir, « Versets semblables » montre ce qui change d’un passage à l’autre et vous entraîne à ne plus les confondre.", systemImage: "arrow.triangle.branch")
                Label("Pour surligner, maintenez un mot, glissez jusqu’au dernier puis validez. Vous pouvez aussi passer par Options.", systemImage: "highlighter")
                Label("Options ouvre le tafsir, les erreurs, les progrès, le programme, le vocabulaire et les réglages.", systemImage: "square.grid.2x2")
                Label("Touchez le nom de la sourate pour choisir une page, une sourate ou un verset. Vos marque-pages et surlignages y sont aussi.", systemImage: "bookmark")
                Label("Glissez la page vers la droite pour avancer, puis relâchez ou revenez en arrière. Pincez pour zoomer.", systemImage: "book")
                Label("Touchez la page pour passer en plein écran. Touchez-la à nouveau pour retrouver la barre.", systemImage: "arrow.up.left.and.arrow.down.right")
                Label("Avec le sens « À la demande » dans Réglages, touchez la traduction pour vérifier votre réponse.", systemImage: "checkmark.circle")
            }
            Section("À propos de Lafzya") {
                Text("Lecture Hafs. Texte, annotations de tajwid et gloses françaises issus de la Quranic Universal Library. Police du Complexe du roi Fahd.")
                Link("Traduction mot à mot · QUL", destination: URL(string: "https://qul.tarteel.ai/resources/translation/french-wbw-translation")!)
                Link("Morphologie · QuranMorph",destination:URL(string:"https://sina.birzeit.edu/quran/")!)
                Text("Diyam Akra, Tymaa Hammouda et Mustafa Jarrar, QuranMorph: Morphologically Annotated Quranic Corpus, SinaLab, université de Birzeit, 2025. Lafzya regroupe les catégories et les lemmes et les aligne sur le Moushaf.")
                Link("Licence CC BY 4.0",destination:URL(string:"https://creativecommons.org/licenses/by/4.0/")!)
                Link("Racines · Quranic Arabic Corpus",destination:URL(string:"http://corpus.quran.com")!)
                Text("Kais Dukes, Quranic Arabic Corpus, morphologie, version 0.4, © 2011, licence publique générale GNU. Il s’appuie sur le texte arabe vérifié du projet Tanzil, © 2008-2009 Tanzil.info, licence CC BY-ND 3.0.")
                Link("Texte de référence · Tanzil",destination:URL(string:"http://tanzil.info")!)
                Text("Les sens courts donnés dans la liste d’une racine sont rédigés pour Lafzya. Ils restent à faire relire.")
                Text("Les sens mot à mot aident à apprendre le vocabulaire. Le français du verset suit Muhammad Hamidullah, via Quran.com, sans les notes. Le surlignage est une aide automatique et peut désigner une expression ou être approximatif.")
                Text("* Trois gloses de travail à vérifier complètent les entrées absentes en 2:181, 8:6 et 13:37.")
            }.font(.subheadline)
        }
    }

}

struct PassagePicker: View {
    let reader: Reader
    let startSearching: Bool
    @State private var query = ""
    @FocusState private var searching: Bool
    @State private var unknown = false
    @State private var tab = 0
    @AppStorage("passage.descending") private var descending = false
    @AppStorage("passage.recited") private var recited = false
    private var palette: Palette { Palette(night: reader.night) }
    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass").foregroundStyle(palette.muted)
                TextField("Mot, sens, sourate, page ou 71:15", text: $query)
                    .focused($searching).autocorrectionDisabled().textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .onSubmit {
                        if let p = reader.passage(term) { reader.open(p.chapter, at: p) }
                    }
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .accessibilityLabel("Effacer")
                }
            }
            .font(.subheadline)
            .padding(.horizontal, 12).frame(minHeight: 40)
            .background(palette.muted.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, 16).padding(.vertical, 8)
            if !term.isEmpty {
                results
            } else {
                if !searching { recents }
                tabs
                switch tab {
                case 1: sections
                case 2: BookmarksView(reader: reader)
                default: catalog
                }
            }
        }
        .foregroundStyle(Color(uiColor: palette.ink))
        .scrollDismissesKeyboard(.immediately)
        .onAppear {
            searching = startSearching
            #if DEBUG && targetEnvironment(simulator)
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-Recherche"), i + 1 < args.count { query = args[i + 1] }
            #endif
        }
        .onChange(of: term) { unknown = false }
        // L’index se prépare dès que le clavier s’ouvre.
        .task(id: searching) { if searching { try? await reader.index.prepare() } }
    }

    private var recents: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Reprendre").font(.system(.title3, design: .rounded).weight(.bold))
                .padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 9) {
                    ForEach(reader.recent) { p in
                        let here = p == reader.position
                        let name = reader.corpus.chapters[p.chapter - 1].name
                        let page = reader.corpus.mushaf.page(of: p) ?? 1
                        Button { reader.open(p.chapter, at: p) } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 5) {
                                    Text(name).font(.subheadline.weight(.semibold)).lineLimit(1)
                                    Spacer(minLength: 0)
                                    Image(systemName: "arrow.up.right").font(.caption.weight(.bold))
                                        .foregroundStyle(here ? Palette.apricot : palette.muted)
                                }
                                Text(p.verse > 0 ? "\(p.chapter):\(p.verse)  ·  Page \(page)" : "Basmala  ·  Page \(page)")
                                    .font(.caption).foregroundStyle(here ? Palette.apricot : palette.muted)
                            }
                            .frame(width: 128, alignment: .leading)
                            .padding(12)
                            .foregroundStyle(here ? Color.white : palette.accent)
                            .background(here ? Palette.mulberry : palette.panel,
                                        in: RoundedRectangle(cornerRadius: 15))
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Reprendre au mot \(p.index + 1)")
                    }
                }.padding(.horizontal, 16)
            }
        }.padding(.top, 6).padding(.bottom, 10)
    }

    private var tabs: some View {
        let labels = ["Sourates", "Juz et hizb", "Favoris"]
        return HStack(spacing: 0) {
            ForEach(labels.indices, id: \.self) { i in
                Button {
                    searching = false
                    tab = i
                } label: {
                    Text(labels[i]).font(.subheadline.weight(tab == i ? .bold : .medium))
                        .foregroundStyle(tab == i ? palette.accent : palette.muted)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .overlay(alignment: .bottom) {
                            Capsule().fill(tab == i ? palette.berry : Color.clear).frame(height: 2)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(tab == i ? .isSelected : [])
            }
        }
        .overlay(alignment: .bottom) { Divider() }
        .padding(.horizontal, 16)
    }

    private var catalog: some View {
        let chapters = reader.corpus.chapterList(descending: descending)
        return VStack(spacing: 0) {
            HStack {
                Button { descending.toggle() } label: {
                    Label(descending ? "Décroissant" : "Croissant",
                          systemImage: descending ? "arrow.down" : "arrow.up")
                }
                Spacer()
                Menu {
                    Picker("Progression", selection: $recited) {
                        Text("Mémorisation").tag(false)
                        Text("Récitation").tag(true)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(recited ? "Récitation" : "Mémorisation")
                        Image(systemName: "chevron.down").font(.caption2)
                    }
                }
            }
            .font(.caption.weight(.semibold)).foregroundStyle(palette.muted)
            .padding(.horizontal, 20).frame(minHeight: 42)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(chapters) { item in
                            chapterRow(item).id(item.id)
                        }
                    }.padding(.horizontal, 12)
                }
                .onAppear {
                    proxy.scrollTo(reader.position.chapter, anchor: UnitPoint(x: 0.5, y: 0.22))
                }
                .onChange(of: descending) { _, _ in proxy.scrollTo(chapters.first?.id ?? 1, anchor: .top) }
            }
        }
    }

    private func chapterRow(_ item: Chapter) -> some View {
        let selected = item.id == reader.position.chapter
        let done = recited ? (1...item.count).filter {
            reader.study.totals.unique.contains(Study.key(item.id, $0))
        }.count : reader.study.count(item)
        let fraction = CGFloat(done) / CGFloat(item.count)
        return Button { reader.open(item.id) } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle().stroke(palette.muted.opacity(0.14), lineWidth: 2.5)
                    Circle().trim(from: 0, to: fraction)
                        .stroke(palette.berry, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text(String(item.id)).font(.system(size: 14, weight: .semibold, design: .serif))
                }
                .frame(width: 37, height: 37)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.name).font(.subheadline.weight(.semibold))
                    Text("\(item.title)  ·  \(item.count) versets")
                        .font(.caption).foregroundStyle(palette.muted).lineLimit(2)
                }
                Spacer(minLength: 0)
                Text(item.arabic).font(.custom(Typeface.hafs, fixedSize: 24))
                    .foregroundStyle(palette.accent).lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .frame(minHeight: 65)
            .background(selected ? palette.selection.opacity(0.66) : Color.clear, in: RoundedRectangle(cornerRadius: 15))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(recited ? "\(done) versets récités" : "\(done) versets mémorisés")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu {
            Text(recited ? "\(done) sur \(item.count) récités" : "\(done) sur \(item.count) mémorisés")
            Button("Ouvrir au début") { reader.open(item.id) }
            Button("Choisir un verset") { query = "\(item.id):"; searching = true }
        }
    }

    private var sections: some View {
        ScrollViewReader { proxy in
            List {
                ForEach(1...30, id: \.self) { n in
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Juz \(n)").font(.headline)
                        HStack(spacing: 10) {
                            hizb(n * 2 - 1)
                            hizb(n * 2)
                        }
                    }
                    .id(n).padding(.vertical, 4)
                }
            }
            .listStyle(.plain)
            .onAppear { proxy.scrollTo(reader.section.juz, anchor: .top) }
        }
    }

    @ViewBuilder private func hizb(_ n: Int) -> some View {
        if let p = reader.corpus.partitions.startOfHizb(n), let page = reader.corpus.mushaf.page(of: p) {
            Button { reader.open(p.chapter, at: p) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Hizb \(n)  ·  p. \(page)").font(.subheadline.weight(.semibold))
                    Text("\(reader.corpus.chapters[p.chapter - 1].name) \(p.verse)")
                        .font(.caption).foregroundStyle(palette.muted)
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(reader.section.hizb == n ? palette.selection : palette.muted.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 12))
            }.buttonStyle(.plain)
        }
    }

    private var results: some View {
        let places = reader.corpus.landings(term, at: reader.position)
        let list = reader.corpus.chapters.filter { $0.matches(term) }
        let words = !term.contains { $0.isNumber }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(places.list) { place in
                    result(place.title) { reader.open(place.position.chapter, at: place.position) }
                }
                if let hint = places.hint {
                    Text(hint).font(.subheadline).foregroundStyle(palette.muted).padding()
                } else if places.list.isEmpty && list.isEmpty && !words {
                    Text("Tapez une référence comme 71:15 ou Nuh 15, ou une page de 1 à \(reader.corpus.mushaf.pages.count).")
                        .font(.subheadline).foregroundStyle(palette.muted).padding()
                }
                ForEach(list.isEmpty && words && unknown ? reader.corpus.closeChapters(term) : list) { item in chapterRow(item) }
                if words { LexicalResults(reader: reader, query: term, unknown: $unknown) }
            }.padding(.horizontal, 12)
        }
    }

    private func result(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(label, systemImage: "arrow.up.right").font(.body.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .padding(.horizontal, 12).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
