import SwiftUI
import WidgetKit
struct ExtrasSettings: View {
    @Bindable var learning: Learning
    @Binding var translateWhileReciting: Bool
    @State private var confirm = false
    @State private var result: String?
    var body: some View {
        Section {
            Toggle("Traduction en récitant et à l’écoute", isOn:$translateWhileReciting)
            Picker("Sens des mots", selection: $learning.mode) {
                ForEach(MeaningMode.allCases, id:\.self) { Text($0.rawValue).tag($0) }
            }
        } header: { Text("Traduction") } footer: {
            Text("Le bouton « Fr » de la barre change le même réglage. « Mots à apprendre » masque les expressions déjà maîtrisées : touchez la phrase pour la voir en entier.")
        }
        Section {
            Toggle("Garder les extraits d’erreurs", isOn: $learning.keepAudio)
            Button("Effacer tous les extraits",role:.destructive) { confirm = true }
            if let result { Text(result).font(.footnote) }
        } header: { Text("Réécoute privée") } footer: {
            Text("Pendant la récitation, seuls les extraits associés aux erreurs sont enregistrés sur cet iPhone. Jusqu’à 8 secondes par erreur, AAC mono. Désactiver l’option conserve les extraits précédents. Le micro s’arrête après 30 secondes sans progression reconnue.")
        }
        .confirmationDialog("Effacer les extraits de cet iPhone ?", isPresented:$confirm) {
            Button("Effacer les extraits",role:.destructive) {
                do { try VoiceClips.deleteAll(); result = "Extraits effacés." }
                catch { result = "Suppression impossible. Réessayez." }
            }
        }
    }
}

struct WordCardsHome: View {
    let reader: Reader
    @State private var options = false
    @State private var started = false
    @State private var loaded = false
    @State private var deck = [Position]()
    @State private var round = WordRound()
    @State private var deckTitle = "Mes cartes"
    private struct BrowserSelection: Hashable {
        let title: String
        let cards: [Position]
        var restoring = false
    }
    @State private var browser: BrowserSelection?
    @State private var chapter = 1
    @State private var program = [Position]()
    @State private var known = [Position]()
    @State private var priority = [Position]()
    @State private var sourate = [Position]()
    @State private var occurrences = [Position]()
    @State private var revealed: Position?
    private struct Prompt {
        let exercise: WordExercise
        let chapter: String
        let verse: Verse
    }
    @State private var prompt: Prompt?
    @State private var picked: Position?
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var words: Learning { reader.learning }
    private var palette: Palette { Palette(night:reader.night) }
    private var ink: Color { Color(uiColor:palette.ink) }
    private var colors: [Color] {
        palette.night ? [.cyan,Palette.apricot,Palette.guava,palette.success] :
        [Color(uiColor:UIColor(rgb:0x335C9C)),Color(uiColor:UIColor(rgb:0x925008)),palette.berry,palette.success]
    }

    var body: some View {
        ScrollView {
            TimelineView(.periodic(from:.now,by:20)) { context in
                library(at:context.date)
            }
            saveWarning
        }
        .foregroundStyle(ink).tint(palette.berry).background(palette.canvas)
        .navigationTitle("Vocabulaire")
        .toolbar {
            ToolbarItem(placement:.topBarTrailing) {
                Button { options = true } label: { Image(systemName:"slider.horizontal.3") }
                    .accessibilityLabel("Réglages du vocabulaire")
            }
        }
        .onAppear {
            guard !loaded else { reloadDecks(); return }
            loaded = true
            chapter = reader.position.chapter
            reloadDecks()
            #if DEBUG && targetEnvironment(simulator)
            let initialCards = sourate
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-Categories") {
                options = true
            } else if args.contains("-MotsAcquis") {
                for p in initialCards.prefix(3) { words.setAcquired(true,for:p) }
                browser = BrowserSelection(title:"Déjà acquis",cards:words.acquired,restoring:true)
            } else if args.contains("-Carte") || args.contains("-Recto") {
                open("Al-Masad",positions:reader.vocabulary(for:[111003,111004]))
                if args.contains("-Carte") { revealed = round.current }
            } else if args.contains("-Seconde") || args.contains("-Libre") {
                let demo = Array(initialCards.prefix(3))
                if demo.count == 3 {
                    deckTitle = "Al-Masad"
                    deck = demo
                    round = WordRound(demo,free:true)
                    prepare(.card)
                    started = true
                    if args.contains("-Seconde") {
                        for grade in [Grade.again,.good,.good] { round.answer(grade,learning:words) }
                        prepare(.card)
                        revealed = round.current
                    }
                }
            } else if args.contains("-Sens") || args.contains("-Trou") {
                deckTitle = "An-Naba"
                round = WordRound([Position(chapter:78,verse:10,index:2)],free:true)
                started = true
                prepare(args.contains("-Sens") ? .meaning : .gap)
                if args.contains("-Faux") { picked = prompt?.exercise.choices.first { $0.position != round.current }?.position }
                if args.contains("-Faux") || args.contains("-Trouve") { revealed = round.current }
                if args.contains("-Trouve") { picked = round.current }
            } else if args.contains("-DeckDemo") {
                let demo = Array(program.prefix(7).reversed())
                if demo.count == 7 {
                    words.limit = 10
                    for p in initialCards.prefix(3) {
                        words.grade(p,.easy,now:Date().addingTimeInterval(-86400))
                        words.grade(p,.easy)
                    }
                    words.beginCards(demo,deck:demo)
                    for (i,p) in demo.enumerated() {
                        let offset = i >= 4 ? (i == 4 ? 0 : -120.0) : -Double(3-i)*86400
                        words.grade(p,i >= 4 ? .again : .good,now:Date().addingTimeInterval(offset))
                    }
                }
            } else if args.contains("-Explorer") { explore("Al-Masad",initialCards) }
            #endif
        }
        .onChange(of:chapter) { _,n in sourate = cardsForChapter(n) }
        .onChange(of:words.categories) { _,_ in reloadDecks() }
        .onChange(of:words.acquired) { _,_ in reloadDecks() }
        .navigationDestination(isPresented:$options) { VocabularyOptions(reader:reader) }
        .navigationDestination(item:$browser) { selection in
            DeckBrowser(reader:reader,deck:selection.cards,title:selection.title,restoring:selection.restoring).lafzyaPage(palette)
        }
        .navigationDestination(isPresented:$started) { studyPage }
    }

    @ViewBuilder private var saveWarning: some View {
        if words.saveFailed { Text("Enregistrement impossible sur cet appareil.").font(.footnote).foregroundStyle(.red) }
    }

    private func reloadDecks() {
        let atlas = reader.corpus.mushaf
        program = words.deck(in:atlas,keys:Set(reader.course.keys))
        known = words.deck(in:atlas,keys:reader.study.memorized)
        var used = Set(program.map(words.term))
        priority = program + known.filter { used.insert(words.term($0)).inserted }
        sourate = cardsForChapter(chapter)
    }

    private func cardsForChapter(_ n:Int) -> [Position] {
        let positions = reader.corpus.mushaf.pages.flatMap { row in
            row.compactMap { region -> Position? in
                let p = region.position
                return p.chapter == n && p.verse > 0 ? p : nil
            }
        }
        var seen = Set<Int>()
        occurrences = positions
        return positions.filter { words.available($0) && seen.insert(words.term($0)).inserted }
    }

    private var chapterProgress: some View {
        let coverage = words.chapterCoverage(occurrences)
        return VStack(spacing:6) {
            HStack {
                Text("Mots acquis · \(coverage.known) sur \(coverage.total)")
                    .font(.caption).foregroundStyle(palette.muted)
                Spacer()
                Text("\(coverage.percent) %").font(.caption.bold()).foregroundStyle(palette.berry)
            }
            ProgressView(value:coverage.fraction).tint(palette.berry).accessibilityHidden(true)
        }.padding(.horizontal,13).padding(.bottom,12)
            .accessibilityElement(children:.combine)
            .accessibilityHint("Un mot acquis compte à chaque apparition dans cette sourate.")
    }

    private var freeMenu: some View {
        let difficult = words.difficult
        let chapterName = reader.corpus.chapters[chapter-1].name
        return Menu {
            Section("Sans modifier les révisions") {
                Button { train("Mots difficiles",difficult) } label: {
                    Label("Mots difficiles · \(difficult.count)",systemImage:"flame")
                }.disabled(difficult.isEmpty)
                Button { train(chapterName,sourate) } label: {
                    Label(chapterName,systemImage:"book")
                }.disabled(sourate.isEmpty)
                if !program.isEmpty {
                    Button { train("Programme",program) } label: { Label("Programme",systemImage:"calendar") }
                }
                if !known.isEmpty {
                    Button { train("Mes acquis",known) } label: { Label("Mes acquis",systemImage:"checkmark.seal") }
                }
            }
        } label: {
            HStack(spacing:10) {
                Image(systemName:"infinity").foregroundStyle(palette.berry)
                Text("Entraînement libre").font(.subheadline.weight(.semibold))
                Spacer(minLength:2)
                if !difficult.isEmpty {
                    Label("\(difficult.count)",systemImage:"flame.fill")
                        .font(.caption.bold()).foregroundStyle(palette.berry)
                        .accessibilityLabel("\(difficult.count) mots difficiles")
                }
                Image(systemName:"chevron.down").font(.caption.weight(.bold)).foregroundStyle(palette.muted)
            }.padding(.horizontal,13).frame(minHeight:46).lafzyaCard(palette,radius:14)
        }.buttonStyle(.plain)
    }

    private func library(at now:Date) -> some View {
        let daily = words.dailyDeck(priority,fallback:sourate)
        let count = words.counts(daily,now:now)
        let ch = reader.corpus.chapters[chapter-1]
        return VStack(alignment:.leading,spacing:13) {
            if daily.isEmpty {
                Button { options = true } label: {
                    Label("Aucune carte disponible · Choisir les catégories",systemImage:"slider.horizontal.3")
                        .font(.footnote.weight(.medium)).frame(maxWidth:.infinity,minHeight:52)
                        .lafzyaCard(palette,radius:14)
                }
            } else {
                Button {
                    if count.ready + count.learning > 0 { open("Aujourd’hui",positions:daily) }
                    else { explore("Toutes mes cartes",daily) }
                } label: {
                    HStack(spacing:12) {
                        Image(systemName:count.ready > 0 ? "play.fill" : count.learning > 0 ? "timer" : "checkmark")
                            .font(.system(size:13,weight:.bold)).frame(width:34,height:34)
                            .foregroundStyle(Palette.mulberry).background(Palette.apricot,in:Circle())
                        VStack(alignment:.leading,spacing:3) {
                            Text(count.ready > 0 ? "Étudier maintenant" : count.learning > 0 ? "Reprendre" : "À jour")
                                .font(.subheadline.weight(.semibold))
                            Text(priority.isEmpty ? "Sourate en cours · \(ch.name)" : words.studiedToday == 1 ? "Aujourd’hui · 1 carte étudiée" : "Aujourd’hui · \(words.studiedToday) cartes étudiées")
                                .font(.caption).foregroundStyle(Color.white.opacity(0.82))
                        }
                        Spacer(minLength:0)
                        Text("\(count.ready)").font(.system(.title3,design:.rounded).bold()).monospacedDigit()
                            .accessibilityLabel("\(count.ready) cartes disponibles")
                    }.foregroundStyle(.white).padding(.horizontal,15).padding(.vertical,12).background(Evening())
                }.buttonStyle(.plain)
            }
            VStack(spacing:0) {
                HStack(spacing:0) {
                    Text("Paquets").font(.subheadline.weight(.semibold))
                    Spacer(minLength:0)
                    numberLabels
                    Color.clear.frame(width:44,height:1)
                }.padding(.leading,12).frame(minHeight:33)
                Divider()
                if !words.chosen.isEmpty { pack("Choisis par vous",positions:words.chosen,now:now) }
                if !program.isEmpty { pack("Programme",positions:program,now:now) }
                if !known.isEmpty { pack("Mes acquis",positions:known,now:now) }
                if !words.due.isEmpty { pack("À revoir",positions:words.due,now:now) }
                pack(ch.name,positions:sourate,now:now)
                HStack {
                    Label("Sourate",systemImage:"books.vertical").font(.caption.weight(.medium)).foregroundStyle(palette.muted)
                    Spacer()
                    ChapterMenu(reader:reader,chapter:$chapter).labelsHidden().font(.footnote.weight(.medium))
                }.padding(.horizontal,12).frame(minHeight:44)
                chapterProgress
            }.lafzyaCard(palette,radius:16)
            freeMenu
            if !words.acquired.isEmpty { AcquiredLink(reader:reader) }
            HStack {
                Text("Prochaines révisions").font(.subheadline.weight(.semibold))
                Spacer()
                Text("7 jours").font(.caption).foregroundStyle(palette.muted)
            }.padding(.top,3)
            if words.forecast(now:now).contains(where:{ $0 > 0 }) {
                forecast(now)
            } else {
                Label("Aucune révision prévue sur sept jours.",systemImage:"calendar")
                    .font(.footnote).foregroundStyle(palette.muted)
                    .frame(maxWidth:.infinity,alignment:.leading).padding(14).lafzyaCard(palette,radius:14)
            }
            Button { if daily.isEmpty { options = true } else { explore("Toutes mes cartes",daily) } } label: {
                HStack(spacing:9) {
                    Image(systemName:"rectangle.stack").foregroundStyle(palette.berry)
                    Text("Explorer les cartes").font(.subheadline.weight(.medium))
                    Spacer()
                    Text("\(daily.count)").font(.footnote).foregroundStyle(palette.muted)
                    Image(systemName:"chevron.right").font(.caption2.weight(.bold)).foregroundStyle(palette.muted)
                }.padding(.horizontal,13).frame(minHeight:46).lafzyaCard(palette,radius:14)
            }.buttonStyle(.plain)
            Text("\(words.knownCount) mots acquis  ·  \(Int(words.coverage*100)) % des occurrences du Coran")
                .font(.caption).foregroundStyle(palette.muted).frame(maxWidth:.infinity)
        }.padding(.horizontal,16).padding(.bottom,14)
    }

    @ViewBuilder private var numberLabels:some View {
        ForEach(0..<3,id:\.self) { i in
            Text(["Nouv.","En cours","À revoir"][i]).font(.system(size:11,weight:.medium))
                .foregroundStyle(colors[i]).lineLimit(1).minimumScaleFactor(0.8).frame(width:46)
        }
    }

    private func pack(_ title:String,positions:[Position],now:Date) -> some View {
        let counts = words.counts(positions,now:now)
        let numbers = [counts.fresh,counts.learning,counts.review]
        return VStack(spacing:0) {
            HStack(spacing:0) {
                Button {
                    if positions.isEmpty { options = true }
                    else if counts.ready + counts.learning > 0 { open(title,positions:positions) }
                    else { explore(title,positions) }
                } label: {
                    HStack(spacing:0) {
                        VStack(alignment:.leading,spacing:3) {
                            Text(title).font(.footnote.weight(.semibold)).lineLimit(2)
                            Text(positions.count == 1 ? "1 carte" : "\(positions.count) cartes").font(.caption2).foregroundStyle(palette.muted)
                        }
                        Spacer(minLength:0)
                        ForEach(0..<3,id:\.self) { i in
                            Text("\(numbers[i])").font(.subheadline.weight(.semibold)).monospacedDigit()
                                .foregroundStyle(numbers[i] == 0 ? palette.muted.opacity(0.58) : colors[i])
                                .frame(width:46).accessibilityLabel("\(numbers[i]) \(["nouvelles","en cours","à revoir"][i])")
                        }
                    }.frame(minHeight:51).contentShape(Rectangle())
                }.accessibilityHint("Étudier le paquet")
                Button { if positions.isEmpty { options = true } else { explore(title,positions) } } label: {
                    Image(systemName:"list.bullet").font(.footnote.weight(.medium)).foregroundStyle(palette.muted)
                        .frame(width:44,height:48).contentShape(Rectangle())
                }.accessibilityLabel("Parcourir \(title)")
            }.buttonStyle(.plain)
            Divider()
        }.padding(.leading,12)
    }

    private func forecast(_ now:Date) -> some View {
        let amounts = words.forecast(now:now)
        let peak = max(1,amounts.max() ?? 1)
        return HStack(alignment:.bottom,spacing:4) {
            ForEach(0..<7,id:\.self) { i in
                let d = Calendar.current.date(byAdding:.day,value:i,to:now) ?? now
                let day = i == 0 ? "Auj." : String(Curriculum.names[Calendar.current.component(.weekday,from:d)-1].prefix(3))
                VStack(spacing:5) {
                    Text("\(amounts[i])").font(.caption.monospacedDigit().weight(.medium))
                    Capsule().fill(amounts[i] > 0 ? palette.berry : palette.rule)
                        .frame(width:15,height:3+CGFloat(amounts[i])*23/CGFloat(peak))
                    Text(day).font(.caption2).foregroundStyle(i == 0 ? palette.berry : palette.muted)
                }.frame(maxWidth:.infinity)
                    .accessibilityElement(children:.combine).accessibilityLabel("\(day), \(amounts[i]) révisions")
            }
        }.padding(.vertical,12).padding(.horizontal,8).lafzyaCard(palette,radius:14)
    }

    private func explore(_ title:String,_ positions:[Position]) {
        browser = BrowserSelection(title:title,cards:positions)
    }

    private func open(_ title:String,positions:[Position]) {
        guard !positions.isEmpty else { return }
        deckTitle = title
        let selected = Set(positions.map(words.term))
        words.beginDeck(positions)
        let queue = words.session.filter { selected.contains(words.term($0)) }
        let now = Date()
        let ready = queue.filter { (words.nextDate($0) ?? .distantPast) <= now }
        round = WordRound(ready.isEmpty ? queue.sorted { (words.nextDate($0) ?? now) < (words.nextDate($1) ?? now) } : ready)
        prepare()
        started = true
    }

    private func train(_ title:String,_ positions:[Position]) {
        guard !positions.isEmpty else { return }
        let draw = Array(words.balanced(positions,shuffle:true).prefix(10))
        guard !draw.isEmpty else { started = false; return }
        deckTitle = title
        deck = positions
        round = WordRound(draw,free:true)
        prepare()
        started = true
    }

    // La carte se prépare une seule fois : l’écran est redessiné chaque seconde.
    private func prepare(_ kind:WordExercise.Kind? = nil) {
        revealed = nil
        picked = nil
        prompt = nil
        guard let p = round.current, let book = try? reader.corpus.read(p.chapter), book.contains(p) else { return }
        let turn = kind?.rawValue ?? (!words.varied ? 0 : round.free ? round.turn : words.answers(p))
        var random = SystemRandomNumberGenerator()
        let exercise = WordExercise.make(p,turn:turn,corpus:reader.corpus,learning:words,roots:reader.roots,using:&random)
        prompt = Prompt(exercise:exercise,chapter:book.chapter.name,verse:book.verse(p.verse))
    }

    private func settle(_ grade:Grade) {
        round.answer(grade,learning:words)
        prepare()
    }

    private var studyPage: some View {
        VStack(spacing:0) {
            ProgressView(value:Double(round.progress),total:Double(max(1,round.total)))
                .tint(palette.berry).padding(.horizontal,16).padding(.top,6)
            TimelineView(.periodic(from:.now,by:1)) { context in
                content(at:context.date)
            }
            saveWarning
        }
        .foregroundStyle(ink).lafzyaPage(palette)
        .toolbar {
            ToolbarItem(placement:.principal) {
                VStack(spacing:2) {
                    Text(round.retrying && round.current != nil ? "Deuxième chance" : deckTitle)
                        .font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text("\(round.free ? "Libre · " : "")\(round.progress) / \(round.total) cartes")
                        .font(.caption).foregroundStyle(palette.muted)
                }
            }
            ToolbarItem(placement:.topBarTrailing) {
                Button { round.undo(learning:words); prepare() } label: {
                    Image(systemName:"arrow.uturn.backward")
                }.disabled(!round.canUndo).accessibilityLabel("Annuler la dernière réponse")
            }
        }
    }

    @ViewBuilder private func content(at now:Date) -> some View {
        if let position = round.current, !round.free, !round.retrying,
           let date = words.nextDate(position), date > now {
            Spacer()
            Label("Prochaine carte",systemImage:"timer").font(.subheadline)
            Text(date,style:.timer).font(.title3.monospacedDigit()).padding(10)
            Spacer()
            StudyCommit(title:"Retour aux paquets") { started = false }
        } else if let prompt, let position = round.current, prompt.exercise.position == position {
            let verse = prompt.verse, word = verse.words[position.index]
            let shown = revealed == position
            let missing = prompt.exercise.kind == .gap && !shown
            ScrollView {
                VStack(spacing:16) {
                    HStack {
                        Text("\(prompt.chapter) · \(position.verse)" + (words.isChosen(position) ? " · choisi par vous" : ""))
                        Spacer()
                        Text(words.frequency(position) == 1 ? "1 occurrence" : "\(words.frequency(position)) occurrences")
                    }.font(.caption).foregroundStyle(palette.muted)
                    if let category = words.category(position) {
                        Text(category.label).font(.caption.weight(.medium))
                            .foregroundStyle(palette.berry).padding(.horizontal,10).padding(.vertical,4)
                            .background(palette.berry.opacity(0.08),in:Capsule())
                    }
                    if !missing {
                        Text(word.arabic).font(.custom(Typeface.hafs,fixedSize:43))
                            .lineLimit(1).minimumScaleFactor(0.65)
                    }
                    if shown || missing {
                        Text(missing ? word.heading : word.french)
                            .font(.system(.title3,design:.serif).weight(.semibold)).foregroundStyle(palette.berry)
                    }
                    if !shown {
                        Text(missing ? "Quel mot manque dans ce verset ?" : "Quel est le sens de ce mot ?")
                            .font(.footnote).foregroundStyle(palette.muted)
                    }
                    Divider()
                    contextLine(verse,position.index,missing:missing)
                    if shown {
                        Text(verse.meaning).font(.subheadline).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
                            .foregroundStyle(palette.muted)
                    }
                }.multilineTextAlignment(.center).padding(18)
                    .frame(maxWidth:.infinity,minHeight:prompt.exercise.kind == .card ? 244 : 0).lafzyaCard(palette)
                    .padding(16).contentShape(Rectangle())
                    .onTapGesture { if !shown && prompt.exercise.kind == .card { revealed = position } }
                    .animation(reduced ? nil : .easeOut(duration:0.14),value:shown)
            }.id(position)
            if prompt.exercise.kind == .card {
                acquiredButton
                if !shown {
                    StudyCommit(title:"Afficher la réponse") { revealed = position }
                } else if round.free || round.retrying {
                    Text("Sans effet sur les révisions").font(.caption).foregroundStyle(palette.muted)
                    HStack(spacing:10) {
                        practiceButton(round.retrying ? "À retravailler" : "À reprendre",grade:.again)
                        practiceButton("Trouvé",grade:.good)
                    }.padding(14)
                } else {
                    HStack(spacing:6) {
                        ForEach(Grade.allCases,id:\.self) { grade in
                            rating(grade,position,now)
                        }
                    }.padding(.horizontal,13).padding(.bottom,12)
                }
            } else {
                choices(prompt.exercise,shown:shown)
                HStack {
                    acquiredButton
                    Spacer(minLength:0)
                    if !shown {
                        Button("Je ne sais pas") { reply(nil,to:prompt.exercise) }
                            .font(.footnote.weight(.medium)).foregroundStyle(palette.muted)
                            .padding(.horizontal,16).frame(minHeight:44)
                    } else {
                        Text(outcome(position,now)).font(.footnote).foregroundStyle(palette.muted).padding(.horizontal,16)
                    }
                }
                StudyCommit(title:"Continuer",enabled:shown) { settle(picked == position ? .good : .again) }
            }
        } else {
            Spacer()
            VStack(spacing:12) {
                Image(systemName:"checkmark.circle").font(.title2).foregroundStyle(palette.berry)
                Text("Séance terminée").font(.system(.title3,design:.serif).bold())
                VStack(spacing:10) {
                    if round.skipped > 0 { resultRow("Déjà acquis",round.skipped) }
                    if round.firstTry > 0 || round.skipped == 0 { resultRow("Du premier coup",round.firstTry) }
                    if round.secondTry + round.missed > 0 {
                        resultRow("À la deuxième chance",round.secondTry)
                        resultRow("À retravailler",round.missed)
                    }
                }.padding(14).lafzyaCard(palette,radius:14)
                if round.free {
                    Text("Les réponses libres ne modifient pas les notes.").font(.footnote).foregroundStyle(palette.muted)
                    Button("Nouvelle série") { train(deckTitle,deck) }.font(.subheadline.bold()).frame(minHeight:44)
                } else if round.secondTry + round.missed > 0 {
                    Text("Seule la première réponse compte pour la prochaine révision.")
                        .font(.footnote).foregroundStyle(palette.muted).multilineTextAlignment(.center)
                } else if let date = words.forecast().dropFirst().firstIndex(where:{ $0 > 0 }) {
                    Text(date == 1 ? "Révisions prévues demain" : "Révisions dans \(date) jours")
                        .font(.footnote).foregroundStyle(palette.muted)
                }
            }.padding(.horizontal,20)
            Spacer()
            StudyCommit(title:"Retour aux paquets") { started = false }
        }
    }

    private var acquiredButton: some View {
        Button {
            round.markAcquired(learning:words)
            prepare()
        } label: {
            Label("Déjà acquis",systemImage:"checkmark.seal")
                .font(.footnote.weight(.medium)).foregroundStyle(palette.berry)
                .padding(.horizontal,16).frame(minHeight:44).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityHint("Retirer cette carte des séances de tous les paquets")
    }

    // Une réponse choisie se note seule : « Correct » quand elle est bonne, « À revoir » sinon.
    private func reply(_ choice:Position?,to exercise:WordExercise) {
        guard revealed == nil else { return }
        picked = choice
        revealed = exercise.position
        let answer = exercise.choices.first { $0.position == exercise.position }
        AccessibilityNotification.Announcement(choice == exercise.position ? "Bonne réponse"
            : "Réponse attendue : \(exercise.kind == .gap ? answer?.arabic ?? "" : answer?.french ?? "")").post()
    }

    private func outcome(_ position:Position,_ now:Date) -> String {
        if round.free || round.retrying { return "Sans effet sur les révisions" }
        let next = words.preview(position,picked == position ? .good : .again,now:now)
        return "À revoir dans " + delay(next.timeIntervalSince(now))
    }

    private func choices(_ exercise:WordExercise,shown:Bool) -> some View {
        let gap = exercise.kind == .gap
        let columns = Array(repeating:GridItem(.flexible(),spacing:8),count:gap ? 2 : 1)
        return LazyVGrid(columns:columns,spacing:8) {
            ForEach(exercise.choices) { choice in choiceButton(choice,exercise,shown:shown) }
        }
        .padding(.horizontal,16)
        .environment(\.layoutDirection,gap ? .rightToLeft : .leftToRight)
        .animation(reduced ? nil : .easeOut(duration:0.14),value:shown)
        .sensoryFeedback(trigger:revealed) { _,new -> SensoryFeedback? in
            guard let new else { return nil }
            return picked == new ? .success : .error
        }
    }

    private func choiceButton(_ choice:WordExercise.Choice,_ exercise:WordExercise,shown:Bool) -> some View {
        let gap = exercise.kind == .gap
        let right = choice.position == exercise.position, wrong = !right && picked == choice.position
        return AnswerTile(mark:!shown ? .open : right ? .right : wrong ? .wrong : .spare,palette:palette,height:gap ? 62 : 46) {
            reply(choice.position,to:exercise)
        } content: {
            if gap {
                VStack(spacing:0) {
                    Text(choice.arabic).font(.custom(Typeface.hafs,fixedSize:27)).lineLimit(1).minimumScaleFactor(0.6)
                    if shown && wrong { Text(choice.french).font(.caption).lineLimit(1).minimumScaleFactor(0.7) }
                }.frame(maxWidth:.infinity)
            } else {
                Text(choice.french).font(.subheadline.weight(.medium)).lineLimit(2).minimumScaleFactor(0.8)
                    .multilineTextAlignment(.leading).frame(maxWidth:.infinity,alignment:.leading)
                if shown && wrong { Text(choice.arabic).font(.custom(Typeface.hafs,fixedSize:21)).lineLimit(1) }
            }
        }
    }

    private func resultRow(_ label:String,_ count:Int) -> some View {
        HStack {
            Text(label).font(.subheadline)
            Spacer()
            Text("\(count)").font(.subheadline.bold()).foregroundStyle(palette.berry)
        }
    }

    private func practiceButton(_ label:String,grade:Grade) -> some View {
        Button { settle(grade) } label: {
            Text(label).font(.subheadline.weight(.semibold))
                .frame(maxWidth:.infinity,minHeight:48)
                .foregroundStyle(grade == .again ? palette.berry : Color.white)
                .background(grade == .again ? palette.berry.opacity(0.10) : Palette.mulberry,
                            in:RoundedRectangle(cornerRadius:13))
        }.buttonStyle(.plain)
    }

    private func contextLine(_ verse:Verse,_ i:Int,missing:Bool = false) -> some View {
        let part = WordExercise.window(verse.words.count,around:i)
        let line = part.reduce(Text(part.lowerBound > 0 ? "… " : "")) { line,j in
            let word = missing && j == i ? "ـــــــ" : verse.words[j].arabic
            return line + Text(word + " ").foregroundColor(j == i ? palette.berry : ink)
        }
        return (line + Text(part.upperBound < verse.words.count ? "…" : ""))
            .font(.custom(Typeface.hafs,fixedSize:26)).lineSpacing(3).environment(\.layoutDirection,.rightToLeft)
            .fixedSize(horizontal:false,vertical:true)
            .accessibilityLabel(part.map { missing && $0 == i ? "mot manquant" : verse.words[$0].arabic }.joined(separator:" "))
    }

    private func rating(_ grade:Grade,_ position:Position,_ now:Date) -> some View {
        let delayText = delay(words.preview(position,grade,now:now).timeIntervalSince(now))
        let tone = [palette.berry,colors[1],colors[0],colors[3]][grade.rawValue-1]
        return Button { settle(grade) } label: {
            VStack(spacing:4) {
                Text(grade == .again ? "À revoir" : grade.label).font(.footnote.weight(.semibold))
                Text(delayText).font(.caption.monospacedDigit())
            }.foregroundStyle(tone).lineLimit(1).minimumScaleFactor(0.75)
                .frame(maxWidth:.infinity,minHeight:54)
                .background(tone.opacity(0.10),in:RoundedRectangle(cornerRadius:13))
        }.buttonStyle(.plain)
    }

    private func delay(_ seconds:Double) -> String {
        if seconds < 3600 { return "\(max(1,Int((seconds/60).rounded()))) min" }
        if seconds < 86400 { return "\(Int((seconds/3600).rounded())) h" }
        return "\(Int((seconds/86400).rounded())) j"
    }
}

private struct VocabularyOptions: View {
    let reader: Reader
    private var words: Learning { reader.learning }
    private var palette: Palette { Palette(night:reader.night) }

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                HStack {
                    Text("Mots à apprendre").font(.subheadline.bold())
                    Spacer()
                    Button("Tout choisir") { words.selectCategories(Learning.Category.all) }
                        .font(.footnote.weight(.medium))
                        .disabled(words.categories == Learning.Category.all)
                }
                VStack(spacing:0) {
                    ForEach(Learning.Category.allCases,id:\.self) { kind in
                        if kind != .verb { Divider() }
                        categoryRow(kind)
                    }
                }.padding(.horizontal,14).lafzyaCard(palette,radius:16)
                Text("Une catégorie décochée est mise en pause. Vos cartes et leurs dates de révision sont conservées.")
                    .font(.footnote).foregroundStyle(palette.muted)
                VStack(alignment:.leading,spacing:8) {
                    Stepper(value:Binding(get:{ words.limit },set:{ words.limit = $0 }),in:1...30) {
                        Text(words.limit == 1 ? "1 nouveauté par jour" : "\(words.limit) nouveautés par jour")
                            .font(.subheadline.weight(.semibold))
                    }
                    Text("Limite commune à tous les paquets. Les révisions passent en premier.")
                        .font(.footnote).foregroundStyle(palette.muted)
                }.padding(14).lafzyaCard(palette,radius:16)
                VStack(alignment:.leading,spacing:8) {
                    Toggle("Varier les exercices",isOn:Binding(get:{ words.varied },set:{ words.varied = $0 }))
                        .font(.subheadline.weight(.semibold))
                    Text("Après la première carte, un mot revient en alternance : son sens à choisir parmi quatre, le mot à retrouver dans son verset, puis la carte simple. Désactivé, vous gardez toujours la carte simple.")
                        .font(.footnote).foregroundStyle(palette.muted)
                }.padding(14).lafzyaCard(palette,radius:16)
                if !words.acquired.isEmpty {
                    AcquiredLink(reader:reader)
                }
            }.padding(16)
        }.tint(palette.berry).lafzyaPage(palette)
            .navigationTitle("Réglages du vocabulaire").navigationBarTitleDisplayMode(.inline)
    }

    private func categoryRow(_ kind: Learning.Category) -> some View {
        let checked = words.categories.contains(kind)
        return Button {
            var selection = words.categories
            if checked { selection.remove(kind) } else { selection.insert(kind) }
            words.selectCategories(selection)
        } label: {
            HStack(spacing:12) {
                Image(systemName:checked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size:19)).foregroundStyle(checked ? palette.berry : palette.muted)
                Text(kind.plural).font(.subheadline.weight(checked ? .medium : .regular))
                    .foregroundStyle(Color(uiColor:palette.ink))
                Spacer()
            }.frame(minHeight:45).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .disabled(checked && words.categories.count == 1)
            .accessibilityValue(checked ? "Sélectionné" : "Désélectionné")
    }
}

private struct AcquiredLink: View {
    let reader: Reader
    var body: some View {
        let palette = Palette(night:reader.night)
        let cards = reader.learning.acquired
        NavigationLink {
            DeckBrowser(reader:reader,deck:cards,title:"Déjà acquis",restoring:true).lafzyaPage(palette)
        } label: {
            HStack(spacing:9) {
                Image(systemName:"checkmark.seal").foregroundStyle(palette.berry)
                Text("Déjà acquis").font(.subheadline.weight(.medium))
                Spacer()
                Text("\(cards.count)").font(.footnote).foregroundStyle(palette.muted)
                Image(systemName:"chevron.right").font(.caption2.weight(.bold)).foregroundStyle(palette.muted)
            }.padding(.horizontal,13).frame(minHeight:46).lafzyaCard(palette,radius:14)
        }.buttonStyle(.plain)
    }
}

private struct DeckBrowser:View {
    let reader:Reader
    let deck:[Position]
    let title:String
    var restoring = false
    @State private var filter:Learning.Phase?
    @State private var query = ""
    @State private var sort = 0
    @State private var rows = [Entry]()
    @State private var loading = true
    private var palette:Palette { Palette(night:reader.night) }
    private var words:Learning { reader.learning }

    private struct Entry:Identifiable {
        let p:Position
        let arabic:String
        let french:String
        let count:Int
        let due:Date?
        let phase:Learning.Phase
        var id:Position { p }
    }

    private var visible:[Entry] {
        let q = query.trimmingCharacters(in:.whitespacesAndNewlines)
        let results = rows.filter { item in
            (!restoring || words.isAcquired(item.p)) &&
            (filter == nil || item.phase == filter) &&
            (q.isEmpty || item.arabic.localizedStandardContains(q) || item.french.localizedStandardContains(q))
        }
        if sort == 1 { return results.sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) } }
        if sort == 2 { return results.sorted { $0.p.order < $1.p.order } }
        if sort == 3 { return results.sorted { $0.count > $1.count } }
        return results
    }

    var body:some View {
        VStack(spacing:0) {
            if restoring {
                Text("Réintégrez un mot pour reprendre son apprentissage avec ses anciennes notes.")
                    .font(.footnote).foregroundStyle(palette.muted).padding(.horizontal,16).padding(.vertical,10)
            } else {
                HStack {
                    Menu {
                        Button("Toutes") { filter = nil }
                        ForEach(Learning.Phase.allCases,id:\.self) { phase in
                            Button(phase.rawValue) { filter = phase }
                        }
                    } label: { Label(filter?.rawValue ?? "Toutes",systemImage:"line.3.horizontal.decrease") }
                    Spacer()
                    Picker("Trier",selection:$sort) {
                        Text("Équilibré").tag(0)
                        Text("Fréquence").tag(3)
                        Text("Échéance").tag(1)
                        Text("Ordre du Coran").tag(2)
                    }.pickerStyle(.menu)
                }.font(.footnote.weight(.medium)).padding(.horizontal,16).frame(minHeight:43)
            }
            let items = visible
            if items.isEmpty {
                if loading { ProgressView().frame(maxHeight:.infinity) }
                else { ContentUnavailableView("Aucune carte",systemImage:"rectangle.stack",description:Text("Essayez une autre catégorie ou un autre mot.")) }
            } else {
                List(items) { item in
                    HStack(spacing:12) {
                        VStack(alignment:.leading,spacing:4) {
                            Text(item.french).font(.subheadline.weight(.medium))
                            Text("\(reader.corpus.chapters[item.p.chapter-1].name) · \(item.p.verse) · \(item.count) \(item.count == 1 ? "occurrence" : "occurrences")").font(.caption2).foregroundStyle(palette.muted)
                            HStack(spacing:5) {
                                if let kind = words.category(item.p) { Text(kind.label) }
                                if !restoring {
                                    Text("·")
                                    Text(item.phase.rawValue)
                                    if let due = item.due { Text(due,style:.relative) }
                                }
                            }.font(.caption2).foregroundStyle(palette.berry)
                        }
                        Spacer(minLength:0)
                        Text(item.arabic).font(.custom(Typeface.hafs,fixedSize:25))
                        if restoring {
                            Button { words.setAcquired(false,for:item.p) } label: {
                                Image(systemName:"arrow.uturn.backward.circle")
                                    .font(.title3).frame(width:44,height:44)
                            }.buttonStyle(.borderless).accessibilityLabel("Réintégrer " + item.arabic)
                        }
                    }.padding(.vertical,3)
                }.listStyle(.plain).scrollDismissesKeyboard(.immediately)
            }
        }.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .searchable(text:$query,prompt:"Arabe ou français")
            .task(id:deck) { await load() }
    }

    @MainActor private func load() async {
        var list = [Position:Entry]()
        var current:Reading?
        for p in deck.sorted(by:{ $0.order < $1.order }) {
            if current?.chapter.id != p.chapter {
                await Task.yield()
                guard !Task.isCancelled else { return }
                current = try? reader.corpus.read(p.chapter)
            }
            guard let book = current, book.contains(p) else { continue }
            let word = book.verse(p.verse).words[p.index]
            list[p] = Entry(p:p,arabic:word.arabic,french:word.french,count:words.frequency(p),due:words.nextDate(p),phase:words.phase(p))
        }
        let order = restoring ? deck : words.balanced(deck)
        rows = order.compactMap { list[$0] }
        loading = false
    }
}

struct CalendarSection: View {
    let learning: Learning
    @State private var offset = 0
    var body: some View {
        let cal = Calendar.current
        let now = Date()
        let date = cal.date(byAdding:.month,value:offset,to:now) ?? now
        let first = cal.dateInterval(of:.month,for:date)?.start ?? date
        let padding = (cal.component(.weekday,from:first)+5)%7
        let count = cal.range(of:.day,in:.month,for:first)?.count ?? 30
        VStack(spacing:12) {
            HStack {
                Label("\(learning.streak()) j de suite", systemImage:"flame.fill").font(.headline)
                Spacer()
                Button { offset -= 1 } label: { Image(systemName:"chevron.left").frame(width:32,height:44) }.accessibilityLabel("Mois précédent")
                Text(date.formatted(.dateTime.month(.abbreviated).year())).font(.caption.bold())
                Button { offset += 1 } label: { Image(systemName:"chevron.right").frame(width:32,height:44) }
                    .disabled(offset == 0).accessibilityLabel("Mois suivant")
            }.buttonStyle(.borderless)
            LazyVGrid(columns:Array(repeating:GridItem(.flexible()),count:7),spacing:5) {
                ForEach(["L","Ma","Me","J","V","S","D"],id:\.self) { Text($0).font(.caption2.bold()) }
                ForEach(0..<(count+padding),id:\.self) { i in
                    if i < padding { Color.clear.frame(height:26) }
                    else if let d = cal.date(byAdding:.day,value:i-padding,to:first) {
                        let ok = learning.active(d)
                        Text(String(i-padding+1)).font(.caption.monospacedDigit())
                            .frame(width:27,height:27).background(ok ? Palette.apricot : Color.clear,in:Circle())
                            .foregroundStyle(ok ? Palette.mulberry : Color.secondary)
                            .overlay { if cal.isDateInToday(d) { Circle().stroke(Palette.guava,lineWidth:1) } }
                            .accessibilityLabel(d.formatted(date:.long,time:.omitted) + (ok ? ", actif" : ""))
                    }
                }
            }
            Text("Un jour compte dès une minute de lecture active ou un verset complet au micro.").font(.caption).foregroundStyle(.secondary)
        }.padding(.vertical,5)
    }
}

enum WidgetSync {
    static func send(_ reader: Reader) {
        let group = "group.fr.lafzya.lecture"
        guard FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) != nil,
              let db = UserDefaults(suiteName:group) else { return }
        reader.refreshCourse()
        let due = reader.course.revision.count
        let values = ["due":due, "verses":reader.study.totals.today.completed,
                      "page":reader.homePage, "streak":reader.learning.streak()]
        let same = (db.object(forKey:"published") as? Date).map { Calendar.current.isDateInToday($0) } ?? false
        if same && values.allSatisfy({ db.integer(forKey:$0.key) == $0.value }) { return }
        for (k,v) in values { db.set(v,forKey:k) }
        db.set(Date(),forKey:"published")
        WidgetCenter.shared.reloadTimelines(ofKind:"LafzyaToday")
    }
}
