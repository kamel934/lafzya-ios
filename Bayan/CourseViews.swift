import SwiftUI

struct DayLesson: View {
    let reader: Reader
    private var course: Course { reader.course }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Ma séance du jour").font(.system(.title3,design:.serif).bold())
            VStack(spacing:8) {
                if course.planned == 0 {
                    Text(course.settings?.includes(Date()) == false ? "Jour de repos" : "Rien de prévu aujourd’hui")
                } else if course.completed == course.planned {
                    Label("Séance terminée",systemImage:"checkmark.circle.fill")
                } else {
                    activity("Apprendre",keys:course.lesson)
                    if !course.lesson.isEmpty && !course.revision.isEmpty { Divider() }
                    activity("Réviser",keys:course.revision)
                }
            }.frame(maxWidth:.infinity).padding(14)
                .background(Palette(night:reader.night).panel,in:RoundedRectangle(cornerRadius:18))
        }
    }

    @ViewBuilder private func activity(_ title:String,keys:[Int]) -> some View {
        if let key = keys.first {
            let count = zip(keys,keys.dropFirst()).prefix { $0.1 == $0.0 + 1 }.count
            if let drill = reader.drill(from:key,through:key+count) {
                NavigationLink {
                    List {
                        Section {
                            Text(reader.description(of:Array(keys.prefix(count+1)))).font(.title2.bold())
                            Button {
                                reader.open(drill.first.chapter,at:drill.first)
                                reader.study.mask(false,at:drill.first)
                            } label: { Label("Lire le passage",systemImage:"book") }
                            Button { reader.launch(drill) } label: { Label("Réciter de mémoire",systemImage:"mic.fill") }
                        } header: { Text(title) } footer: {
                            Text("Chaque verset doit être récité en entier au micro, texte masqué. Les passages suivants restent dans la séance du jour.")
                        }
                    }.navigationTitle(title)
                } label: {
                    HStack {
                        Text(title).font(.headline)
                        Spacer()
                        Text(reader.description(of:keys)).font(.subheadline)
                        Image(systemName:"chevron.right").font(.caption.bold())
                    }.frame(minHeight:44).contentShape(Rectangle())
                }
            }
        }
    }
}

struct CourseView: View {
    let reader: Reader
    @State private var edit = false
    private var course: Course { reader.course }
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:20) {
                Text("Mon programme").font(.system(.largeTitle,design:.serif).bold())
                if let plan = course.settings {
                    let done = reader.study.memorized.intersection(course.keys).count
                    VStack(alignment:.leading,spacing:13) {
                        Text(plan.scope.rawValue).font(.system(.title2,design:.serif).bold())
                        Text("\(plan.amount) \(plan.unit.rawValue.lowercased()) par séance")
                        Text(plan.reversed ? "Des dernières sourates aux premières" : "Dans l’ordre du Moushaf").font(.subheadline)
                        ProgressView(value:Double(done),total:Double(max(1,course.keys.count))).tint(Palette.apricot)
                        Text("\(done) / \(course.keys.count) versets acquis").font(.caption.bold())
                    }.padding(20).foregroundStyle(Color.white)
                        .background(Palette.mulberry,in:RoundedRectangle(cornerRadius:22))
                    DayLesson(reader:reader)
                    Text("Cycle de révision").font(.system(.title3,design:.serif).bold())
                    VStack(alignment:.leading,spacing:8) {
                        Text("Tous mes acquis en \(plan.interval) \(plan.period.rawValue.lowercased())")
                        Text(Curriculum.weekdaysOrder.filter(plan.weekdays.contains).map { Curriculum.names[$0-1] }.joined(separator:" · "))
                            .foregroundStyle(.secondary).font(.subheadline)
                        if let end = course.cycleEnd {
                            Text("Nouveau cycle le \(end.formatted(date:.abbreviated,time:.omitted))").font(.footnote)
                        }
                    }
                } else {
                    Image(systemName:"calendar.badge.plus").font(.largeTitle).foregroundStyle(Palette.guava)
                    Text("Un passage à apprendre et une révision les jours de ton choix.").font(.title3)
                    Text("Quatre questions pour tenir compte de ce que tu connais déjà, de ton objectif et de tes disponibilités.").foregroundStyle(.secondary)
                }
                Button { edit = true } label: {
                    Text(course.settings == nil ? "Créer mon programme" : "Modifier mon programme")
                        .font(.headline).frame(maxWidth:.infinity,minHeight:52)
                        .foregroundStyle(Color.white).background(Palette.mulberry,in:RoundedRectangle(cornerRadius:16))
                }
            }.padding(20)
        }
        .onAppear { reader.refreshCourse() }
        .sheet(isPresented:$edit) { CourseWizard(reader:reader) }
    }
}

struct ChapterChoice: View {
    let reader: Reader
    @Binding var selected: Set<Int>
    @State private var query = ""
    var body: some View {
        List(reader.corpus.chapters.filter { $0.matches(query) }) { ch in
            Toggle("\(ch.id) · \(ch.name)",isOn:Binding(get:{ selected.contains(ch.id) },set:{ value in
                if value { selected.insert(ch.id) } else { selected.remove(ch.id) }
            }))
        }.searchable(text:$query,prompt:"Sourate").navigationTitle("Sourates")
    }
}

struct ChapterMenu: View {
    let reader: Reader
    @Binding var chapter: Int
    var body: some View {
        Picker("Sourate",selection:$chapter) {
            ForEach(reader.corpus.chapters) { c in Text("\(c.id) · \(c.name)").tag(c.id) }
        }
    }
}

private struct CourseWizard: View {
    let reader: Reader
    @Environment(\.dismiss) private var dismiss
    @State private var plan: Curriculum
    @State private var known: Set<Int>
    @State private var step = 0
    private let prompts = ["Que connais-tu déjà ?","Quel est ton objectif ?","À quel rythme ?","Quels jours apprendre ?"]
    init(reader:Reader) {
        self.reader = reader
        _plan = State(initialValue:reader.course.settings ?? Curriculum())
        _known = State(initialValue:reader.study.memorized)
    }
    var body: some View {
        NavigationStack {
            VStack(alignment:.leading,spacing:12) {
                ProgressView(value:Double(step+1),total:4).padding(.horizontal)
                Text(prompts[step]).font(.system(.title2,design:.serif).bold()).padding(.horizontal)
                Form {
                    switch step {
                    case 0: baseline
                    case 1: goal
                    case 2: pace
                    default: rhythm
                    }
                }
                Button {
                    if step < 3 { step += 1; return }
                    reader.study.replaceKnown(known)
                    reader.course.configure(plan,corpus:reader.corpus,known:known,weak:Set(reader.study.unresolved.map { $0.position.key }))
                    dismiss()
                } label: {
                    Text(step == 3 ? "Enregistrer" : "Continuer").frame(maxWidth:.infinity,minHeight:38)
                }.buttonStyle(.borderedProminent).padding(.horizontal)
                    .disabled((step == 1 && plan.target(reader.corpus).isEmpty) || (step == 3 && plan.weekdays.isEmpty))
            }.navigationTitle("Étape \(step+1) sur 4").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement:.cancellationAction) {
                    Button(step == 0 ? "Annuler" : "Retour") { if step == 0 { dismiss() } else { step -= 1 } }
                } }
        }
    }

    private var baseline: some View {
        Section("\(known.count) versets connus") {
            ForEach(reader.corpus.chapters.reversed()) { ch in
                let keys = Set((1...ch.count).map { Study.key(ch.id,$0) })
                let count = known.intersection(keys).count
                HStack {
                    Button {
                        if count == ch.count { known.subtract(keys) } else { known.formUnion(keys) }
                    } label: {
                        Image(systemName:count == 0 ? "circle" : count == ch.count ? "checkmark.circle.fill" : "minus.circle")
                            .font(.title2).frame(width:44,height:44)
                    }.buttonStyle(.borderless).accessibilityLabel("Toute la sourate \(ch.name)")
                    NavigationLink {
                        List(1...ch.count,id:\.self) { n in
                            let k = Study.key(ch.id,n)
                            Toggle("Verset \(n)",isOn:Binding(get:{ known.contains(k) },set:{ value in
                                if value { known.insert(k) } else { known.remove(k) }
                            }))
                        }.navigationTitle(ch.name)
                    } label: { Text("\(ch.name) · \(count)/\(ch.count)") }
                }
            }
        }
    }
    @ViewBuilder private var goal: some View {
        Picker("Objectif",selection:$plan.scope) {
            ForEach(Curriculum.Scope.allCases,id:\.self) { Text($0.rawValue).tag($0) }
        }
        switch plan.scope {
        case .parts:
            Stepper("Du juz \(plan.first)",value:$plan.first,in:1...plan.last)
            Stepper("Au juz \(plan.last)",value:$plan.last,in:plan.first...30)
        case .chapters:
            NavigationLink("Sourates · \(plan.chapters.count)") { ChapterChoice(reader:reader,selected:$plan.chapters) }
        case .passage:
            ChapterMenu(reader:reader,chapter:$plan.chapter).onChange(of:plan.chapter) { _,c in
                plan.from = 1; plan.through = reader.corpus.chapters[c-1].count
            }
            Stepper("Du verset \(plan.from)",value:$plan.from,in:1...plan.through)
            Stepper("Au verset \(plan.through)",value:$plan.through,in:plan.from...max(plan.from,reader.corpus.chapters[plan.chapter-1].count))
        default: EmptyView()
        }
        if plan.scope != .passage {
            Picker("Ordre des sourates",selection:$plan.reversed) {
                Text("Du début à la fin").tag(false)
                Text("De la fin au début").tag(true)
            }
        }
    }
    private var pace: some View {
        Section {
            Picker("Quantité",selection:$plan.unit) {
                ForEach(Curriculum.Unit.allCases,id:\.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            ForEach(0..<3,id:\.self) { i in
                let amount = plan.unit == .lines ? [3,8,15][i] : [1,3,5][i]
                Button { plan.amount = amount } label: {
                    HStack {
                        Text(["Débutant","Intermédiaire","Intensif"][i])
                        Spacer()
                        Text("\(amount)")
                        if plan.amount == amount { Image(systemName:"checkmark") }
                    }
                }
            }
            Stepper("Par séance · \(plan.amount)",value:$plan.amount,in:1...60)
        } footer: { Text("Chaque leçon se termine à la fin d’un verset, même si celui-ci dépasse la quantité choisie.") }
    }
    @ViewBuilder private var rhythm: some View {
        Section("Jours de séance") {
            ForEach(Curriculum.weekdaysOrder,id:\.self) { d in
                Toggle(Curriculum.names[d-1],isOn:Binding(get:{ plan.weekdays.contains(d) },set:{ enabled in
                    if enabled { plan.weekdays.insert(d) } else { plan.weekdays.remove(d) }
                }))
            }
        }
        Section("Revoir tous mes acquis en") {
            Stepper("Durée · \(plan.interval)",value:$plan.interval,in:1...30)
            Picker("Unité",selection:$plan.period) {
                ForEach(Curriculum.Period.allCases,id:\.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            if !plan.weekdays.isEmpty {
                let end = reader.course.projectedEnd(plan,corpus:reader.corpus,known:known)
                Text("Fin estimée de l’apprentissage le \(end.formatted(date:.long,time:.omitted))").font(.footnote)
            }
        }
    }
}
