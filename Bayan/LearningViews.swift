import SwiftUI
import WidgetKit
struct ExtrasSettings: View {
    @Bindable var learning: Learning
    @State private var confirm = false
    @State private var result: String?
    var body: some View {
        Section {
            Picker("Sens des mots", selection: $learning.mode) {
                ForEach(MeaningMode.allCases, id:\.self) { Text($0.rawValue).tag($0) }
            }
        } footer: {
            Text("« Mots à apprendre » masque les expressions déjà maîtrisées. Touchez le bandeau pour afficher le verset complet.")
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
    @State private var answer = false
    @State private var options = false
    @State private var started = false
    @State private var deck = [Position]()
    @State private var selected = Set<Int>()
    @State private var deckTitle = "Mes cartes"
    @State private var browser = false
    @State private var chapter = 1
    @State private var filter = Learning.Phase.fresh
    private var queue:[Position] { words.session.filter { selected.contains(words.term($0)) } }
    private var words: Learning { reader.learning }
    private var palette: Palette { Palette(night:reader.night) }

    var body: some View {
        ScrollView {
            VStack(spacing:18) {
                HStack {
                    Text("Mon vocabulaire").font(.system(.title,design:.serif).bold())
                    Spacer()
                    Button { options.toggle() } label: {
                        Image(systemName:"slider.horizontal.3").frame(width:44,height:44)
                    }.accessibilityLabel("Rythme des cartes")
                }
                if options {
                    Stepper("\(words.limit) nouveaux mots par jour",value:Binding(get:{ words.limit },set:{ words.limit = $0; prepare() }),in:1...30)
                    Text("Les révisions arrivent en premier, puis les mots fréquents de tes acquis et de ton programme.").font(.footnote)
                }
                if started {
                HStack {
                    Button { started = false; answer = false } label: { Label("Paquets",systemImage:"chevron.left") }
                    Spacer()
                    Text("\(queue.count) restantes").font(.subheadline)
                    Spacer()
                    Button { words.undo(); answer = false } label: {
                        Label("Annuler",systemImage:"arrow.uturn.backward").font(.caption.bold()).frame(minHeight:44)
                    }.disabled(!words.canUndo)
                }
                if words.saveFailed { Text("Enregistrement impossible sur cet appareil.").foregroundStyle(.red) }
                TimelineView(.periodic(from:.now,by:1)) { context in
                    content(at:context.date)
                }
                } else { library }
            }.padding(.horizontal,18).padding(.bottom,18)
        }
        .onAppear {
            if !started { chapter = reader.position.chapter }
            #if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("-Carte") {
                open("Séance du jour",positions:reader.vocabulary(for:[111003,111004]))
                answer = true
            }
            #endif
        }
        .sheet(isPresented:$browser) { cardBrowser }
    }

    private var library: some View {
        let known = reader.study.memorized
        let planned = Set(reader.course.keys)
        let all = known.union(planned)
        let ch = reader.corpus.chapters[chapter-1]
        return VStack(alignment:.leading,spacing:16) {
            HStack(spacing:4) {
                counter(words.allowance,"Nouvelles",Palette.apricot)
                counter(words.session.filter { words.phase($0) == .learning }.count,"En cours",Color.white)
                counter(words.due.count,"À revoir",Palette.apricot)
            }.padding(.vertical,20).foregroundStyle(Color.white)
                .background(Evening())
            Text("Mes paquets").font(.system(.title2,design:.serif).bold())
            if !all.isEmpty { pack("Séance du jour","bolt.fill",keys:all) }
            if !planned.isEmpty { pack("Mon programme","calendar",keys:planned) }
            if !known.isEmpty { pack("Mes acquis","brain.head.profile",keys:known) }
            if !words.due.isEmpty {
                Button { open("À revoir",positions:words.due) } label: {
                    Label("Toutes mes révisions · \(words.due.count)",systemImage:"clock.arrow.circlepath")
                }
            }
            HStack {
                Text("Par sourate").font(.headline)
                Spacer()
                ChapterMenu(reader:reader,chapter:$chapter).labelsHidden()
            }
            pack(ch.name,"book",keys:Set((1...ch.count).map { Study.key(ch.id,$0) }))
            Text("\(words.knownCount) mots acquis · \(Int(words.coverage*100)) % des occurrences du Coran")
                .font(.footnote).foregroundStyle(palette.muted)
            Text("Les mots fréquents passent en premier. Une carte commune à deux paquets conserve sa date de révision.")
                .font(.footnote).foregroundStyle(palette.muted)
        }
    }

    private func counter(_ value:Int,_ label:String,_ color:Color) -> some View {
        VStack {
            Text("\(value)").font(.title.bold()).foregroundStyle(color)
            Text(label).font(.caption.bold())
        }.frame(maxWidth:.infinity)
    }

    private func pack(_ title:String,_ symbol:String,keys:Set<Int>) -> some View {
        HStack {
            Button {
                open(title,positions:reader.vocabulary(for:keys,limit:Int.max))
            } label: {
                HStack(spacing:12) {
                    Image(systemName:symbol).foregroundStyle(palette.berry).frame(width:38,height:38).background(palette.selection,in:Circle())
                    VStack(alignment:.leading,spacing:5) {
                        Text(title).font(.headline)
                        Text("\(keys.count) versets").font(.caption).foregroundStyle(palette.muted)
                    }
                    Spacer()
                    Image(systemName:"play.fill").font(.subheadline).foregroundStyle(palette.berry).padding(.trailing,6)
                }.contentShape(Rectangle()).frame(minHeight:52)
            }
            Divider().frame(height:30)
            Button {
                deckTitle = title
                deck = reader.vocabulary(for:keys,limit:Int.max)
                browser = true
            } label: { Image(systemName:"list.bullet").frame(width:44,height:44) }
                .accessibilityLabel("Explorer les cartes de \(title)")
        }.buttonStyle(.plain).padding(12).lafzyaCard(palette).foregroundStyle(palette.accent)
    }

    private var cardBrowser:some View {
        NavigationStack {
            List {
                Picker("Classement",selection:$filter) {
                    ForEach(Learning.Phase.allCases,id:\.self) { state in
                        Text(state.rawValue).tag(state)
                    }
                }
                let cards = deck.filter { words.phase($0) == filter }
                Section("\(cards.count) cartes") {
                    ForEach(cards) { p in
                        if let book = try? reader.corpus.read(p.chapter) {
                            let word = book.verse(p.verse).words[p.index]
                            HStack {
                                VStack(alignment:.leading) {
                                    Text(word.french)
                                    Text("\(book.chapter.name) · \(p.verse) · \(words.frequency(p)) occurrences").font(.caption).foregroundStyle(.secondary)
                                    if let due = words.nextDate(p) { Text(due,style:.relative).font(.caption) }
                                }
                                Spacer()
                                Text(word.arabic).font(.custom(Typeface.hafs,fixedSize:28))
                            }
                        }
                    }
                }
            }.navigationTitle(deckTitle).navigationBarTitleDisplayMode(.inline)
                .scrollContentBackground(.hidden).background(palette.canvas)
                .toolbar { Button { browser = false } label: { Image(systemName:"xmark") }.accessibilityLabel("Fermer") }
        }.lafzyaSheet(palette)
    }

    private func open(_ title:String,positions:[Position]) {
        deckTitle = title
        deck = positions
        selected = Set(positions.map { words.term($0) })
        prepare()
    }

    private func prepare() {
        guard !deck.isEmpty else { return }
        let new = deck.filter { words.nextDate($0) == nil }.sorted {
            let a = words.frequency($0), b = words.frequency($1)
            return a == b ? $0.order < $1.order : a > b
        }
        words.beginCards(Array(new.prefix(words.allowance)),deck:deck)
        answer = false
        started = true
    }

    @ViewBuilder private func content(at now:Date) -> some View {
        if let position = queue.first(where:{ (words.nextDate($0) ?? .distantPast) <= now }),
           let book = try? reader.corpus.read(position.chapter), book.contains(position) {
            let verse = book.verse(position.verse)
            let word = verse.words[position.index]
            VStack(spacing:19) {
                Text("\(book.chapter.name) · \(position.verse)").font(.subheadline).foregroundStyle(palette.muted)
                Text(word.arabic).font(.custom(Typeface.hafs,fixedSize:54)).minimumScaleFactor(0.65)
                if answer {
                    Text(word.french).font(.system(.title2,design:.serif).bold())
                    Divider()
                }
                let lo = max(0,position.index-5), hi = min(verse.words.count,position.index+6)
                Text(verse.words[lo..<hi].map(\.arabic).joined(separator:" "))
                    .font(.custom(Typeface.hafs,fixedSize:25))
                if answer {
                    ScrollView { Text(verse.meaning).font(.body).fixedSize(horizontal:false,vertical:true) }.frame(maxHeight:110)
                }
            }.multilineTextAlignment(.center).padding(20)
                .frame(maxWidth:.infinity,minHeight:295)
                .background(LinearGradient(colors:[Palette.apricot.opacity(0.14),palette.panel],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:25))
                .id(position)
            if answer {
                LazyVGrid(columns:[GridItem(.adaptive(minimum:71),spacing:6)],spacing:8) {
                    ForEach(Grade.allCases,id:\.self) { grade in
                        Button {
                            answer = false
                            words.grade(position,grade)
                        } label: {
                            VStack(spacing:5) {
                                Text(grade == .again ? "À revoir" : grade.label).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.8)
                                Text(delay(words.preview(position,grade,now:now).timeIntervalSince(now)))
                                    .font(.caption.monospacedDigit())
                            }.frame(maxWidth:.infinity,minHeight:64)
                                .background(grade == .again ? Palette.guava.opacity(0.17) : palette.panel,in:RoundedRectangle(cornerRadius:14))
                        }
                    }
                }.buttonStyle(.plain)
            } else {
                Button { answer = true } label: {
                    Text("Voir le sens").font(.headline).frame(maxWidth:.infinity,minHeight:54)
                        .foregroundStyle(Color.white).background(Palette.mulberry,in:RoundedRectangle(cornerRadius:16))
                }
            }
        } else if let date = queue.compactMap({ words.nextDate($0) }).min(), date > now {
            Label("Prochaine carte",systemImage:"timer")
            Text(date,style:.timer).font(.title2.monospacedDigit())
        } else {
            ContentUnavailableView("Série terminée",systemImage:"checkmark.circle",
                description:Text("Les mots reviendront selon tes réponses."))
        }
    }

    private func delay(_ seconds:Double) -> String {
        if seconds < 3600 { return "\(max(1,Int((seconds/60).rounded()))) min" }
        if seconds < 86400 { return "\(Int((seconds/3600).rounded())) h" }
        return "\(Int((seconds/86400).rounded())) j"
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
        let group = "group.fr.bayan.lecture"
        guard FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) != nil,
              let db = UserDefaults(suiteName:group) else { return }
        reader.refreshCourse()
        let due = reader.course.revision.count
        let values = ["due":due, "verses":reader.study.totals.today.completed,
                      "page":reader.page, "streak":reader.learning.streak()]
        let same = (db.object(forKey:"published") as? Date).map { Calendar.current.isDateInToday($0) } ?? false
        if same && values.allSatisfy({ db.integer(forKey:$0.key) == $0.value }) { return }
        for (k,v) in values { db.set(v,forKey:k) }
        db.set(Date(),forKey:"published")
        WidgetCenter.shared.reloadTimelines(ofKind:"LafzyaToday")
    }
}
