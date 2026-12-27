import Foundation
import Observation
import FSRS

extension Position {
    var key: Int { Study.key(chapter, verse) }
    static func first(_ key: Int) -> Position { Position(chapter: key/1000, verse: key%1000, index: 0) }
    var order: Int { key * 1000 + index }
}

enum Feedback: String, CaseIterable {
    case chime = "Vibration et son", vibration = "Vibration", visual = "Repère visuel", pause = "Pause", silent = "Bilan uniquement"
    var vibrates: Bool { self == .chime || self == .vibration || self == .pause }
    var sounds: Bool { self == .chime || self == .pause }
}

enum FinishLine: String, CaseIterable {
    case verse = "Verset", page = "Page", hizb = "Hizb", chapter = "Sourate"
}

struct Drill: Equatable {
    let first, last: Position
    var exam = false
    var express = false
    var hide = true
    var cue = 0
    var courseTail: ArraySlice<ClosedRange<Int>>?
    func contains(_ p: Position) -> Bool { (first.order...last.order).contains(p.order) }
}

extension Reader {
    func drill(from key: Int, through end: Int) -> Drill? {
        let p = Position.first(key), q = Position.first(end)
        guard key <= end, corpus.mushaf.page(of: p) != nil, corpus.mushaf.page(of: q) != nil,
              let book = try? corpus.read(q.chapter) else { return nil }
        return Drill(first: p, last: Position(chapter: q.chapter, verse: q.verse,
                                               index: book.verse(q.verse).words.count - 1))
    }

    func boundary(_ limit: FinishLine, at selected: Position? = nil) -> Drill? {
        let position = selected ?? self.position
        guard let page = corpus.mushaf.page(of: position) else { return nil }
        let section = corpus.partitions.numbers(at: position)
        let first = Study.key(position.chapter, max(1, position.verse))
        switch limit {
        case .verse: return drill(from: first, through: first)
        case .chapter: return drill(from: first, through: Study.key(position.chapter, corpus.chapters[position.chapter-1].count))
        case .page:
            guard let end = corpus.mushaf.pages[page-1].last(where: { $0.position.verse > 0 }) else { return nil }
            return Drill(first: .first(first), last: end.position)
        case .hizb:
            guard let next = corpus.partitions.startOfHizb(section.hizb + 1) else {
                return drill(from: first, through: Study.key(114,6))
            }
            let last = next.verse > 1 ? next.key-1 : Study.key(next.chapter-1,corpus.chapters[next.chapter-2].count)
            return drill(from: first, through: last)
        }
    }

    func courseDrill(_ queue:ArraySlice<ClosedRange<Int>>) -> Drill? {
        guard let range = queue.first, var drill = drill(from:range.lowerBound,through:range.upperBound) else { return nil }
        drill.courseTail = queue.dropFirst()
        return drill
    }

    func nextCourseDrill(after current:Drill) -> Drill? {
        guard let tail = current.courseTail, !tail.isEmpty, let day = course.today,
              day.done.isSuperset(of:current.first.key...current.last.key) else { return nil }
        return courseDrill(tail)
    }

    func launch(_ drill: Drill) {
        pending = drill
        open(drill.first.chapter, at: drill.first)
        locator = nil
        if drill.exam || drill.hide { study.maskFromWord(drill.first) }
        else { study.mask(false, at: drill.first) }
    }

    func reviewGroups(express: Bool, now: Date = Date()) -> [Drill] {
        let known = study.memorized
        let log = study.reviews
        let weights = log.difficulties()
        let ranked = Dictionary(grouping: weights.keys, by: \.key).mapValues { keys in
            keys.compactMap { weights[$0] }.max() ?? 0
        }
        let keys = known.filter { express || (log.cards[$0]?.due ?? .distantPast) <= now }
            .sorted { a, b in
                let l = ranked[a] ?? 0, r = ranked[b] ?? 0
                if l != r { return l > r }
                let x = log.cards[a]?.due ?? .distantPast, y = log.cards[b]?.due ?? .distantPast
                return x == y ? a < b : x < y
            }
        var rest = Set(keys)
        var groups: [Drill] = []
        for key in keys where rest.contains(key) {
            var a = key, b = key
            rest.remove(key)
            while b-a+1 < study.groupSize && rest.remove(b+1) != nil { b += 1 }
            while b-a+1 < study.groupSize && rest.remove(a-1) != nil { a -= 1 }
            if var range = drill(from: a, through: b) {
                range.express = express
                groups.append(range)
            }
            if groups.count >= 12 { break }
        }
        return groups
    }
}

enum Grade: Int, Codable, CaseIterable {
    case again = 1, hard, good, easy
    var label: String { ["À reprendre","Difficile","Bien","Facile"][rawValue-1] }
}

struct Attempt {
    var started = Date()
    var evaluated = true
    var spoken: Set<Position> = []
    var hints: [Position:Int] = [:]
    var completed: Set<Int> = []
    var maskedComplete: Set<Int> = []
    var pauses: Set<Int> = []
    var masked: Set<Position> = []
    var errors: [String:ReviewItem] = [:]
    var exam = false
}

// Une séance qui traverse une limite de sourate donne un relevé par sourate.
// Les positions compactes permettent de recalculer la note après une suppression.
struct ChapterLog: Codable, Identifiable {
    let id: UUID
    let chapter: Int
    let date: Date
    let spoken: [Int]
    let issueIDs: [String]
    // Absent des relevés antérieurs à la version 0.3.27.
    let peeked: [Int]?
    let evaluated: Bool

    init(chapter: Int, attempt: Attempt) {
        id = UUID()
        self.chapter = chapter
        date = attempt.started
        evaluated = attempt.evaluated
        spoken = attempt.spoken.filter { $0.chapter == chapter && $0.verse > 0 }
            .map { $0.verse * 1000 + $0.index }.sorted()
        peeked = attempt.hints.keys.filter { $0.chapter == chapter && $0.verse > 0 }
            .map { $0.verse * 1000 + $0.index }.sorted()
        issueIDs = attempt.errors.values.filter { $0.position.chapter == chapter && $0.position.verse > 0 }
            .sorted { $0.position.order < $1.position.order }.map(\.id)
    }

    func summary(in atlas: Mushaf, issues: [String:ReviewItem]) -> ChapterSummary? {
        let words = Set(spoken.map { Position(chapter:chapter,verse:$0 / 1000,index:$0 % 1000) })
        let errors = issueIDs.compactMap { issues[$0] }
        let hints = Study.unaided(Set((peeked ?? []).map { Position(chapter:chapter,verse:$0 / 1000,index:$0 % 1000) }),issues:errors)
        let numbers = Set(words.map(\.verse) + errors.map { $0.position.verse } + hints.map(\.verse)).sorted()
        guard !numbers.isEmpty else { return nil }
        let metrics = Study.measure(in:atlas,spoken:words,issues:errors,peeked:hints)
        return ChapterSummary(id:id,date:date,verses:numbers,errors:errors,peeked:hints.sorted { $0.order < $1.order },
                              pages:metrics?.pages ?? 0,score:evaluated ? metrics : nil)
    }
}

struct ChapterSummary: Identifiable {
    let id: UUID
    let date: Date
    let verses: [Int]
    let errors: [ReviewItem]
    // Mots dévoilés, sans ceux déjà signalés.
    var peeked: [Position] = []
    let pages: Double
    let score: Study.SessionMetrics?
    var count: Int { errors.count + peeked.count }

    var rangeLabel: String {
        var groups: [String] = []
        var i = 0
        while i < verses.count {
            let first = verses[i]
            while i + 1 < verses.count && verses[i+1] == verses[i] + 1 { i += 1 }
            groups.append(first == verses[i] ? "\(first)" : "\(first)–\(verses[i])")
            i += 1
        }
        return (verses.count == 1 ? "Verset " : "Versets ") + groups.joined(separator:", ")
    }
}

struct Report: Codable {
    let date: Date
    let exam: Bool
    var errors: [ReviewItem]
    let completed: Set<Int>
    let hints: [Position:Int]
    let before: [Int:Card]
    var grades: [Int:Grade]
    var edited: Set<Int> = []
    var recurringPauses: Set<Int>?
}

// Un silence isolé peut être une respiration. Deux jours distincts sont requis.
private struct Fluency: Codable {
    var day: Date
    var paused: Bool
    var previousPaused = false
    mutating func record(day newDay:Date, paused newPause:Bool) {
        if day != newDay {
            previousPaused = paused
            day = newDay
            paused = newPause
        } else {
            paused = paused && newPause
        }
    }
}

struct ChapterMastery {
    let measured: Int
    let percent: Int
}

enum TrendPeriod: String, CaseIterable {
    case week = "Semaine", month = "Mois", year = "Année", all = "Tout"
    func start(at now:Date, calendar:Calendar = .current) -> Date {
        let day = calendar.startOfDay(for:now)
        switch self {
        case .week: return calendar.date(byAdding:.day,value:-6,to:day) ?? day
        case .month: return calendar.date(byAdding:.month,value:-1,to:day) ?? day
        case .year: return calendar.date(byAdding:.year,value:-1,to:day) ?? day
        case .all: return .distantPast
        }
    }
}

struct TrendPoint: Identifiable {
    let session: ChapterSummary
    let index: Int
    let value: Double
    let average: Double?
    var id: UUID { session.id }

    static func series(_ sessions:[ChapterSummary], period:TrendPeriod, accuracy:Bool, now:Date = Date()) -> [TrendPoint] {
        let start = period.start(at:now)
        var points = [TrendPoint]()
        for session in sessions where session.date >= start && session.date <= now {
            guard let score = session.score else { continue }
            let value = accuracy ? score.precisionPercent : score.errorsPerPage
            let average = points.count < 4 ? nil : (points.suffix(4).reduce(value) { $0 + $1.value } / 5)
            points.append(TrendPoint(session:session,index:points.count,value:value,average:average))
        }
        return points
    }
}

struct ObservationPoint: Codable {
    let date: Date
    let hint: Int
    var mistakes: [String]
    let heard: Bool
    var value: Double { !mistakes.isEmpty ? 1 : (hint == 2 ? 0.75 : (hint == 1 ? 0.4 : 0)) }
}

@Observable final class Revisions {
    private struct Storage: Codable {
        var cards: [Int:Card] = [:]
        var samples: [Position:[ObservationPoint]] = [:]
        var last: Report?
        var chapters: [Int:[ChapterLog]]?
        var fluency: [Int:Fluency]?
    }
    private var data: Storage
    private let defaults: UserDefaults
    private let file: URL?
    private let scheduler = FSRS(parameters: .init(requestRetention: 0.90, w: FSRSDefaults.defaultWv6, enableFuzz: false))
    private(set) var saveFailed = false
    var last: Report? { data.last }
    func logs(for chapter:Int) -> [ChapterLog] { data.chapters?[chapter] ?? [] }
    var sessions: [Date] { Array(Set((data.chapters ?? [:]).values.joined().map(\.date))) }
    static func reads(_ bytes: Data) -> Bool { (try? JSONDecoder().decode(Storage.self, from: bytes)) != nil }
    var cards: [Int:Card] { data.cards }
    func samples(_ p: Position) -> [ObservationPoint] { data.samples[p] ?? [] }

    // Même courbe d'oubli et mêmes paramètres que la planification des cartes.
    func recall(_ key:Int, at date:Date) -> Double? {
        guard let card = data.cards[key], card.lastReview != nil, card.stability > 0 else { return nil }
        let value = scheduler.getRetrievability(card:card,now:date).number
        return value.isFinite ? min(1,max(0,value)) : nil
    }

    func mastery(_ chapter:Chapter, known:Set<Int>, now:Date = Date()) -> ChapterMastery? {
        // À l'instant d'une révision, même une carte ratée aurait un rappel de 100 %.
        let horizon = now.addingTimeInterval(86400)
        let scores = (1...chapter.count).compactMap { verse -> Double? in
            let key = Study.key(chapter.id,verse)
            guard known.contains(key), data.fluency?[key] != nil else { return nil }
            return recall(key,at:horizon)
        }
        guard !scores.isEmpty else { return nil }
        let average = scores.reduce(0,+) / Double(scores.count)
        return ChapterMastery(measured:scores.count,percent:Int((average * 100).rounded()))
    }

    init(_ defaults: UserDefaults) {
        self.defaults = defaults
        file = Journal.verses.file(for: defaults)
        let bytes = file.flatMap { try? Data(contentsOf: $0) } ?? defaults.data(forKey: Journal.verses.rawValue)
        data = bytes.flatMap { try? JSONDecoder().decode(Storage.self, from: $0) } ?? Storage()
    }

    func difficulties() -> [Position:Double] {
        var result: [Position:Double] = [:]
        for (p, points) in data.samples {
            var weight = 1.0, sum = 0.0, total = 0.0
            for point in points.reversed() {
                sum += point.value * weight
                total += weight
                weight *= 0.72
            }
            if total > 0 && sum / total >= 0.12 { result[p] = sum / total }
        }
        return result
    }

    @discardableResult
    func finish(_ attempt: Attempt, known: Set<Int>, now: Date = Date()) -> Bool {
        let errors = attempt.errors.values.sorted { $0.position.order < $1.position.order }
        guard !attempt.spoken.isEmpty || !errors.isEmpty else { return false }
        let touched = Set(attempt.spoken.filter { $0.verse > 0 }.map(\.chapter) + attempt.hints.keys.map(\.chapter)
                          + errors.filter { $0.position.verse > 0 }.map { $0.position.chapter })
        if data.chapters == nil { data.chapters = [:] }
        for chapter in touched {
            data.chapters?[chapter,default:[]].append(ChapterLog(chapter:chapter,attempt:attempt))
        }
        let mistakes = Dictionary(grouping: errors.filter { !$0.kind.vocalization }, by: \.position)
        var recurring = Set<Int>()
        let points: Set<Position> = attempt.evaluated ? attempt.masked.union(attempt.hints.keys) : []
        if attempt.evaluated {
            let day = Calendar.current.startOfDay(for:now)
            if data.fluency == nil { data.fluency = [:] }
            for key in attempt.maskedComplete where known.contains(key) {
                let paused = attempt.pauses.contains(key)
                var entry = data.fluency?[key] ?? Fluency(day:day,paused:paused)
                entry.record(day:day,paused:paused)
                data.fluency?[key] = entry
                if entry.paused && entry.previousPaused { recurring.insert(key) }
            }
        }
        var grades: [Int:Grade] = [:]
        var before: [Int:Card] = [:]
        for p in points {
            let item = ObservationPoint(date: now, hint: attempt.hints[p] ?? 0,
                                        mistakes: (mistakes[p] ?? []).map(\.id), heard: attempt.spoken.contains(p))
            guard item.heard || item.value > 0 else { continue }
            data.samples[p] = Array((samples(p) + [item]).suffix(12))
            let k = p.key
            guard known.contains(k), attempt.maskedComplete.contains(k) || item.value > 0 else { continue }
            let grade: Grade = item.value >= 0.75 ? .again : (item.value > 0 || recurring.contains(k) ? .hard : .good)
            if let previous = grades[k], previous.rawValue <= grade.rawValue { continue }
            grades[k] = grade
            before[k] = data.cards[k] ?? FSRSDefaults().createEmptyCard(now: now)
        }
        data.last = Report(date: now, exam: attempt.exam, errors: errors, completed: attempt.completed,
                           hints: attempt.hints, before: before, grades: grades, recurringPauses:recurring)
        for (key, grade) in grades { schedule(key, grade) }
        save()
        return true
    }

    private func schedule(_ key: Int, _ grade: Grade) {
        guard let report = data.last, let card = report.before[key], let rating = Rating(rawValue: grade.rawValue),
              let updated = try? scheduler.next(card: card, now: report.date, grade: rating).card else { return }
        data.cards[key] = updated
        data.last?.grades[key] = grade
    }

    func adjust(_ key: Int, _ grade: Grade) {
        guard data.last?.before[key] != nil else { return }
        schedule(key, grade)
        data.last?.edited.insert(key)
        save()
    }

    func remove(_ item: ReviewItem) {
        let p = item.position
        var entries = samples(p)
        for i in entries.indices { entries[i].mistakes.removeAll { $0 == item.id } }
        data.samples[p] = entries.filter { $0.heard || $0.value > 0 }
        if var report = data.last, report.errors.contains(where: { $0.id == item.id }) {
            report.errors.removeAll { $0.id == item.id }
            let k = p.key
            if !report.edited.contains(k), let old = report.before[k],
               !report.errors.contains(where: { $0.position.key == k && !$0.kind.vocalization }) {
                let help = report.hints.filter { $0.key.key == k }.values.max() ?? 0
                if help == 0 && !report.completed.contains(k) {
                    data.cards[k] = old
                    report.grades[k] = nil
                } else {
                    report.grades[k] = help == 2 ? .again : (help == 1 || report.recurringPauses?.contains(k) == true ? .hard : .good)
                }
            }
            data.last = report
            if let grade = report.grades[k] { schedule(k,grade) }
        }
        save()
    }

    private func save() {
        do {
            let encoded = try JSONEncoder().encode(data)
            if let file { try encoded.write(to: file, options: .atomic) }
            else { defaults.set(encoded, forKey: Journal.verses.rawValue) }
            saveFailed = false
        } catch { saveFailed = true }
    }
}
