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
                HStack {
                    Text("\(words.knownCount) maîtrisés · \(words.session.count) à faire").font(.subheadline)
                    Spacer()
                    Button { words.undo(); answer = false } label: {
                        Label("Annuler",systemImage:"arrow.uturn.backward").font(.caption.bold()).frame(minHeight:44)
                    }.disabled(!words.canUndo)
                }
                if words.saveFailed { Text("Enregistrement impossible sur cet appareil.").foregroundStyle(.red) }
                if started {
                    TimelineView(.periodic(from:.now,by:1)) { context in
                        content(at:context.date)
                    }
                }
            }.padding(18)
        }
        .onAppear { prepare() }
    }

    private func prepare() {
        let eligible = reader.study.memorized.union(reader.course.keys)
        let priority = words.newCards(eligible:eligible)
        let candidates = reader.vocabulary(for:eligible.isEmpty ? [reader.position.key] : eligible,limit:500)
        words.beginCards(priority + candidates.filter { words.nextDate($0) == nil })
        answer = false
        started = true
    }

    @ViewBuilder private func content(at now:Date) -> some View {
        if let position = words.session.first(where:{ (words.nextDate($0) ?? .distantPast) <= now }),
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
        } else if let date = words.session.compactMap({ words.nextDate($0) }).min(), date > now {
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
