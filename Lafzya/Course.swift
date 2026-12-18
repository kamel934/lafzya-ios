import Foundation
import Observation

enum ReaderMode: String, CaseIterable {
    case listen = "Écouter", recite = "Réciter", test = "Test"
    var symbol: String {
        switch self { case .listen: return "headphones"; case .recite: return "mic.fill"; case .test: return "target" }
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

@Observable final class Course {
    private struct Record: Codable {
        var settings: Curriculum?
        var cycle: Date?
        var reviewed = Set<Int>()
        var day: Date?
        var lesson = [Int]()
        var revision = [Int]()
        var practiced = Set<Int>()
        var pendingReview = [Int]()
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
        if let day = old.day, Calendar.current.isDate(day,inSameDayAs:now) {
            data.practiced = old.practiced
            data.reviewed = old.practiced
        }
        keys = plan.target(corpus)
        refresh(known: known,weak: weak,now: now)
    }

    private func save() { defaults.set(try? JSONEncoder().encode(data),forKey:"course.v1") }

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

    func refresh(known: Set<Int>, weak: Set<Int>, now: Date = Date()) {
        guard let plan = settings else { return }
        let cal = Calendar.current, day = cal.startOfDay(for:now)
        guard data.day != day else { return }
        if !revision.isEmpty { data.pendingReview = revision }
        if data.day != nil { data.practiced.removeAll() }
        data.day = day
        data.lesson = []
        data.revision = []
        guard plan.includes(day) else { save(); return }
        if data.cycle == nil || day >= (cycleEnd ?? day) {
            if data.cycle != nil {
                let carried = known.subtracting(data.reviewed)
                data.pendingReview = carried.sorted()
                data.reviewed.removeAll()
            }
            data.cycle = day
        }
        let fresh = keys.filter { !known.contains($0) }
        data.lesson = batch(fresh,plan:plan)
        let remaining = known.subtracting(data.reviewed).subtracting(data.practiced)
        let late = Set(data.pendingReview)
        // Si on attend la prochaine journée autorisée, quels versets risquent d'être oubliés ?
        let horizon = nextDay(after:now,plan:plan)
        let cards = reviews?.cards ?? [:]
        var forecast = [Int:Double]()
        for key in known where cards[key] != nil {
            forecast[key] = reviews?.recall(key,at:horizon)
        }
        // Les acquis déclarés sans historique sont placés au seuil de rétention.
        func priority(_ k:Int) -> (Int,Int,Double,Int) {
            (late.contains(k) ? 0 : 1, weak.contains(k) ? 0 : 1, forecast[k] ?? 0.90, k)
        }
        let ordered = remaining.sorted { priority($0) < priority($1) }
        var date = day, days = 1
        while let end = cycleEnd {
            date = nextDay(after:date,plan:plan)
            if date >= end { break }
            days += 1
        }
        let weight = ordered.reduce(0) { $0 + max(1,lines[$1]?.count ?? 1) }
        let target = (weight + days - 1) / days
        var sum = 0
        for key in ordered {
            if sum >= target { break }
            data.revision.append(key)
            sum += max(1,lines[key]?.count ?? 1)
        }
        // Une reprise ne remplace jamais un verset du tour complet. Limiter le
        // supplément à un cinquième du volume du jour, ou un seul verset long.
        let repeats = known.intersection(data.reviewed).subtracting(data.practiced).filter { key in
            guard let card = cards[key], let last = card.lastReview, last < day else { return false }
            return card.due < horizon && (forecast[key] ?? 1) < 0.90
        }.sorted { priority($0) < priority($1) }
        let limit = max(1,target / 5)
        var allowance = limit
        for key in repeats {
            if allowance <= 0 { break }
            let size = max(1,lines[key]?.count ?? 1)
            if size > allowance && allowance != limit { continue }
            data.revision.append(key)
            allowance -= size
        }
        save()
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
        data.lesson.removeAll { known.contains($0) && !data.practiced.contains($0) }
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
