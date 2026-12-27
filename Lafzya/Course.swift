import Foundation
import Observation

enum ReaderMode: String, CaseIterable {
    case listen = "Écouter", recite = "Réciter", test = "Test", translate = "Traduire"
    var symbol: String {
        switch self {
        case .listen: return "headphones"
        case .recite: return "mic.fill"
        case .test: return "target"
        case .translate: return "captions.bubble"
        }
    }
}

struct Curriculum: Codable, Equatable {
    enum Scope: String, CaseIterable, Codable {
        case amma = "Juz ‘Amma", tabarak = "Juz Tabarak", parts = "Plusieurs juz", chapters = "Sourates", passage = "Passage", all = "Coran entier"
    }
    enum Unit: String, CaseIterable, Codable { case lines = "Lignes", verses = "Versets" }
    enum Period: String, CaseIterable, Codable { case days = "Jours", weeks = "Semaines", months = "Mois" }
    var scope = Scope.amma
    var reversed = true
    var first = 1, last = 30
    var chapters: Set<Int> = []
    var chapter = 1, from = 1, through = 7
    var unit = Unit.lines
    var amount = 3
    var weekdays = Set(1...7)
    var interval = 1
    var period = Period.months
    static let weekdaysOrder = [2,3,4,5,6,7,1]
    static let names = ["Dimanche","Lundi","Mardi","Mercredi","Jeudi","Vendredi","Samedi"]

    func includes(_ day: Date) -> Bool { weekdays.contains(Calendar.current.component(.weekday, from:day)) }
    func end(after date: Date) -> Date {
        let c: Calendar.Component = period == .days ? .day : period == .weeks ? .weekOfYear : .month
        return Calendar.current.date(byAdding:c,value:max(1,interval),to:date) ?? date.addingTimeInterval(86400)
    }

    func target(_ corpus: Corpus) -> [Int] {
        let parts = corpus.partitions.juz
        let lo = scope == .amma ? 30 : scope == .tabarak ? 29 : first
        let hi = scope == .amma ? 30 : scope == .tabarak ? 29 : last
        var result = [Int]()
        for ch in corpus.chapters.sorted(by: { reversed ? $0.id > $1.id : $0.id < $1.id }) {
            for n in 1...ch.count {
                let key = Study.key(ch.id,n)
                switch scope {
                case .all: break
                case .chapters: if !chapters.contains(ch.id) { continue }
                case .passage: if ch.id != chapter || n < from || n > through { continue }
                default: if key < parts[lo-1] || (hi < 30 && key >= parts[hi]) { continue }
                }
                result.append(key)
            }
        }
        return result
    }
}

struct CourseDay: Codable, Equatable, Identifiable {
    let date: Date
    var lesson: [Int] = []
    var revision: [Int] = []
    var done: Set<Int> = []
    var id: Date { date }
    var total: Int { lesson.count + revision.count }
    var complete: Bool { total > 0 && done.count == total }
    var pending: [ClosedRange<Int>] {
        [lesson, revision].flatMap { Self.passages($0.filter { !done.contains($0) }) }
    }

    // Conserver l’ordre de priorité, même si deux passages appartiennent à la même sourate.
    static func passages(_ keys:[Int]) -> [ClosedRange<Int>] {
        var ranges = [ClosedRange<Int>]()
        for key in keys {
            if let last = ranges.last, last.upperBound + 1 == key, last.lowerBound/1000 == key/1000 {
                ranges[ranges.count-1] = last.lowerBound...key
            } else { ranges.append(key...key) }
        }
        return ranges
    }

    static func monday(_ date:Date) -> Date {
        let c = Calendar.current
        let offset = (c.component(.weekday,from:date) + 5) % 7
        return c.date(byAdding:.day,value: -offset,to:c.startOfDay(for:date)) ?? date
    }
}

@Observable final class Course {
    fileprivate struct Record: Codable {
        var settings: Curriculum?
        var cycle: Date?
        var reviewed = Set<Int>()
        var day: Date?
        var lesson = [Int]()
        var revision = [Int]()
        var practiced = Set<Int>()
        var pendingReview = [Int]()
        var history: [CourseDay]?
        var snapshot: CourseDay? {
            guard let day else { return nil }
            return CourseDay(date:day,lesson:lesson,revision:revision,
                             done:practiced.intersection(lesson + revision))
        }
    }
    private let defaults: UserDefaults
    private let reviews: Revisions?
    private var data: Record
    private(set) var keys: [Int] = []
    private(set) var lines: [Int:Set<Int>] = [:]
    var settings: Curriculum? { data.settings }
    var lesson: [Int] { data.lesson.filter { !data.practiced.contains($0) } }
    var revision: [Int] { data.revision.filter { !data.practiced.contains($0) } }
    var planned: Int { data.lesson.count + data.revision.count }
    var completed: Int { planned - lesson.count - revision.count }
    var cycleEnd: Date? { data.cycle.flatMap { settings?.end(after:$0) } }

    init(defaults: UserDefaults, corpus: Corpus, reviews:Revisions? = nil) {
        self.defaults = defaults
        self.reviews = reviews
        data = defaults.data(forKey:"course.v1").flatMap { try? JSONDecoder().decode(Record.self,from:$0) } ?? Record()
        rebuild(corpus)
    }

    func rebuild(_ corpus: Corpus) {
        keys = settings?.target(corpus) ?? []
        var rows = [Int:Set<Int>]()
        for (page,regions) in corpus.mushaf.pages.enumerated() {
            for region in regions where region.position.verse != 0 {
                rows[region.position.key,default:[]].insert(page * 16 + region.row)
            }
        }
        lines = rows
    }

    func configure(_ plan: Curriculum, corpus: Corpus, known: Set<Int>, weak: Set<Int>, now: Date = Date()) {
        guard !plan.weekdays.isEmpty, !plan.target(corpus).isEmpty else { return }
        let old = data
        data = Record()
        data.settings = plan
        data.history = old.history
        if let day = old.day, Calendar.current.isDate(day,inSameDayAs:now) {
            data.practiced = old.practiced
            data.reviewed = old.practiced
        }
        keys = plan.target(corpus)
        refresh(known: known,weak: weak,now: now)
    }

    private func save() { defaults.set(try? JSONEncoder().encode(data),forKey:"course.v1") }
    static func reads(_ bytes:Data) -> Bool { (try? JSONDecoder().decode(Record.self,from:bytes)) != nil }

    func batch(_ candidates: [Int], plan: Curriculum) -> [Int] {
        var used = Set<Int>(), result = [Int]()
        for key in candidates {
            let next = used.union(lines[key] ?? [])
            if !result.isEmpty && (plan.unit == .verses ? result.count >= plan.amount : next.count > plan.amount) { break }
            result.append(key)
            used = next
        }
        return result
    }

    func nextDay(after date: Date, plan: Curriculum) -> Date {
        for offset in 1...7 {
            if let d = Calendar.current.date(byAdding:.day,value:offset,to:date), plan.includes(d) { return d }
        }
        return date
    }

    func projectedEnd(_ plan: Curriculum, corpus: Corpus, known: Set<Int>, now: Date = Date()) -> Date {
        let rest = plan.target(corpus).filter { !known.contains($0) }
        var index = 0, date = plan.includes(now) ? now : nextDay(after:now,plan:plan)
        while index < rest.count {
            let slots = plan.unit == .verses ? plan.amount : plan.amount * 30
            index += max(1,batch(Array(rest[index...].prefix(slots)),plan:plan).count)
            if index < rest.count { date = nextDay(after:date,plan:plan) }
        }
        return date
    }

    var today: CourseDay? { data.snapshot }

    func refresh(known:Set<Int>, weak:Set<Int>, now:Date = Date()) {
        guard let plan = settings else { return }
        let day = Calendar.current.startOfDay(for:now)
        guard data.day != day else { return }
        var state = data
        if let prior = state.snapshot, prior.date < day {
            var history = state.history ?? []
            history.append(prior)
            // Garder les dates récentes sans faire grossir indéfiniment les préférences.
            var volume = history.reduce(0) { $0 + $1.total }
            while history.count > 90 || volume > 24000 { volume -= history.removeFirst().total }
            state.history = history
        }
        advance(&state, plan:plan, known:known, weak:weak, now:now)
        data = state
        save()
    }

    // La séance qui attendra ce jour-là si l’app n’est pas ouverte d’ici là.
    func expected(on date:Date, known:Set<Int>, weak:Set<Int>) -> CourseDay? {
        guard let plan = settings else { return nil }
        if data.day == Calendar.current.startOfDay(for:date) { return today }
        var state = data
        advance(&state,plan:plan,known:known,weak:weak,now:date)
        return state.snapshot
    }

    // Une prévision possède sa propre copie du cycle. Consulter le calendrier ne
    // modifie ni les données enregistrées ni les cartes FSRS.
    struct Forecast {
        fileprivate var state: Record
        fileprivate var known: Set<Int>
        fileprivate var assumed = Set<Int>()
        fileprivate(set) var days: [Date:CourseDay]
    }

    func forecast(known:Set<Int>) -> Forecast {
        var days = [Date:CourseDay]()
        for day in data.history ?? [] { days[day.date] = day }
        if let day = today { days[day.date] = day }
        return Forecast(state:data,known:known,days:days)
    }

    func extend(_ forecast:inout Forecast, through end:Date, weak:Set<Int>) {
        guard let plan = forecast.state.settings else { return }
        let cal = Calendar.current
        while let date = forecast.state.day, date < end,
              let next = cal.date(byAdding:.day,value:1,to:date) {
            let scheduled = forecast.state.lesson + forecast.state.revision
            forecast.known.formUnion(forecast.state.lesson)
            forecast.assumed.formUnion(scheduled)
            forecast.state.reviewed.formUnion(scheduled)
            forecast.state.practiced.formUnion(scheduled)
            advance(&forecast.state,plan:plan,known:forecast.known,weak:weak,now:next,assumed:forecast.assumed)
            forecast.days[next] = forecast.state.snapshot
        }
    }

    private func advance(_ state:inout Record, plan:Curriculum, known:Set<Int>, weak:Set<Int>,
                         now:Date, assumed:Set<Int> = []) {
        let cal = Calendar.current, day = cal.startOfDay(for:now)
        let pending = state.revision.filter { !state.practiced.contains($0) }
        if !pending.isEmpty { state.pendingReview = pending }
        if state.day != nil { state.practiced.removeAll() }
        state.day = day
        state.lesson = []
        state.revision = []
        guard plan.includes(day) else { return }
        if state.cycle == nil || day >= plan.end(after:state.cycle ?? day) {
            if state.cycle != nil {
                state.pendingReview = known.subtracting(state.reviewed).sorted()
                state.reviewed.removeAll()
            }
            state.cycle = day
        }
        let end = plan.end(after:state.cycle ?? day)
        state.lesson = batch(keys.filter { !known.contains($0) },plan:plan)
        let remaining = known.subtracting(state.reviewed).subtracting(state.practiced)
        let late = Set(state.pendingReview)
        let horizon = nextDay(after:now,plan:plan)
        let cards = reviews?.cards ?? [:]
        var recall = [Int:Double]()
        // Ne pas répéter chaque jour une ancienne alerte après une réussite supposée.
        for key in known where cards[key] != nil && !assumed.contains(key) {
            recall[key] = reviews?.recall(key,at:horizon)
        }
        func priority(_ k:Int) -> (Int,Int,Double,Int) {
            (late.contains(k) ? 0 : 1, weak.contains(k) ? 0 : 1, recall[k] ?? 0.90, k)
        }
        let ordered = late.isEmpty && weak.isEmpty && recall.isEmpty
            ? remaining.sorted() : remaining.sorted { priority($0) < priority($1) }
        let span = max(1,cal.dateComponents([.day],from:day,to:end).day ?? 1)
        let weekday = cal.component(.weekday,from:day)
        var days = (span / 7) * plan.weekdays.count
        for offset in 0..<(span % 7) where plan.weekdays.contains((weekday-1+offset)%7+1) { days += 1 }
        days = max(1,days)
        let weight = ordered.reduce(0) { $0 + max(1,lines[$1]?.count ?? 1) }
        let target = (weight + days - 1) / days
        // Éviter qu’un arrondi ne laisse les derniers jours vides.
        let maximum = max(1,ordered.count - days + 1)
        var sum = 0
        for key in ordered.prefix(maximum) {
            if sum >= target { break }
            state.revision.append(key)
            sum += max(1,lines[key]?.count ?? 1)
        }
        // Les reprises supplémentaires ne retirent aucun verset du tour complet.
        let repeats = known.intersection(state.reviewed).subtracting(state.practiced).filter { key in
            guard let card = cards[key], let last = card.lastReview, last < day else { return false }
            return card.due < horizon && (recall[key] ?? 1) < 0.90
        }.sorted { priority($0) < priority($1) }
        let limit = max(1,target / 5)
        var allowance = limit
        for key in repeats {
            if allowance <= 0 { break }
            let size = max(1,lines[key]?.count ?? 1)
            if size > allowance && allowance != limit { continue }
            state.revision.append(key)
            allowance -= size
        }
    }

    func credit(_ key: Int) {
        guard settings != nil else { return }
        data.practiced.insert(key)
        data.reviewed.insert(key)
        save()
    }

    func reconcile(_ known: Set<Int>) {
        guard settings != nil else { return }
        data.reviewed.formIntersection(known)
        data.revision.removeAll { !known.contains($0) }
        let practiced = data.practiced
        data.lesson.removeAll { known.contains($0) && !practiced.contains($0) }
        save()
    }
}

extension Reader {
    func refreshCourse(now: Date = Date()) {
        course.refresh(known:study.memorized, weak:study.weakForReview,now:now)
    }

    func description(of keys: [Int]) -> String {
        guard let k = keys.first else { return "Terminé" }
        let p = Position.first(k)
        let count = zip(keys,keys.dropFirst()).prefix { $0.1 == $0.0 + 1 }.count
        let last = count > 0 ? "–\(p.verse+count)" : ""
        let extra = keys.count > count+1 ? "  +\(keys.count-count-1)" : ""
        return "\(corpus.chapters[p.chapter-1].name) \(p.verse)\(last)\(extra)"
    }
}

extension Curriculum.Unit {
    var presets: [Int] { self == .lines ? [3,8,15] : [1,3,5] }
    func label(_ n:Int) -> String {
        if self == .lines { return n == 1 ? "ligne" : "lignes" }
        return n == 1 ? "verset" : "versets"
    }
}

extension Curriculum {
    var cycleUnit:String {
        switch period {
        case .months: return "mois"
        case .weeks: return interval == 1 ? "semaine" : "semaines"
        case .days: return interval == 1 ? "jour" : "jours"
        }
    }
}
