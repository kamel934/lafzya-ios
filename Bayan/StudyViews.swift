import SwiftUI

struct DockAction: View {
    let title: String
    let symbol: String
    var compact = false

    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: compact ? 16 : 18, weight: .medium))
                .frame(height: 21)
                .foregroundStyle(symbol == "eye.slash" ? Color(uiColor: UIColor(rgb: 0xFF9482)) : Palette.apricot)
            Text(title)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.white).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 48)
        .contentShape(Rectangle())
    }
}

struct HintBar: View {
    let reader: Reader
    let status: String?

    var body: some View {
        let study = reader.study
        HStack(spacing: 2) {
            if let p = study.prompt {
                Button { reader.disclose(.meaning) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(p.chapter):\(p.verse) · Mot \(p.index + 1)")
                            .font(.system(size: 11, weight: .medium)).lineLimit(1).foregroundStyle(Palette.apricot)
                        if study.frenchHint && reader.reading.contains(p) {
                            Text(reader.reading.verse(p.verse).words[p.index].french)
                        } else {
                            Text(status ?? "Indice français")
                        }
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.white).fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .accessibilityHint("Afficher ou masquer le sens français")
                revealButton("Mot", .word, "Dévoiler le prochain mot")
                revealButton("Verset", .verse, "Dévoiler jusqu’à la fin du prochain verset masqué")
            } else {
                Text(status ?? "Fin du Coran").foregroundStyle(Color.white).frame(maxWidth: .infinity)
            }
        }
        .buttonStyle(.plain)
        .padding(.leading, 8)
    }

    private func revealButton(_ label: String, _ choice: Reveal, _ hint: String) -> some View {
        Button { reader.disclose(choice) } label: {
            DockAction(title: label, symbol: choice == .word ? "chevron.left" : "chevron.left.2", compact: true)
                .frame(width: 46)
        }.accessibilityLabel(hint)
    }
}

struct StudySettings: View {
    @Bindable var reader: Reader
    @Bindable var study: Study

    var body: some View {
        ExtrasSettings(learning: reader.learning)
        Section {
            Toggle("Erreurs et oublis", isOn: $study.checks)
            if study.checks {
                Picker("Sur erreur confirmée", selection: $study.feedback) {
                    ForEach(Feedback.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                DisclosureGroup("Contrôles avancés") {
                    Toggle("Voyelles, chadda et allongements", isOn: $study.vowels)
                    Text("Ces détections sont expérimentales. Elles restent hors du calcul des révisions.")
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
                Text("FSRS 6 vise 90 % de rétention. Les indices et les erreurs confirmées rapprochent la prochaine révision. Vous pouvez ajuster chaque note dans le bilan.").font(.footnote)
            }
        } header: { Text("Révisions") }
    }
}

struct KnownChapters: View {
    let reader: Reader
    @State private var query = ""
    @State private var selected: Chapter?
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
                        Button { selected = c } label: {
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
        .sheet(item: $selected) { chapter in
            NavigationStack {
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
                                    selected = nil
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
                .toolbar { Button { selected = nil } label: { Image(systemName:"xmark") }.accessibilityLabel("Fermer") }
                .scrollContentBackground(.hidden).background(palette.canvas)
            }.lafzyaSheet(palette)
            .tint(palette.accent)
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

    var body: some View {
        List {
            if reader.bookmarks.isEmpty {
                ContentUnavailableView("Aucun marque-page", systemImage: "bookmark",
                    description: Text("Touchez le ruban en haut de la page pour retrouver ce passage."))
            }
            ForEach(reader.bookmarks) { p in
                if let page = reader.corpus.mushaf.page(of: p) {
                    Button { reader.open(p.chapter, at: p) } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "bookmark.fill").foregroundStyle(Palette(night: reader.night).berry)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(reader.corpus.chapters[p.chapter - 1].name).font(.headline)
                                Text(p.verse == 0 ? "Basmala" : "Verset \(p.verse) · Mot \(p.index + 1)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("Page \(page)").font(.subheadline)
                        }.padding(.vertical, 6).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .swipeActions {
                        Button("Retirer", role: .destructive) { reader.removeBookmark(p) }
                    }
                }
            }
        }
        .navigationTitle("Mes marque-pages")
    }
}
