import Foundation
import Observation

// Vert à 100 %, jaune vers 98, orange vers 97, rouge à 96 % et en dessous.
// Sur une page de 125 mots, chaque mot manqué avance d’un cran.
struct RateTint: Equatable {
    let fill: Int
    let text: Int

    private static let stops: [Double] = [100, 99.2, 98.4, 97.6, 96.8, 96]
    private static let day = [0x5EDB81, 0xB2E15A, 0xF7D731, 0xFFB935, 0xFF9044, 0xF75D57]
    private static let dark = [0x4FBF6E, 0x99C24A, 0xD7BA23, 0xE0A129, 0xE47B30, 0xE54C48]

    init?(percent: Double?, night: Bool) {
        guard let percent, percent.isFinite else { return nil }
        let stops = Self.stops, colors = night ? Self.dark : Self.day
        let value = min(100, max(96, percent))
        let i = min(stops.count - 2, stops.lastIndex { value <= $0 } ?? 0)
        fill = Self.blend(colors[i], colors[i+1], (stops[i] - value) / (stops[i] - stops[i+1]))
        text = night ? 0x170812 : 0x2A1426
    }

    // Le mélange passe par OKLab. En RVB, le milieu entre le vert et le jaune serait terne.
    private static func blend(_ a: Int, _ b: Int, _ t: Double) -> Int {
        let p = lab(a), q = lab(b)
        let L = p.0 + (q.0 - p.0) * t, A = p.1 + (q.1 - p.1) * t, B = p.2 + (q.2 - p.2) * t
        let l = pow(L + 0.3963377774 * A + 0.2158037573 * B, 3)
        let m = pow(L - 0.1055613458 * A - 0.0638541728 * B, 3)
        let s = pow(L - 0.0894841775 * A - 1.2914855480 * B, 3)
        let red = channel(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s)
        let green = channel(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s)
        let blue = channel(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)
        return red << 16 | green << 8 | blue
    }

    private static func lab(_ rgb: Int) -> (Double, Double, Double) {
        func linear(_ shift: Int) -> Double {
            let c = Double((rgb >> shift) & 255) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let r = linear(16), g = linear(8), b = linear(0)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }

    private static func channel(_ x: Double) -> Int {
        let c = min(1, max(0, x))
        return Int((255 * (c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055)).rounded())
    }
}

struct Echo: Codable, Identifiable {
    let chapter, verse: Int
    let left, right: [Int]
    var id: String { "\(chapter):\(verse)" }
}

enum Slip: String, Codable {
    case wrong = "wrong_word", omitted = "omitted_word", added = "added_word"
    case foreign = "wrong_surah"
    case skipped = "skipped_passage", vowel = "short_vowel"
    case doubling = "missing_shadda", length = "madd_natural"

    case longVowel = "long_vowel", vowelDuration = "vowel_length", consonant
    case ghunna, tafkheem, qalqalah

    var title: String {
        switch self {
        case .wrong: return "Mot différent"
        case .omitted: return "Mot oublié"
        case .added: return "Mot ajouté"
        case .foreign: return "Autre sourate"
        case .skipped: return "Passage sauté"
        case .vowel: return "Voyelle brève"
        case .doubling: return "Chadda"
        case .length: return "Allongement"
        case .longVowel: return "Voyelle longue"
        case .vowelDuration: return "Durée de la voyelle"
        case .consonant: return "Articulation des lettres"
        case .ghunna: return "Nasalisation (ghunna)"
        case .tafkheem: return "Emphase (tafkheem)"
        case .qalqalah: return "Rebond (qalqalah)"
        }
    }

    var vocalization: Bool {
        switch self {
        case .wrong, .omitted, .added, .foreign, .skipped: return false
        default: return true
        }
    }

    static func classify(_ raw: String, expected: String?, heard: String?) -> Slip? {
        if raw.hasPrefix("consonant_") { return .consonant }
        guard raw == "wrong_word", let a = expected, let b = heard,
              !a.isEmpty, a.unicodeScalars.count == b.unicodeScalars.count else { return Slip(rawValue: raw) }
        let changes = zip(a.unicodeScalars,b.unicodeScalars).filter { $0 != $1 }
        let vowels = Set("aiuَُِ".unicodeScalars)
        if !changes.isEmpty && changes.allSatisfy({ vowels.contains($0.0) && vowels.contains($0.1) }) {
            return .vowel
        }
        return .wrong
    }
}

struct ReviewItem: Codable, Identifiable {
    let id: String
    let position: Position
    let kind: Slip
    let date: Date
    let manual: Bool
    var vowelDetail: String? = nil

    static func difference(_ expected: String?, _ heard: String?) -> String? {
        guard let a = expected, let b = heard, a.unicodeScalars.count == b.unicodeScalars.count else { return nil }
        let names = ["a":"fatḥa", "i":"kasra", "u":"ḍamma", "َ":"fatḥa", "ِ":"kasra", "ُ":"ḍamma"]
        let changes = zip(a.unicodeScalars, b.unicodeScalars).filter { $0 != $1 }
        guard changes.count == 1, let pair = changes.first else { return nil }
        if (0x0621...0x064A).contains(pair.0.value), (0x0621...0x064A).contains(pair.1.value) {
            return "Lettre attendue « \(pair.0) » · son proche de « \(pair.1) »"
        }
        guard let goal = names[String(pair.0)], let guess = names[String(pair.1)] else { return nil }
        return "\(goal.capitalized) attendue · \(guess) possible"
    }
}

private extension Verse {
    var arabicLetterCount: Int {
        words.reduce(0) { sum, word in
            sum + word.arabic.unicodeScalars.filter { $0.properties.generalCategory == .otherLetter }.count
        }
    }
}

struct RecitationTotals: Codable {
    struct Daily: Codable {
        let date: Date
        var completed = 0
        var letters = 0
    }

    // Champs facultatifs pour conserver les statistiques enregistrées avant la version 0.1.4.
    private var letterCount: Int?
    private var day: Daily?
    var letters: Int { letterCount ?? 0 }
    var today: Daily { daily(at: Date()) }

    func daily(at date: Date) -> Daily {
        guard let day, Calendar.current.isDate(day.date, inSameDayAs: date) else { return Daily(date: date) }
        return day
    }

    // L’ancien format identifiait les versets récités, sans dater ni détailler les répétitions.
    fileprivate mutating func restoreLetters(from corpus: Corpus) {
        guard letterCount == nil else { return }
        var count = 0
        for (chapter, keys) in Dictionary(grouping: unique, by: { $0 / 1000 }) {
            guard let book = try? corpus.read(chapter) else { continue }
            for key in keys {
                let verse = key % 1000
                if verse > 0 && verse <= book.chapter.count { count += book.verse(verse).arabicLetterCount }
            }
        }
        letterCount = count
    }

    fileprivate mutating func record(_ verse: Verse, in chapter: Int, at date: Date = Date()) {
        let count = verse.arabicLetterCount
        var current = daily(at: date)
        current.completed += 1
        current.letters += count
        day = current
        completed += 1
        letterCount = letters + count
        unique.insert(Study.key(chapter, verse.id))
    }

    var unique: Set<Int> = []
    var completed = 0
    var seconds: Double = 0
}

enum Reveal { case word, verse }

@Observable final class Study {
    private(set) var totals: RecitationTotals
    private var lastTime: Double = 0
    private var resuming = false
    private var counted: Position?

    // Seul follow() avance ce repère. Un indice ou un changement de sélection ne le déplace pas.
    var lastMaskedWord: Position? {
        masked && inSession && !exam ? counted : nil
    }

    private var coverage: [Int: Set<Int>] = [:]
    private var lastSave: Double = 0

    private func persistTotals() {
        defaults.set(try? JSONEncoder().encode(totals), forKey: "study.totals")
        lastSave = totals.seconds
    }

    let reviews: Revisions
    let course: Course
    private var corrected: Set<String>
    var unresolved: [ReviewItem] { history.filter { !corrected.contains($0.id) } }
    var spoken: Set<Position> { attempt.spoken }
    var sessionErrors: [ReviewItem] { Array(attempt.errors.values) }
    var completedHidden: Set<Int> { attempt.maskedComplete }

    struct SessionMetrics {
        var pages: Double = 0
        var errors = 0
        let errorsPerPage: Double
        let correct: Int
        let evaluated: Int
        var precisionPercent: Double {
            guard evaluated > 0 else { return 0 }
            let tenths = (Double(correct) * 1000 / Double(evaluated)).rounded()
            return correct == evaluated ? 100 : min(99.9, tenths / 10)
        }
        var percent: Int {
            let rounded = Int((Double(correct) * 100 / Double(evaluated)).rounded())
            return correct == evaluated ? 100 : min(99, rounded)
        }
    }

    // Une page partielle pèse sa fraction de mots évalués. Plusieurs fautes
    // peuvent concerner un mot, mais il ne perd qu'une fois son crédit.
    func sessionMetrics(in atlas: Mushaf) -> SessionMetrics? {
        guard visibleSessionErrors != nil else { return nil }
        return Self.measure(in:atlas,spoken:attempt.spoken,issues:Array(attempt.errors.values),peeked:Set(attempt.hints.keys))
    }

    // Un mot dévoilé compte comme une erreur, une seule fois s’il est aussi signalé.
    static func unaided(_ peeked:Set<Position>, issues:[ReviewItem]) -> Set<Position> {
        guard !peeked.isEmpty else { return [] }
        let words = Set(issues.map(\.position)), verses = Set(issues.filter { $0.kind == .skipped }.map(\.position.key))
        return peeked.filter { $0.verse > 0 && !words.contains($0) && !verses.contains($0.key) }
    }

    func liveSummary(for chapter:Int, in atlas:Mushaf) -> ChapterSummary? {
        guard visibleSessionErrors != nil else { return nil }
        return ChapterLog(chapter:chapter,attempt:attempt).summary(in:atlas,issues:attempt.errors)
    }

    func chapterHistory(_ chapter:Int, in atlas:Mushaf) -> [ChapterSummary] {
        let issues = Dictionary(history.filter { $0.position.chapter == chapter }.map { ($0.id,$0) },
                                uniquingKeysWith: { first,_ in first })
        return reviews.logs(for:chapter).compactMap { $0.summary(in:atlas,issues:issues) }
    }

    static func measure(in atlas:Mushaf, spoken:Set<Position>, issues:[ReviewItem], peeked:Set<Position> = []) -> SessionMetrics? {
        let helped = unaided(peeked,issues:issues)
        var failed = helped
        for issue in issues {
            let p = issue.position
            if issue.kind == .skipped {
                var i = p.index
                while true {
                    let word = Position(chapter:p.chapter,verse:p.verse,index:i)
                    guard atlas.page(of:word) != nil else { break }
                    failed.insert(word)
                    i += 1
                }
            } else { failed.insert(p) }
        }
        var counts: [Int:Int] = [:]
        var total = 0, correct = 0
        for p in spoken.union(failed) where p.verse > 0 {
            guard let page = atlas.page(of:p) else { continue }
            counts[page-1, default:0] += 1
            total += 1
            if !failed.contains(p) { correct += 1 }
        }
        guard total > 0 else { return nil }
        let pages = counts.reduce(0.0) { $0 + Double($1.value) / Double(max(1,atlas.verseWordCounts[$1.key])) }
        let errors = issues.count + helped.count
        return SessionMetrics(pages:pages, errors:errors, errorsPerPage:Double(errors)/pages, correct:correct, evaluated:total)
    }

    var visibleSessionErrors: Int? {
        inSession && !exam && feedback != .silent && checks
            ? attempt.errors.count + Self.unaided(Set(attempt.hints.keys),issues:Array(attempt.errors.values)).count : nil
    }

    func errorMarks(show: Bool) -> ErrorMarks {
        guard show, !exam else { return ErrorMarks() }
        var marks = ErrorMarks()
        marks.peeked = peeked
        for issue in unresolved {
            let recent = issue.id.hasPrefix(session + "/")
            if recent && feedback == .silent && inSession { continue }
            marks.insert(issue, recent: recent)
        }
        if temporary && inSession && feedback != .silent {
            for issue in attempt.errors.values { marks.insert(issue, recent:true) }
        }
        return marks
    }

    private func settleErrors() {
        guard checks else { return }
        let current = Set(attempt.errors.values.map(\.position))
        let failed = Set(current.map(\.key)), helped = Set(attempt.hints.keys.map(\.key))
        for item in unresolved where !attempt.errors.keys.contains(item.id) {
            if item.kind.vocalization && !vowels { continue }
            let p = item.position
            let whole = item.kind == .skipped || item.kind == .foreign
            if whole ? (attempt.completed.contains(p.key) && !helped.contains(p.key) && !failed.contains(p.key))
                     : (attempt.spoken.contains(p) && attempt.hints[p] == nil && !current.contains(p) && !attempt.errors.values.contains { $0.position.key == p.key && $0.kind == .skipped }) {
                corrected.insert(item.id)
            }
        }
        defaults.set(Array(corrected),forKey:"study.corrected")
    }

    private var attempt = Attempt()
    private var inSession = false
    private var temporary = false
    private var pendingHints: [Position:Int] = [:]
    // Dévoilés avant d’ouvrir le micro : seuls ceux du verset récité compteront.
    private var early = Set<Position>()
    // Les mots dévoilés restent en brun sur la page, même quand le bilan s’affiche.
    private(set) var peeked = Set<Position>()
    private var firstLock = false
    private var anchor: Position?
    private var maskedCoverage = Set<Position>()
    private(set) var exam = false
    var feedback: Feedback { didSet { defaults.set(feedback.rawValue, forKey: "study.feedback") } }
    var groupSize: Int { didSet { defaults.set(groupSize, forKey: "study.group") } }

    // Le résultat reste dans la barre après l’arrêt du micro, jusqu’au prochain déplacement.
    struct Outcome: Equatable {
        let verses: Int
        let errors: Int
        let seconds: Int
        let errorsPerPage: Double
        let precisionPercent: Double

        // Même écriture que le chronomètre affiché pendant la récitation.
        var clock: String {
            seconds >= 3600 ? String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
                            : String(format: "%d:%02d", seconds / 60, seconds % 60)
        }
        var title: String { "\(verses) " + (verses > 1 ? "versets récités" : "verset récité") + " en \(clock)" }
    }
    private(set) var outcome: Outcome?
    func clearOutcome() { if outcome != nil { outcome = nil } }

    private func recap(in atlas: Mushaf) -> Outcome? {
        guard !temporary, let score = sessionMetrics(in: atlas) else { return nil }
        return Outcome(verses: Set(attempt.spoken.map(\.key)).count, errors: score.errors,
                       seconds: max(0, Int(Date().timeIntervalSince(attempt.started))),
                       errorsPerPage: score.errorsPerPage, precisionPercent: score.precisionPercent)
    }

    @discardableResult
    func finishSession(in atlas: Mushaf? = nil) -> Bool {
        outcome = atlas.flatMap { recap(in: $0) }
        if inSession && !temporary { settleErrors() }
        let saved = inSession && !temporary && reviews.finish(attempt, known: memorized)
        inSession = false
        temporary = false
        exam = false
        attempt = Attempt()
        maskedCoverage = []
        persistTotals()
        lastTime = 0
        resuming = false
        counted = nil
        coverage.removeAll()
        return saved
    }
    private let defaults: UserDefaults
    private(set) var memorized: Set<Int>
    private(set) var history: [ReviewItem]
    private(set) var masked = false
    private(set) var revealed: Set<Position> = []
    private(set) var prompt: Position?
    private(set) var latest: ReviewItem?
    private(set) var flagged: Set<Position> = []
    private var previous: Position?
    private var session = UUID().uuidString
    var checks: Bool { didSet { defaults.set(checks, forKey: "study.checks") } }
    var vowels: Bool { didSet { defaults.set(vowels, forKey: "study.vowels") } }
    var hideMeaning: Bool { didSet { defaults.set(hideMeaning, forKey: "study.hideMeaning") } }

    init(defaults: UserDefaults, corpus: Corpus) {
        self.defaults = defaults
        let log = Revisions(defaults)
        course = Course(defaults:defaults,corpus:corpus,reviews:log)
        corrected = Set(defaults.stringArray(forKey:"study.corrected") ?? [])
        reviews = log
        feedback = Feedback(rawValue: defaults.string(forKey: "study.feedback") ?? "") ?? .chime
        groupSize = min(15, max(1, defaults.object(forKey: "study.group") as? Int ?? 5))
        var saved = (try? JSONDecoder().decode(RecitationTotals.self, from: defaults.data(forKey: "study.totals") ?? Data())) ?? RecitationTotals()
        saved.restoreLetters(from: corpus)
        totals = saved
        checks = defaults.object(forKey: "study.checks") as? Bool ?? true
        vowels = defaults.object(forKey: "study.vowels") as? Bool ?? true
        hideMeaning = defaults.bool(forKey: "study.hideMeaning")
        memorized = Set(defaults.array(forKey: "study.verses") as? [Int] ?? [])
        history = (try? JSONDecoder().decode([ReviewItem].self,
            from: defaults.data(forKey: "study.history") ?? Data())) ?? []
    }

    static func key(_ chapter: Int, _ verse: Int) -> Int { chapter * 1000 + verse }
    func known(_ chapter: Int, _ verse: Int) -> Bool { memorized.contains(Self.key(chapter, verse)) }
    func count(_ chapter: Chapter) -> Int {
        (1...chapter.count).filter { known(chapter.id, $0) }.count
    }

    func replaceKnown(_ keys: Set<Int>) {
        memorized = keys
        course.reconcile(keys)
        defaults.set(Array(keys),forKey:"study.verses")
    }

    func setKnown(_ chapter: Chapter, _ known: Bool, verse: Int? = nil) {
        let start = verse ?? 1, end = verse ?? chapter.count
        guard start > 0, end <= chapter.count else { return }
        for n in start...end {
            let key = Self.key(chapter.id, n)
            if known { memorized.insert(key) } else { memorized.remove(key) }
        }
        course.reconcile(memorized)
        defaults.set(Array(memorized), forKey: "study.verses")
    }

    func mask(_ enabled: Bool, at p: Position) {
        clearOutcome()
        masked = enabled
        reset(at: p)
    }

    func maskDuringRecitation(at p: Position, in book: Reading) {
        mask(true, at: p)
        previous = p
        prompt = advance(from: p, in: book)
    }

    func reset(at p: Position) {
        revealed = []
        maskedCoverage = []
        pendingHints = [:]
        early = []
        peeked.formIntersection(attempt.hints.keys)
        anchor = nil
        previous = nil
        flagged = []
        latest = nil
        prompt = masked ? Position(chapter: p.chapter, verse: max(1,p.verse), index: 0) : nil
    }

    func maskFromWord(_ p: Position) {
        mask(true, at: p)
        if p.verse > 0 { anchor = p; prompt = p }
    }

    func begin(at p: Position, exam: Bool = false, temporary: Bool = false) {
        finishSession()
        session = UUID().uuidString
        inSession = true
        course.refresh(known:memorized,weak:weakForReview)
        self.temporary = temporary
        attempt.started = Date()
        attempt.evaluated = checks
        self.exam = exam
        attempt.exam = exam
        if exam { maskFromWord(p) }
        early = Set(pendingHints.keys)
        peeked = early
        firstLock = true
        flagged = []
        latest = nil
    }

    func giveCue(_ drill: Drill, in book: Reading) {
        guard inSession, !exam, drill.cue > 0, book.contains(drill.first) else { return }
        for i in 0..<drill.cue {
            let p = Position(chapter: drill.first.chapter, verse: drill.first.verse, index: i)
            guard book.contains(p) else { break }
            revealed.insert(p)
            prompt = advance(from: p, in: book)
        }
    }

    func nextExercise(_ p: Position) {
        lastTime = 0
        resuming = false
        counted = nil
        coverage.removeAll()
        session = UUID().uuidString
        firstLock = true
        maskFromWord(p)
    }

    var weakForReview: Set<Int> {
        Set(unresolved.filter { !$0.kind.vocalization }.map { $0.position.key })
    }

    func resetVoiceTiming() { resuming = true }

    private func advance(from p: Position, in book: Reading) -> Position? {
        guard book.contains(p) else { return nil }
        if p == book.last {
            return p.chapter < 114 ? Position(chapter: p.chapter + 1, verse: 1, index: 0) : nil
        }
        return book.position(at: book.distance(p) + 1)
    }

    // Le contexte avant le premier mot suivi reste visible, sans crédit de mémorisation.
    func concealed(on page: [WordRegion]) -> Set<Position> {
        guard masked else { return [] }
        if exam, let anchor {
            return Set(page.map(\.position).filter { $0.order >= anchor.order }).subtracting(revealed)
        }
        return Set(page.map(\.position).filter { word in
            if let previous { return word.order > previous.order }
            if let anchor { return word.order >= anchor.order }
            return true
        }).subtracting(revealed)
    }

    func reveal(_ choice: Reveal, in book: Reading) {
        guard masked, !exam, let p = prompt, book.contains(p) else { return }
        // Le contexte avant l’indice reste lisible, sans compter comme aide ni récitation.
        if anchor == nil { anchor = p }
        let end = choice == .verse ? book.verse(p.verse).words.count - 1 : p.index
        for i in p.index...end {
            let q = Position(chapter: p.chapter, verse: p.verse, index: i)
            revealed.insert(q)
            peeked.insert(q)
            // Le niveau 1 est réservé aux anciens indices dans les bilans enregistrés.
            if inSession && !firstLock { attempt.hints[q] = 2 }
            else { pendingHints[q] = 2 }
        }
        prompt = advance(from: Position(chapter: p.chapter, verse: p.verse, index: end), in: book)
    }

    // Les fenêtres du moteur se recouvrent. Seuls les mots de la fenêtre reconnue
    // sont crédités, jamais une plage entre deux positions éloignées.
    func follow(_ p: Position, spanStart: Position?, in book: Reading, timeMs: Double = 0) {
        guard inSession, p.verse > 0, book.contains(p), p != counted else { return }
        if firstLock {
            if masked && !exam && prompt?.key != p.key && previous?.key != p.key && !revealed.contains(p) {
                reset(at: p)
            }
            attempt.hints.merge(pendingHints.filter { $0.key.key == p.key || $0.key.key == spanStart?.key || !early.contains($0.key) },
                                uniquingKeysWith: max)
            pendingHints = [:]
            early = []
            peeked = Set(attempt.hints.keys)
            firstLock = false
        }
        if resuming && timeMs > 0 {
            lastTime = timeMs
            resuming = false
        } else if !temporary && timeMs > lastTime {
            if masked, lastTime > 0, let old = counted, old.key == p.key, p.index == old.index + 1,
               (4000..<12000).contains(timeMs - lastTime) {
                attempt.pauses.insert(p.key)
            }
            // Les longues périodes sans progression ne sont pas assimilées à de la récitation.
            totals.seconds += min(3, (timeMs - lastTime) / 1000)
            lastTime = timeMs
        }
        let end = book.distance(p)
        var start = end
        if let first = spanStart, book.contains(first), first.verse > 0 {
            let lower = book.distance(first)
            if lower <= end {
                if let old = counted, book.contains(old) {
                    let oldIndex = book.distance(old)
                    if oldIndex < end && end - oldIndex <= 8 { start = max(lower, oldIndex + 1) }
                    else if oldIndex >= end && first.verse == p.verse && end - lower < 8 { start = lower }
                } else if end - lower < 8 { start = lower }
            }
        }
        if let old = counted, old.chapter != p.chapter || old.order > p.order && old.key != p.key {
            coverage.removeAll()
            maskedCoverage.removeAll()
        }
        var completed = false
        for i in start...end {
            let item = book.position(at: i)
            let key = Self.key(item.chapter, item.verse)
            let size = book.verse(item.verse).words.count
            if item.index == 0 {
                coverage[key] = []
                maskedCoverage = []
            }
            attempt.spoken.insert(item)
            if masked {
                attempt.masked.insert(item)
                maskedCoverage.insert(item)
                revealed.insert(item)
            }
            coverage[key, default: []].insert(item.index)
            if !temporary && item.index == size - 1 && coverage[key]?.count == size {
                totals.record(book.verse(item.verse), in: item.chapter)
                coverage[key] = nil
                completed = true
                attempt.completed.insert(key)
                if masked && maskedCoverage.count == size {
                    attempt.maskedComplete.insert(key)
                    course.credit(key)
                    if !known(item.chapter, item.verse) { setKnown(book.chapter, true, verse: item.verse) }
                }
            }
        }
        counted = p
        if completed || totals.seconds - lastSave >= 10 { persistTotals() }
        guard masked else { return }
        previous = p
        var next = advance(from: p, in: book)
        while let q = next, book.contains(q), revealed.contains(q) {
            next = advance(from: q, in: book)
        }
        prompt = next
    }

    func eventID(_ id: String) -> String { session + "/" + id }

    func check(id: String, state: String, at p: Position, kind: Slip, detail: String? = nil) {
        let key = eventID(id)
        if state == "resolved" || state == "uncertain" {
            if temporary { attempt.errors.removeValue(forKey:key); return }
            if history.contains(where: { $0.id == key }) { remove(key) }
            return
        }
        guard state == "confirmed", checks, !kind.vocalization || vowels,
              !history.contains(where: { $0.id == key }) else { return }
        let entry = ReviewItem(id: key, position: p, kind: kind, date: Date(), manual: false, vowelDetail: detail)
        if temporary { attempt.errors[key] = entry; return }
        history.insert(entry, at: 0)
        attempt.errors[key] = entry
        if masked { attempt.masked.insert(p) }
        if !exam && feedback != .silent {
            flagged.insert(p)
            latest = entry
        }
        saveHistory()
    }

    func note(_ kind: Slip, at p: Position) {
        history.insert(ReviewItem(id: UUID().uuidString, position: p, kind: kind,
                                  date: Date(), manual: true), at: 0)
        saveHistory()
    }

    // Parmi des mots laissés de côté, ceux à signaler. Un mot déjà dit ou déjà en rouge n’est pas
    // compté une seconde fois, un mot dévoilé reste en brun.
    func overlooked(_ words: [Position]) -> [Position] {
        let errors = sessionErrors.map { ErrorMarks([$0]) }
        return words.filter { p in
            p.verse > 0 && !spoken.contains(p) && !peeked.contains(p) && !errors.contains { $0.missed(at: p) }
        }
    }

    func remove(_ id: String) {
        if attempt.errors.removeValue(forKey: id) == nil,
           let item = history.first(where: { $0.id == id }) { reviews.remove(item) }
        history.removeAll { $0.id == id }
        corrected.remove(id)
        if latest?.id == id { latest = nil }
        flagged = exam || feedback == .silent ? [] : Set(history.filter { $0.id.hasPrefix(session + "/") }.map(\.position))
        saveHistory()
    }

    func clearNotice() { latest = nil }

    private func saveHistory() {
        defaults.set(try? JSONEncoder().encode(history), forKey: "study.history")
    }
}


struct ErrorMarks: Equatable {
    enum Ink { case current, previous, peeked }
    var peeked = Set<Position>()
    var red = Set<Position>(), yellow = Set<Position>()
    // Le premier mot sauté de chaque verset : ce qui précède a été récité.
    var skippedRed: [Int:Int] = [:], skippedYellow: [Int:Int] = [:]
    func ink(at p: Position) -> Ink? {
        if red.contains(p) || skippedRed[p.key].map({ p.index >= $0 }) == true { return .current }
        if peeked.contains(p) { return .peeked }
        if yellow.contains(p) || skippedYellow[p.key].map({ p.index >= $0 }) == true { return .previous }
        return nil
    }

    init(_ recent: [ReviewItem] = []) { recent.forEach { insert($0, recent: true) } }

    // Un mot dévoilé garde le repère de la voix, un mot manqué garde sa seule couleur.
    func missed(at p: Position) -> Bool {
        let ink = ink(at: p)
        return ink == .current || ink == .previous
    }

    mutating func insert(_ item: ReviewItem, recent: Bool) {
        if item.kind == .skipped || item.kind == .foreign {
            let p = item.position
            if recent { skippedRed[p.key] = min(p.index, skippedRed[p.key] ?? p.index) }
            else { skippedYellow[p.key] = min(p.index, skippedYellow[p.key] ?? p.index) }
        } else if recent { red.insert(item.position) }
        else { yellow.insert(item.position) }
    }
}
