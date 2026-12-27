import SwiftUI

struct DayLesson: View {
    let reader: Reader
    private var palette: Palette { Palette(night:reader.night) }
    var body: some View {
        NavigationLink(value:Panel.planning) {
            VStack(alignment:.leading,spacing:13) {
                HStack {
                    Label("Mon planning",systemImage:"calendar")
                        .font(.system(.headline,design:.serif))
                    Spacer()
                    Text("Voir la semaine").font(.caption.weight(.medium))
                    Image(systemName:"chevron.right").font(.caption.bold())
                }.foregroundStyle(palette.berry)
                Divider()
                if let day = reader.course.today, day.total > 0 {
                    HStack {
                        Text(day.complete ? "Séance terminée" : "Aujourd’hui").font(.subheadline.bold())
                        Spacer()
                        Text("\(day.done.count) / \(day.total) versets").font(.footnote.weight(.medium)).monospacedDigit()
                    }
                    ProgressView(value:Double(day.done.count),total:Double(day.total)).tint(palette.berry)
                    if !day.lesson.isEmpty { summary("Apprendre",keys:day.lesson,day:day) }
                    if !day.revision.isEmpty { summary("Réviser",keys:day.revision,day:day) }
                } else {
                    Text(reader.course.settings?.includes(Date()) == false ? "Jour de repos" : "Rien de prévu aujourd’hui")
                        .font(.subheadline)
                }
            }
            .foregroundStyle(palette.accent).padding(16).lafzyaCard(palette)
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func summary(_ title:String,keys:[Int],day:CourseDay) -> some View {
        let count = day.done.intersection(keys).count
        return HStack {
            Image(systemName:count == keys.count ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(count == keys.count ? palette.berry : palette.muted)
            Text(title)
            Spacer()
            Text("\(count) / \(keys.count)").monospacedDigit()
        }.font(.subheadline)
    }
}

struct CoursePlanner: View {
    let reader: Reader
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var selected = Calendar.current.startOfDay(for:Date())
    @State private var forecast: Course.Forecast?
    @State private var today = Calendar.current.startOfDay(for:Date())
    private var palette: Palette { Palette(night:reader.night) }
    private var course: Course { reader.course }
    private var week: [Date] {
        let monday = CourseDay.monday(selected)
        return (0..<7).compactMap { Calendar.current.date(byAdding:.day,value:$0,to:monday) }
    }
    private var current: CourseDay? { forecast?.days[selected] }
    private var french: Locale { Locale(identifier:"fr_FR") }

    var body: some View {
        VStack(spacing:0) {
            calendar.padding(.horizontal,16).padding(.vertical,10)
            ScrollView {
                LazyVStack(alignment:.leading,spacing:16) {
                    heading
                    if let day = current, day.total > 0 {
                        if !day.lesson.isEmpty { passages(day,learning:true) }
                        if !day.revision.isEmpty { passages(day,learning:false) }
                        if selected == today && !day.complete {
                            Text("Touchez un passage pour le lire. Pour le valider, récitez chaque verset en entier au micro, texte masqué.")
                                .font(.footnote).foregroundStyle(palette.muted)
                        } else if selected > today {
                            Text("Prévision ajustée après chaque séance selon vos acquis et les passages à reprendre.")
                                .font(.footnote).foregroundStyle(palette.muted)
                        } else if selected < today && !day.complete {
                            Text("Les passages restés à faire ont été remis au programme.")
                                .font(.footnote).foregroundStyle(palette.muted)
                        }
                    } else { emptyDay }
                }.padding(.horizontal,18).padding(.top,8).padding(.bottom,24)
            }.id(selected)
            if let day = current, selected == today, !day.complete, day.total > 0 {
                Button { recite(day.pending) } label: {
                    Label(day.done.isEmpty ? "Réciter la séance" : "Reprendre la séance",systemImage:"mic.fill")
                        .font(.headline).frame(maxWidth:.infinity,minHeight:50)
                        .foregroundStyle(.white).background(Palette.mulberry,in:RoundedRectangle(cornerRadius:16))
                }.padding(.horizontal,18).padding(.vertical,8).background(palette.canvas)
            }
        }
        .navigationTitle("Mon planning")
        .toolbar {
            if selected != today {
                ToolbarItem(placement:.topBarTrailing) {
                    Button("Aujourd’hui") { select(today) }.font(.subheadline.weight(.semibold))
                }
            }
        }
        .foregroundStyle(palette.accent).buttonStyle(.plain)
        .onAppear {
            reload()
            #if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("-Demain") {
                select(Calendar.current.date(byAdding:.day,value:1,to:today) ?? today)
            }
            #endif
        }
        .onChange(of:phase) { _, value in if value == .active { reload() } }
        .onReceive(NotificationCenter.default.publisher(for:.NSCalendarDayChanged)) { _ in reload() }
    }

    private func reload() {
        let now = Date(), date = Calendar.current.startOfDay(for:now)
        if selected == today { selected = date }
        today = date
        reader.refreshCourse(now:now)
        forecast = course.forecast(known:reader.study.memorized)
        extend(through:selected)
    }

    private func extend(through date:Date) {
        guard var copy = forecast,
              let end = Calendar.current.date(byAdding:.day,value:6,to:CourseDay.monday(date)),
              end > today, copy.days[end] == nil else { return }
        course.extend(&copy,through:end,weak:reader.study.weakForReview)
        forecast = copy
    }

    private func select(_ date:Date) {
        extend(through:date)
        withAnimation(reduced ? nil : .easeOut(duration:0.14)) { selected = date }
    }

    private func changeWeek(_ offset:Int) {
        if let date = Calendar.current.date(byAdding:.day,value:offset*7,to:selected) { select(date) }
    }

    private var calendar: some View {
        let dates = week
        let planned = dates.compactMap { forecast?.days[$0] }.filter { $0.total > 0 }
        let completed = planned.filter(\.complete).count
        let first = dates.first ?? selected, last = dates.last ?? selected
        let earliest = forecast?.days.keys.min() ?? today
        return VStack(spacing:9) {
            HStack(spacing:0) {
                Button { changeWeek(-1) } label: {
                    Image(systemName:"chevron.left").frame(width:44,height:44).contentShape(Rectangle())
                }.disabled(first <= earliest).opacity(first <= earliest ? 0.3 : 1)
                    .accessibilityLabel("Semaine précédente")
                Text(weekTitle(first,last)).font(.headline).lineLimit(1).minimumScaleFactor(0.75)
                    .frame(maxWidth:.infinity)
                Button { changeWeek(1) } label: {
                    Image(systemName:"chevron.right").frame(width:44,height:44).contentShape(Rectangle())
                }.accessibilityLabel("Semaine suivante")
            }
            HStack(spacing:0) {
                ForEach(dates,id:\.self) { date in calendarDay(date) }
            }
            if !planned.isEmpty {
                HStack(spacing:10) {
                    Text("Séances terminées").font(.caption)
                    ProgressView(value:Double(completed),total:Double(planned.count))
                        .tint(Palette.apricot).accessibilityHidden(true)
                    Text("\(completed) / \(planned.count)").font(.caption.bold()).monospacedDigit()
                }.padding(.horizontal,13).padding(.vertical,6)
            }
        }.foregroundStyle(.white).padding(.horizontal,6).padding(.top,2).padding(.bottom,11)
            .background(Evening())
    }

    private func weekTitle(_ first:Date,_ last:Date) -> String {
        let same = Calendar.current.isDate(first,equalTo:last,toGranularity:.month)
        let left = same ? first.formatted(.dateTime.day().locale(french)) :
            first.formatted(.dateTime.day().month(.abbreviated).locale(french))
        return left + " – " + last.formatted(.dateTime.day().month(.abbreviated).year().locale(french))
    }

    private func calendarDay(_ date:Date) -> some View {
        let day = forecast?.days[date]
        let active = date == selected, finished = day?.complete == true
        let planned = (day?.total ?? 0) > 0
        let number = Calendar.current.component(.day,from:date)
        let weekday = Calendar.current.component(.weekday,from:date)
        let color = active ? Palette.mulberry : (date == today ? Palette.apricot : Color.white)
        return Button { select(date) } label: {
            VStack(spacing:4) {
                Text(String(Curriculum.names[weekday-1].prefix(1))).font(.caption2.weight(.medium))
                Text("\(number)").font(.system(.subheadline,design:.rounded).bold()).monospacedDigit()
                if finished {
                    Image(systemName:"checkmark").font(.system(size:10,weight:.bold)).frame(height:10)
                } else {
                    Circle().fill(active ? Palette.mulberry : Palette.apricot).frame(width:5,height:5)
                        .opacity(planned ? 1 : 0).frame(height:10)
                }
            }.foregroundStyle(color).frame(maxWidth:.infinity).padding(.vertical,7)
                .background(active ? Palette.apricot : Color.clear,in:RoundedRectangle(cornerRadius:14))
                .contentShape(Rectangle())
        }
        .accessibilityLabel(date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(french)))
        .accessibilityValue(finished ? "Séance terminée" : planned ? "\(day?.total ?? 0) versets" : "Aucune séance")
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var heading: some View {
        let date = selected.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(french))
        return VStack(alignment:.leading,spacing:9) {
            HStack {
                Text(date.prefix(1).uppercased() + date.dropFirst()).font(.system(.title3,design:.serif).bold())
                Spacer()
                if selected >= today {
                    Text(selected == today ? "Aujourd’hui" : "Prévision")
                        .font(.caption.weight(.semibold)).foregroundStyle(palette.berry)
                        .padding(.horizontal,9).padding(.vertical,5).background(palette.selection,in:Capsule())
                }
            }
            if let day = current, day.total > 0 {
                HStack(spacing:10) {
                    if selected <= today {
                        ProgressView(value:Double(day.done.count),total:Double(day.total)).tint(palette.berry)
                        Text(day.complete ? "Séance terminée" : "\(day.done.count) / \(day.total) versets")
                    } else {
                        Text("\(day.total) \(day.total == 1 ? "verset prévu" : "versets prévus")")
                    }
                }.font(.footnote.weight(.medium)).foregroundStyle(palette.muted).monospacedDigit()
            }
        }
    }

    private var emptyDay: some View {
        let rest = current != nil && course.settings?.includes(selected) == false
        return VStack(spacing:10) {
            Image(systemName:rest ? "moon.stars" : "calendar").font(.title2).foregroundStyle(palette.berry)
            Text(rest ? "Jour de repos" : selected < today ? "Aucune séance enregistrée" : "Aucun passage prévu")
                .font(.headline)
        }.frame(maxWidth:.infinity).padding(.vertical,32).lafzyaCard(palette)
    }

    private func passages(_ day:CourseDay,learning:Bool) -> some View {
        let keys = learning ? day.lesson : day.revision
        let groups = CourseDay.passages(keys)
        return LazyVStack(alignment:.leading,spacing:5) {
            HStack(spacing:9) {
                Image(systemName:learning ? "book" : "arrow.triangle.2.circlepath")
                    .font(.subheadline.weight(.semibold)).frame(width:30,height:30)
                    .foregroundStyle(learning ? palette.berry : Palette.mulberry)
                    .background(learning ? palette.selection : Palette.apricot.opacity(0.88),in:Circle())
                Text(learning ? "Apprendre" : "Réviser").font(.headline)
                Spacer()
                Text("\(keys.count) \(keys.count == 1 ? "verset" : "versets")")
                    .font(.footnote).foregroundStyle(palette.muted)
            }.padding(.bottom,4)
            ForEach(groups,id:\.lowerBound) { range in
                Divider()
                passage(range,day:day)
            }
        }.padding(15).lafzyaCard(palette)
    }

    private func passage(_ range:ClosedRange<Int>,day:CourseDay) -> some View {
        let first = Position.first(range.lowerBound)
        let last = range.upperBound % 1000
        let name = reader.corpus.chapters[first.chapter-1].name
        let pending = range.filter { !day.done.contains($0) }
        let title = first.verse == last ? "Verset \(last)" : "Versets \(first.verse) à \(last)"
        return HStack(spacing:8) {
            Button {
                reader.open(first.chapter,at:first)
                reader.study.mask(false,at:first)
            } label: {
                HStack(spacing:10) {
                    if pending.isEmpty {
                        Image(systemName:"checkmark.circle.fill").foregroundStyle(palette.berry)
                    } else {
                        Image(systemName:"book.pages").foregroundStyle(palette.muted)
                    }
                    VStack(alignment:.leading,spacing:2) {
                        Text(name).font(.subheadline.weight(.semibold))
                        Text(title).font(.footnote).foregroundStyle(palette.muted)
                    }
                    Spacer(minLength:0)
                    if !pending.isEmpty && pending.count < range.count {
                        Text("\(range.count-pending.count)/\(range.count)").font(.caption.monospacedDigit())
                    }
                    if selected != today || pending.isEmpty {
                        Image(systemName:"chevron.right").font(.caption).foregroundStyle(palette.muted)
                    }
                }.frame(minHeight:49).contentShape(Rectangle())
            }
            .accessibilityLabel("Lire \(name), \(title)" + (pending.isEmpty ? ", terminé" : ""))
            if selected == today && !pending.isEmpty {
                Button { recite(CourseDay.passages(pending)) } label: {
                    Image(systemName:"mic.fill").font(.subheadline)
                        .foregroundStyle(palette.berry).frame(width:38,height:38)
                        .background(palette.selection,in:Circle()).frame(width:44,height:44)
                        .contentShape(Rectangle())
                }.accessibilityLabel("Réciter uniquement \(name), \(title)")
            }
        }
    }

    private func recite(_ queue:[ClosedRange<Int>]) {
        guard Calendar.current.isDateInToday(selected) else { reload(); return }
        if let first = reader.courseDrill(queue[...]) { reader.launch(first) }
    }
}

struct CourseView: View {
    let reader: Reader
    @State private var edit = false
    private var course: Course { reader.course }
    var body: some View {
        Group {
            if course.settings == nil {
                CourseWizard(reader:reader) {}
            } else {
                dashboard
            }
        }
        .navigationTitle("Mon programme")
        .onAppear { reader.refreshCourse() }
        .navigationDestination(isPresented:$edit) {
            CourseWizard(reader:reader) { edit = false }
                .navigationTitle("Modifier mon programme")
                .lafzyaPage(Palette(night:reader.night))
        }
        #if DEBUG && targetEnvironment(simulator)
        .onAppear {
            if course.settings != nil && ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("-Question") }) { edit = true }
        }
        #endif
    }

    private var dashboard: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:20) {
                if let plan = course.settings {
                    let done = reader.study.memorized.intersection(course.keys).count
                    VStack(alignment:.leading,spacing:13) {
                        Text(plan.scope.rawValue).font(.system(.title2,design:.serif).bold())
                        Text("\(plan.amount) \(plan.unit.label(plan.amount)) par séance")
                        Text(plan.reversed ? "Des dernières sourates aux premières" : "Dans l’ordre du Moushaf").font(.subheadline)
                        ProgressView(value:Double(done),total:Double(max(1,course.keys.count))).tint(Palette.apricot)
                        Text("\(done) / \(course.keys.count) versets acquis").font(.caption.bold())
                    }.padding(20).foregroundStyle(Color.white)
                        .background(Evening())
                    DayLesson(reader:reader)
                    VStack(alignment:.leading,spacing:12) {
                        Label("Cycle de révision",systemImage:"calendar").font(.headline)
                        Divider()
                        Text("Tous mes acquis en \(plan.interval) \(plan.cycleUnit)")
                        Text("Les versets à risque passent en premier. Une courte reprise peut s’ajouter si un passage risque d’être oublié avant la prochaine séance.")
                            .font(.footnote).foregroundStyle(.secondary)
                        Text(Curriculum.weekdaysOrder.filter(plan.weekdays.contains).map { Curriculum.names[$0-1] }.joined(separator:" · "))
                            .foregroundStyle(.secondary).font(.subheadline)
                        if let end = course.cycleEnd {
                            Text("Nouveau cycle le \(end.formatted(date:.abbreviated,time:.omitted))").font(.footnote)
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(17).lafzyaCard(Palette(night:reader.night))
                    NavigationLink(value:Panel.reminder) {
                        HStack {
                            ReminderRow()
                            Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
                        }.font(.subheadline).padding(.horizontal,17).frame(minHeight:52)
                            .lafzyaCard(Palette(night:reader.night)).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                Button { edit = true } label: {
                    Label("Modifier mon programme",systemImage:"pencil")
                        .font(.headline).frame(maxWidth:.infinity,minHeight:52)
                        .foregroundStyle(Color.white).background(Palette.mulberry,in:RoundedRectangle(cornerRadius:16))
                }
            }.padding(.horizontal,18).padding(.bottom,20)
        }.foregroundStyle(Palette(night:reader.night).accent)
    }
}

struct ChapterChoice: View {
    @AppStorage("passage.descending") private var descending = false
    let reader: Reader
    @Binding var selected: Set<Int>
    @State private var query = ""
    var body: some View {
        List(reader.corpus.chapterList(descending:descending,query:query)) { ch in
            Toggle("\(ch.id) · \(ch.name)",isOn:Binding(get:{ selected.contains(ch.id) },set:{ value in
                if value { selected.insert(ch.id) } else { selected.remove(ch.id) }
            }))
        }.searchable(text:$query,prompt:"Sourate").navigationTitle("Sourates")
    }
}

struct ChapterMenu: View {
    @AppStorage("passage.descending") private var descending = false
    let reader: Reader
    @Binding var chapter: Int
    var body: some View {
        Picker("Sourate",selection:$chapter) {
            ForEach(reader.corpus.chapterList(descending:descending)) { c in Text("\(c.id) · \(c.name)").tag(c.id) }
        }
    }
}

private struct CourseWizard: View {
    @AppStorage("passage.descending") private var descending = false
    let reader: Reader
    let finish: () -> Void
    @State private var plan: Curriculum
    @State private var known: Set<Int>
    @State private var step = 0
    @State private var query = ""
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var palette: Palette { Palette(night:reader.night) }
    private let prompts = ["Que connaissez-vous déjà ?","Quel est votre objectif ?","À quel rythme ?","Quels jours voulez-vous apprendre ?"]
    private let notes = [
        "Cochez une sourate entière ou touchez son nom pour choisir les versets.",
        "Choisissez ce que vous voulez apprendre. Les versets que vous connaissez resteront dans vos révisions.",
        "Choisissez une quantité de texte par séance. Chaque leçon se termine à la fin d’un verset.",
        "Vos leçons et vos révisions seront réparties sur les jours sélectionnés."
    ]
    init(reader:Reader,finish:@escaping ()->Void) {
        self.reader = reader
        self.finish = finish
        _plan = State(initialValue:reader.course.settings ?? Curriculum())
        _known = State(initialValue:reader.study.memorized)
        #if DEBUG && targetEnvironment(simulator)
        if let arg = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("-Question") }),
           let i = Int(arg.dropFirst(9)), (1...4).contains(i) { _step = State(initialValue:i-1) }
        #endif
    }

    private var valid: Bool {
        if step == 1 { return !plan.target(reader.corpus).isEmpty }
        return step != 3 || !plan.weekdays.isEmpty
    }

    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:10) {
                if step > 0 {
                    Button { step -= 1 } label: {
                        Image(systemName:"arrow.left").frame(width:44,height:44).background(palette.panel,in:Circle())
                    }.accessibilityLabel("Question précédente")
                }
                HStack(spacing:5) {
                    ForEach(0..<4,id:\.self) { i in
                        Capsule().fill(i <= step ? palette.berry : palette.muted.opacity(0.16)).frame(height:4)
                    }
                }.accessibilityHidden(true)
                Text("Étape \(step+1) sur 4").monospacedDigit().font(.footnote.bold()).foregroundStyle(palette.berry)
                    .accessibilityLabel("Question \(step + 1) sur 4")
            }.frame(minHeight:step == 0 ? 32 : 44).padding(.horizontal,18)
            if step == 0 {
                ViewThatFits(in:.horizontal) {
                    HStack { questionTitle.fixedSize(); Spacer(minLength:8); totalKnown.fixedSize() }
                    VStack(alignment:.leading,spacing:4) { questionTitle; totalKnown }
                }.padding(.horizontal,18).padding(.vertical,4)
            }
            ScrollView {
                VStack(alignment:.leading,spacing:step == 0 ? 9 : 15) {
                    if step != 0 { questionTitle }
                    Text(notes[step]).font(step == 0 ? .footnote : .subheadline).foregroundStyle(palette.muted)
                        .fixedSize(horizontal:false,vertical:true)
                    switch step {
                    case 0: baseline
                    case 1: goal
                    case 2: pace
                    default: rhythm
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
                    .padding(.horizontal,18).padding(.top,step == 0 ? 6 : 18).padding(.bottom,18)
            }.defaultScrollAnchor(.top).id(step).scrollDismissesKeyboard(.immediately)
                .transition(.opacity)
            StudyCommit(title:step == 3 ? (reader.course.settings == nil ? "Créer mon programme" : "Actualiser mon programme") : "Continuer",enabled:valid) {
                if step < 3 { step += 1; return }
                guard valid else { return }
                reader.study.replaceKnown(known)
                reader.course.configure(plan,corpus:reader.corpus,known:known,weak:reader.study.weakForReview)
                finish()
            }
        }
        .background(palette.canvas).foregroundStyle(palette.accent).tint(palette.berry)
        .animation(reduced ? nil : .easeInOut(duration:0.16),value:step)
    }

    private var questionTitle: some View {
        Text(prompts[step]).font(.system(step == 0 ? .title3 : .title,design:.serif).bold())
            .frame(maxWidth:.infinity,alignment:.leading)
            .accessibilityAddTraits(.isHeader)
    }

    private var totalKnown: some View {
        Text("\(known.count) / 6 236")
            .font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(palette.berry)
            .accessibilityLabel("\(known.count) versets connus sur 6 236")
    }

    @ViewBuilder private var baseline: some View {
        HStack {
            Image(systemName:"magnifyingglass").foregroundStyle(palette.muted)
            TextField("Rechercher une sourate",text:$query).autocorrectionDisabled()
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName:"xmark.circle.fill").foregroundStyle(palette.muted) }
                    .accessibilityLabel("Effacer la recherche")
            }
        }.font(.subheadline).padding(.horizontal,12).frame(minHeight:40).background(palette.muted.opacity(0.07),in:RoundedRectangle(cornerRadius:12))
        let chapters = reader.corpus.chapterList(descending:descending,query:query)
        if chapters.isEmpty { Text("Aucune sourate trouvée.").foregroundStyle(palette.muted) }
        LazyVStack(spacing:0) {
            ForEach(chapters) { ch in
                knownRow(ch)
                if chapters.last?.id != ch.id { Divider().padding(.leading,52) }
            }
        }.lafzyaCard(palette)
    }

    private func knownRow(_ ch: Chapter) -> some View {
        let keys = Set((1...ch.count).map { Study.key(ch.id,$0) })
        let count = known.intersection(keys).count
        let full = count == ch.count
        return HStack(spacing:4) {
            Button {
                if full { known.subtract(keys) } else { known.formUnion(keys) }
            } label: {
                Image(systemName:count == 0 ? "circle" : full ? "checkmark.circle.fill" : "minus.circle.fill")
                    .font(.body).foregroundStyle(count == 0 ? palette.muted.opacity(0.45) : palette.berry)
                    .frame(width:44,height:44).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel("Toute la sourate \(ch.name)").accessibilityValue("\(count) sur \(ch.count)")
            NavigationLink {
                List(1...ch.count,id:\.self) { n in
                    let k = Study.key(ch.id,n)
                    Toggle("Verset \(n)",isOn:Binding(get:{ known.contains(k) },set:{ value in
                        if value { known.insert(k) } else { known.remove(k) }
                    }))
                }.navigationTitle(ch.name).tint(palette.berry)
            } label: {
                HStack(spacing:8) {
                    Text(String(ch.id)).font(.caption.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(palette.berry).frame(minWidth:23,alignment:.trailing)
                    Text(ch.name).font(.subheadline.weight(.semibold)).foregroundStyle(palette.accent)
                    Spacer(minLength:0)
                    Text("\(count) / \(ch.count)").monospacedDigit().font(.caption).foregroundStyle(palette.muted)
                    Image(systemName:"chevron.right").font(.caption2.bold()).foregroundStyle(palette.muted)
                }.frame(minHeight:44).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }.padding(.leading,4).padding(.trailing,14)
            .background(count == 0 ? Color.clear : palette.selection.opacity(0.55),in:RoundedRectangle(cornerRadius:15))
    }

    private func scopeIcon(_ item:Curriculum.Scope) -> String {
        switch item {
        case .amma: return "moon.stars"
        case .tabarak: return "sparkles"
        case .chapters: return "books.vertical"
        case .parts: return "square.stack"
        case .passage: return "text.alignright"
        case .all: return "book"
        }
    }

    @ViewBuilder private var goal: some View {
        LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:10) {
            ForEach(Curriculum.Scope.allCases,id:\.self) { item in
                let selected = plan.scope == item
                Button { plan.scope = item } label: {
                    VStack(alignment:.leading,spacing:9) {
                        HStack {
                            Image(systemName:scopeIcon(item)).font(.title3)
                            Spacer()
                            if selected { Image(systemName:"checkmark.circle.fill") }
                        }.foregroundStyle(selected ? Palette.apricot : palette.berry)
                        Text(item.rawValue).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.7)
                    }.padding(14).foregroundStyle(selected ? .white : palette.accent)
                        .background { if selected { Evening() } else { Color.clear.lafzyaCard(palette,radius:22) } }
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        switch plan.scope {
        case .parts:
            Stepper("Du juz \(plan.first)",value:$plan.first,in:1...plan.last)
            Stepper("Au juz \(plan.last)",value:$plan.last,in:plan.first...30)
        case .chapters:
            NavigationLink { ChapterChoice(reader:reader,selected:$plan.chapters) } label: {
                HStack {
                    Label("Choisir les sourates",systemImage:"list.bullet")
                    Spacer()
                    Text("\(plan.chapters.count)")
                    Image(systemName:"chevron.right")
                }.font(.headline).padding(15).background(palette.selection,in:RoundedRectangle(cornerRadius:16))
            }
        case .passage:
            ChapterMenu(reader:reader,chapter:$plan.chapter).onChange(of:plan.chapter) { _,c in
                plan.from = 1; plan.through = reader.corpus.chapters[c-1].count
            }
            Stepper("Du verset \(plan.from)",value:$plan.from,in:1...plan.through)
            Stepper("Au verset \(plan.through)",value:$plan.through,in:plan.from...max(plan.from,reader.corpus.chapters[plan.chapter-1].count))
        default: EmptyView()
        }
        if plan.scope != .passage {
            Text("Ordre des sourates").font(.headline)
            Picker("Ordre des sourates",selection:$plan.reversed) {
                Text("Du début à la fin").tag(false)
                Text("De la fin au début").tag(true)
            }.pickerStyle(.segmented)
        }
        let target = plan.target(reader.corpus)
        if let first = target.first(where:{ !known.contains($0) }) {
            Label("Départ · \(reader.description(of:[first]))",systemImage:"flag.fill").font(.subheadline).foregroundStyle(palette.berry)
        } else if !target.isEmpty {
            Text("Vous connaissez déjà cette sélection. Votre programme portera sur la révision.").font(.subheadline)
        }
    }

    @ViewBuilder private var pace: some View {
        Picker("Quantité",selection:$plan.unit) {
            ForEach(Curriculum.Unit.allCases,id:\.self) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.segmented)
        .onChange(of:plan.unit) { old,new in
            if let i = old.presets.firstIndex(of:plan.amount) { plan.amount = new.presets[i] }
        }
        ForEach(0..<3,id:\.self) { i in
            let amount = plan.unit.presets[i]
            Button { plan.amount = amount } label: {
                StudyOption(title:["Débutant","Intermédiaire","Intensif"][i],
                            subtitle:"\(amount) \(plan.unit.label(amount)) par séance",
                            icon:["leaf","sunrise","flame"][i],chosen:plan.amount == amount,palette:palette)
            }.buttonStyle(.plain)
        }
        VStack(alignment:.leading,spacing:10) {
            Text("Quantité personnalisée").font(.subheadline.bold())
            StudyAmount(value:$plan.amount,bounds:1...60,unit:plan.unit.label(plan.amount),palette:palette)
        }.padding(16).lafzyaCard(palette)
    }

    @ViewBuilder private var rhythm: some View {
        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:5),count:4),spacing:8) {
            ForEach(Curriculum.weekdaysOrder,id:\.self) { d in
                let on = plan.weekdays.contains(d)
                Button {
                    if on { plan.weekdays.remove(d) } else { plan.weekdays.insert(d) }
                } label: {
                    Text(String(Curriculum.names[d-1].prefix(3))).font(.subheadline.bold())
                        .frame(maxWidth:.infinity,minHeight:44).foregroundStyle(on ? .white : palette.muted)
                        .background(on ? Palette.mulberry : palette.card,in:RoundedRectangle(cornerRadius:13)).overlay(RoundedRectangle(cornerRadius:13).stroke(palette.rule))
                }.buttonStyle(.plain).accessibilityLabel(Curriculum.names[d-1]).accessibilityAddTraits(on ? .isSelected : [])
            }
            Button { plan.weekdays = Set(1...7) } label: {
                Text("Tous").font(.subheadline.bold()).foregroundStyle(palette.berry)
                    .frame(maxWidth:.infinity,minHeight:44).background(palette.selection,in:RoundedRectangle(cornerRadius:13))
            }.accessibilityLabel("Sélectionner tous les jours")
        }
        VStack(alignment:.leading,spacing:12) {
            Label("Revoir tous mes acquis en",systemImage:"arrow.triangle.2.circlepath").font(.headline)
            Picker("Unité",selection:$plan.period) {
                ForEach(Curriculum.Period.allCases,id:\.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            StudyAmount(value:$plan.interval,bounds:1...30,unit:plan.cycleUnit,palette:palette)
        }.padding(15).lafzyaCard(palette)
        if plan.weekdays.isEmpty {
            Text("Choisissez au moins un jour.").foregroundStyle(palette.berry)
        } else {
            let target = plan.target(reader.corpus)
            let remaining = target.filter { !known.contains($0) }
            let end = reader.course.projectedEnd(plan,corpus:reader.corpus,known:known)
            StudyBanner(title:plan.scope.rawValue,detail:remaining.isEmpty ? "Révision de vos acquis en \(plan.interval) \(plan.cycleUnit)" :
                        "\(plan.amount) \(plan.unit.label(plan.amount)) par séance\nFin estimée le \(end.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier:"fr_FR"))))",symbol:"calendar")
        }
    }
}
