import Foundation
import Observation
import FSRS

extension Position {
    static func occurrence(_ value: Int) -> Position {
        Position(chapter: value / 1_000_000, verse: value / 1000 % 1000, index: value % 1000)
    }
}

enum MeaningMode: String, CaseIterable {
    case full = "Complète", adaptive = "Mots à apprendre", manual = "À la demande"
}

struct ForkMatch: Codable, Equatable, Identifiable {
    let expected: Position
    let heard: Position
    var id: String { expected.id + "/" + heard.id }
}

struct ListeningPlan: Equatable {
    let chapter, first, last, loops: Int
    let reciter: String
}

struct Timings: Decodable {
    struct Payload: Decodable { let surah: Int; let ayahs: [[Int]] }
    let data: Payload

    func selected(for plan: ListeningPlan) throws -> [[Int]] {
        guard plan.chapter == data.surah, plan.first > 0, plan.last >= plan.first else { throw URLError(.badServerResponse) }
        var rows: [[Int]] = []
        var previousStart = -1
        for row in data.ayahs where row.count >= 3 && (plan.first...plan.last).contains(row[0]) {
            guard row[1] > previousStart, row[2] > row[1] else { throw URLError(.cannotParseResponse) }
            previousStart = row[1]
            // Un même verset peut occuper plusieurs segments successifs (Al-Husary 37:151).
            if let last = rows.last, last[0] == row[0] {
                rows[rows.count - 1][2] = max(last[2], row[2])
            } else {
                guard row[0] == plan.first + rows.count else { throw URLError(.cannotParseResponse) }
                rows.append(row)
            }
        }
        guard rows.last?.first == plan.last else { throw URLError(.cannotParseResponse) }
        return rows
    }
}

@Observable final class Learning {
    private struct Index: Decodable {
        let groups: [[Int]]
        let forks: [Int:[Int]]
        let total: Int
    }
    private struct Store: Codable {
        var categories: Set<Category>?
        var acquired: [Int:Int]?
        var chosen: [Int]?
        var removed: Set<Int>?
        var seen: [Int:Int] = [:]
        var cards: [Int:Card] = [:]
        var fast: [Int:Double]?
        var difficultyPoints: [Int:Int]?
        var newDay: String?
        var newWords: [Int]?
        var session: [Position]?
        var today: [Int] = []
        var day = ""
        var dates: Set<String> = []
        var confusions: [ForkMatch] = []
    }
    private let defaults: UserDefaults
    private let file: URL?
    private var state: Store
    private let index: Index
    private let terms: [Int:Int]
    private let groups: [Int:[Int]]
    private var previous: Store?
    var canUndo: Bool { previous != nil }
    var session: [Position] { (state.session ?? []).filter(available) }
    var limit: Int { didSet { defaults.set(limit,forKey:"words.limit") } }
    var varied: Bool { didSet { defaults.set(varied,forKey:"words.varied") } }
    var allowance: Int { max(0,limit - (state.newDay == Self.day(Date()) ? state.newWords?.count ?? 0 : 0)) }
    private(set) var saveFailed = false
    var mode: MeaningMode { didSet { defaults.set(mode.rawValue, forKey: "reading.mode") } }
    var keepAudio: Bool { didSet { defaults.set(keepAudio, forKey: "reading.keepClips") } }

    init(defaults: UserDefaults, directory: URL) {
        self.defaults = defaults
        self.directory = directory
        limit = min(30,max(1,defaults.object(forKey:"words.limit") as? Int ?? 5))
        varied = defaults.object(forKey:"words.varied") as? Bool ?? true
        file = Journal.words.file(for: defaults)
        let bytes = file.flatMap { try? Data(contentsOf: $0) } ?? defaults.data(forKey: Journal.words.rawValue)
        state = bytes.flatMap { try? JSONDecoder().decode(Store.self, from: $0) } ?? Store()
        let root = directory.appendingPathComponent("learning.json")
        let data = try? JSONDecoder().decode(Index.self, from: Data(contentsOf: root))
        index = data ?? Index(groups: [], forks: [:], total: 0)
        terms = Dictionary(uniqueKeysWithValues: (data?.groups ?? []).flatMap { g in g.map { ($0,g[0]) } })
        groups = Dictionary(uniqueKeysWithValues: (data?.groups ?? []).map { ($0[0],$0) })
        mode = defaults.string(forKey: "reading.mode").flatMap(MeaningMode.init(rawValue:))
            ?? (defaults.bool(forKey:"study.hideMeaning") ? .manual : .full)
        keepAudio = defaults.bool(forKey: "reading.keepClips")
        // Les anciens profils conservent leurs révisions, y compris les particules.
        if state.categories == nil {
            state.categories = state.cards.isEmpty ? Category.core : Category.all
        }
    }

    @ObservationIgnored private var pendingWords = 0
    func flushWords() { if pendingWords > 0 { persist() } }

    private func persist() {
        do {
            let data = try JSONEncoder().encode(state)
            if let file { try data.write(to: file, options: [.atomic, .completeFileProtectionUnlessOpen]) }
            else { defaults.set(data, forKey: Journal.words.rawValue) }
            pendingWords = 0
            saveFailed = false
        } catch { saveFailed = true }
    }

    // Le nombre de mots commencés dans un journal enregistré. Nil : il n’est pas lisible.
    static func started(in bytes: Data) -> Int? { (try? JSONDecoder().decode(Store.self, from: bytes))?.cards.count }

    static func day(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year,.month,.day], from: date)
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }
    func active(_ date: Date) -> Bool { state.dates.contains(Self.day(date)) }
    func markDay(_ now: Date = Date()) {
        if state.dates.insert(Self.day(now)).inserted { persist() }
    }
    func streak(_ now: Date = Date()) -> Int {
        let start = active(now) ? 0 : 1
        var n = 0
        while let date = Calendar.current.date(byAdding: .day, value: -start-n, to: now), active(date) { n += 1 }
        return n
    }

    func term(_ p: Position) -> Int { terms[p.order] ?? p.order }
    private func solid(_ key: Int) -> Bool {
        if state.acquired?[key] != nil { return true }
        guard let card = state.cards[key] else { return false }
        return card.reps >= 2 && card.stability >= 3 && card.due > Date()
    }
    func learned(_ p: Position) -> Bool { solid(term(p)) }
    var seenCount: Int { state.seen.count }
    private var known: Set<Int> {
        Set(state.cards.keys.filter(solid)).union((state.acquired ?? [:]).keys)
    }
    var knownCount: Int { known.count }
    var coverage: Double {
        let n = known.reduce(0) { $0 + (groups[$1]?.count ?? 1) }
        return Double(n) / Double(max(1, index.total))
    }
    // Les occurrences sont pondérées par leur présence effective dans la sourate.
    struct ChapterCoverage {
        let known, total: Int
        var fraction: Double { Double(known) / Double(max(1,total)) }
        var percent: Int { Int(fraction * 100) }
    }
    func chapterCoverage(_ positions: [Position]) -> ChapterCoverage {
        ChapterCoverage(known:positions.filter(learned).count,total:positions.count)
    }

    private func difficulty(_ key:Int) -> Int {
        if let n = state.difficultyPoints?[key] { return n }
        // Avant cette version, seul « À revoir » donnait un délai d'une minute.
        guard let card = state.cards[key], let last = card.lastReview else { return 0 }
        return abs(card.due.timeIntervalSince(last) - 60) < 0.01 ? 2 : 0
    }

    var difficult: [Position] {
        state.cards.keys.filter { difficulty($0) >= 2 && available(position(for:$0)) }.sorted {
            let a = difficulty($0), b = difficulty($1)
            return a == b ? $0 < $1 : a > b
        }.map { .occurrence(state.seen[$0] ?? $0) }
    }

    var due: [Position] { due(by: Date()) }
    func due(by date: Date) -> [Position] {
        state.cards.filter { $0.value.due <= date && available(position(for:$0.key)) }.sorted { $0.value.due < $1.value.due }
            .map { Position.occurrence(state.seen[$0.key] ?? $0.key) }
    }
    func encounter(_ positions: [Position]) {
        var changed = false
        for p in positions where p.verse > 0 {
            let key = term(p)
            if state.seen[key] == nil { state.seen[key] = p.order; changed = true }
        }
        if changed {
            pendingWords += 1
            if pendingWords >= 20 || file == nil { persist() }
        }
    }
    func preview(_ p: Position, _ grade: Grade, now: Date) -> Date {
        let k = term(p)
        return WordSchedule.next(state.cards[k],fast:state.fast?[k],grade:grade,now:now).card.due
    }

    // Les identifiants de révision restent ceux des formes en contexte.
    // Les familles ne servent qu’à espacer les nouveautés qui se ressemblent.
    private struct Vocabulary: Decodable {
        let categories: [Int:[UInt8]]
        let empty: Set<Int>
        let families: [[Int]]
    }
    private let directory: URL
    @ObservationIgnored private lazy var vocabulary: Vocabulary = {
        let url = directory.appendingPathComponent("vocabulary.json")
        guard let data = try? Data(contentsOf: url),
              let index = try? JSONDecoder().decode(Vocabulary.self, from: data) else {
            return Vocabulary(categories: [:], empty: [], families: [])
        }
        return index
    }()
    @ObservationIgnored private lazy var families: [Int:Int] = {
        var ids = [Int:Int]()
        for group in vocabulary.families {
            for id in group { ids[id] = group.first }
        }
        return ids
    }()

    enum Category: UInt8, Codable, CaseIterable {
        case verb = 1, noun, adjective, adverb, particle, pronoun, proper, letters
        static let core: Set<Category> = [.verb, .noun, .adjective, .adverb]
        static let all = Set(allCases)
        var label: String {
            switch self {
            case .verb: return "Verbe"
            case .noun: return "Nom"
            case .adjective: return "Adjectif"
            case .adverb: return "Adverbe"
            case .particle: return "Particule"
            case .pronoun: return "Pronom"
            case .proper: return "Nom propre"
            case .letters: return "Lettres isolées"
            }
        }
        var plural: String {
            switch self {
            case .proper: return "Noms propres"
            case .letters: return label
            default: return label + "s"
            }
        }
    }

    var categories: Set<Category> { state.categories ?? Category.core }
    func selectCategories(_ selection: Set<Category>) {
        guard !selection.isEmpty else { return }
        previous = nil
        state.categories = selection
        persist()
    }
    func category(_ p: Position) -> Category? {
        guard let row = vocabulary.categories[p.key], row.indices.contains(p.index) else { return nil }
        return Category(rawValue: row[p.index])
    }
    var acquired: [Position] {
        (state.acquired ?? [:]).values.sorted().map(Position.occurrence)
    }
    func isAcquired(_ p: Position) -> Bool { state.acquired?[term(p)] != nil }
    func available(_ p: Position) -> Bool {
        guard !isAcquired(p), hasTranslation(p), state.removed?.contains(term(p)) != true else { return false }
        guard let kind = category(p) else { return vocabulary.categories.isEmpty }
        return categories.contains(kind) || isChosen(p)
    }
    // Une carte partagée entre plusieurs paquets garde sa note et son échéance.
    // Ne jamais assimiler toute la famille d’un verbe à une forme déjà connue.
    func setAcquired(_ value: Bool, for p: Position) {
        let k = term(p)
        guard value != isAcquired(p) else { return }
        previous = state
        if state.acquired == nil { state.acquired = [:] }
        state.acquired?[k] = value ? p.order : nil
        persist()
    }
    private func position(for k: Int) -> Position {
        .occurrence(state.seen[k] ?? k)
    }

    // « À apprendre », dans la fiche d’un mot. Le mot choisi passe avant les autres nouveautés, même si
    // sa catégorie n’est pas cochée. Retiré, il n’est plus proposé et garde ses réponses.
    var chosen: [Position] { (state.chosen ?? []).map(position(for:)).filter(available) }
    func isChosen(_ p: Position) -> Bool { state.chosen?.contains(term(p)) == true }
    func isStudied(_ p: Position) -> Bool { available(p) && (isChosen(p) || state.cards[term(p)] != nil) }
    func setStudied(_ value: Bool, for p: Position) {
        guard hasTranslation(p), value != isStudied(p) else { return }
        let k = term(p)
        previous = nil
        if value {
            state.acquired?[k] = nil
            state.removed?.remove(k)
            if !isChosen(p) { state.chosen = (state.chosen ?? []) + [k] }
            // La carte montre le verset où le mot a été choisi.
            state.seen[k] = p.order
        } else {
            state.chosen?.removeAll { $0 == k }
            state.session?.removeAll { term($0) == k }
            if state.cards[k] != nil { state.removed = (state.removed ?? []).union([k]) }
        }
        persist()
    }

    func isFunctionWord(_ p: Position) -> Bool {
        switch category(p) {
        case .particle, .pronoun, .letters: return true
        default: return false
        }
    }
    func hasTranslation(_ p: Position) -> Bool { !vocabulary.empty.contains(term(p)) }

    func balanced(_ deck: [Position], freshOnly: Bool = false, shuffle: Bool = false) -> [Position] {
        let today = state.newDay == Self.day(Date()) ? state.newWords ?? [] : []
        var used = Set<Int>()
        var seenFamilies = Set<Int>()
        if freshOnly {
            for k in today { seenFamilies.insert(families[k] ?? k) }
        }
        var introduced = Set<Int>()
        if freshOnly {
            for k in state.cards.keys { introduced.insert(families[k] ?? k) }
        }
        var pending = deck.filter { p in
            let k = term(p)
            return p.verse > 0 && (!freshOnly || state.cards[k] == nil) &&
                available(p) && used.insert(k).inserted
        }
        if shuffle {
            pending.shuffle()
        } else {
            // Freiner les variantes des jours précédents sans les repousser
            // derrière les milliers de mots qui n'apparaissent qu'une fois.
            var ranked: [(position: Position, score: Int)] = []
            ranked.reserveCapacity(pending.count)
            for p in pending {
                let k = term(p)
                let weight: Int = introduced.contains(families[k] ?? k) ? 1 : 50
                let score: Int = frequency(p) * weight
                ranked.append((p, score))
            }
            ranked.sort { a, b in
                if a.score != b.score { return a.score > b.score }
                return a.position.order < b.position.order
            }
            pending = ranked.map { $0.position }
        }

        // Les mots choisis dans leur fiche passent en premier, dans l’ordre des choix.
        var result = [Position]()
        if !shuffle, let chosen = state.chosen, !chosen.isEmpty {
            let picked = pending.filter(isChosen)
            result = chosen.compactMap { k in picked.first { term($0) == k } }
            pending.removeAll(where: isChosen)
            for p in result { seenFamilies.insert(families[term(p)] ?? term(p)) }
        }

        // Les variantes déjà rencontrées reviennent après les formes distinctes.
        var content = [Position](), tools = [Position]()
        var otherContent = [Position](), otherTools = [Position]()
        for p in pending {
            let k = term(p)
            let first = seenFamilies.insert(families[k] ?? k).inserted
            if isFunctionWord(p) {
                if first { tools.append(p) } else { otherTools.append(p) }
            } else {
                if first { content.append(p) } else { otherContent.append(p) }
            }
        }
        content += otherContent
        tools += otherTools

        // Une place sur cinq pour les mots-outils. Le rythme continue même
        // avec une limite de 1 carte/jour ou lorsqu’on change de paquet.
        let offset = freshOnly ? state.cards.count : 0
        var i = 0, j = 0
        let count = result.count + pending.count
        let cap = freshOnly ? min(allowance, count) : count
        result = Array(result.prefix(cap))
        while result.count < cap {
            if i == content.count || (j < tools.count && (offset + result.count) % 5 == 4) {
                result.append(tools[j])
                j += 1
            } else {
                result.append(content[i])
                i += 1
            }
        }
        return result
    }

    func beginDeck(_ positions: [Position]) {
        beginCards(balanced(positions, freshOnly: true), deck: positions)
    }

    func beginCards(_ new: [Position], deck: [Position]? = nil) {
        previous = nil
        var used = Set<Int>()
        var free = allowance
        let allowed = deck.map { Dictionary($0.map { (term($0),$0) },uniquingKeysWith:{ a,_ in a }) }
        let other = (state.session ?? []).filter { p in
            if !available(p) { return state.cards[term(p)] != nil && allowed?[term(p)] == nil }
            return allowed != nil && allowed?[term(p)] == nil
        }
        // Les anciennes nouveautés non notées doivent repasser par le tri.
        let retained = session.filter { deck == nil || state.cards[term($0)] != nil }
        let queue = (due + retained + new).compactMap { p -> Position? in
            if let allowed { return allowed[term(p)] }
            return p
        }
        state.session = queue.filter { p in
            let k = term(p)
            guard available(p), used.insert(k).inserted else { return false }
            if state.cards[k] != nil { return true }
            guard free > 0 else { return false }
            free -= 1
            return true
        } + other
        persist()
    }

    func frequency(_ p:Position) -> Int { groups[term(p)]?.count ?? 1 }

    enum Phase: String, CaseIterable {
        case fresh = "Nouvelles", learning = "En cours", review = "À revoir", scheduled = "Planifiées", solid = "Acquises"
    }
    func phase(_ p:Position,now:Date = Date()) -> Phase {
        let k = term(p)
        if isAcquired(p) { return .solid }
        guard let card = state.cards[k] else { return .fresh }
        if card.due <= now { return .review }
        if session.contains(where:{ term($0) == k }) { return .learning }
        return solid(k) ? .solid : .scheduled
    }

    // Les paquets partagent les mêmes fiches. Le plafond de nouveautés est global.
    struct DeckCount {
        var fresh = 0, learning = 0, review = 0
        var ready: Int { fresh + review }
    }

    func counts(_ positions:[Position], now:Date = Date()) -> DeckCount {
        var result = DeckCount()
        let pending = Set(session.map(term))
        let cap = allowance
        for p in positions where available(p) {
            let k = term(p)
            if let card = state.cards[k] {
                if card.due <= now { result.review += 1 }
                else if pending.contains(k) { result.learning += 1 }
            } else if result.fresh < cap { result.fresh += 1 }
        }
        return result
    }

    // Une position par mot, prise dans le passage sélectionné. L’index de page
    // couvre aussi les mots sans groupe de fréquence dans learning.json.
    func deck(in atlas:Mushaf, keys:Set<Int>) -> [Position] {
        guard !keys.isEmpty else { return [] }
        var used = Set<Int>(), result = [Position]()
        for row in atlas.pages {
            for region in row where keys.contains(region.position.key) {
                let p = region.position
                if p.verse > 0 && available(p) && used.insert(term(p)).inserted { result.append(p) }
            }
        }
        return result
    }

    func dailyDeck(_ priority:[Position], fallback:[Position]) -> [Position] {
        var used = Set<Int>()
        let extra = session.filter { nextDate($0) != nil }
        let base = priority.isEmpty ? fallback : priority
        return (chosen + base + due + extra).filter { available($0) && used.insert(term($0)).inserted }
    }

    func forecast(now:Date = Date(),calendar:Calendar = .current) -> [Int] {
        let start = calendar.startOfDay(for:now)
        var buckets = Array(repeating:0,count:7)
        for (k,card) in state.cards where available(position(for:k)) {
            let day = calendar.startOfDay(for:card.due)
            let i = max(0,calendar.dateComponents([.day],from:start,to:day).day ?? 0)
            if i < buckets.count { buckets[i] += 1 }
        }
        return buckets
    }

    var studiedToday:Int {
        state.cards.values.filter { card in
            guard let date = card.lastReview else { return false }
            return Calendar.current.isDateInToday(date)
        }.count
    }

    func undo() {
        guard let old = previous else { return }
        state = old
        previous = nil
        persist()
    }

    func grade(_ p: Position, _ grade: Grade, now: Date = Date()) {
        let k = term(p)
        previous = state
        let updated = WordSchedule.next(state.cards[k],fast:state.fast?[k],grade:grade,now:now)
        if state.newDay != Self.day(now) { state.newDay = Self.day(now); state.newWords = [] }
        if state.cards[k] == nil { state.newWords?.append(k) }
        if state.fast == nil { state.fast = [:] }
        state.fast?[k] = updated.fast
        let delta: Int
        switch grade {
        case .again: delta = 2
        case .hard: delta = 1
        case .good: delta = -1
        case .easy: delta = -2
        }
        let score = min(4,max(0,difficulty(k) + delta))
        if state.difficultyPoints == nil { state.difficultyPoints = [:] }
        state.difficultyPoints?[k] = score > 0 ? score : nil
        state.cards[k] = updated.card
        state.seen[k] = p.order
        state.session = (state.session ?? []).filter { term($0) != k }
        if updated.card.due.timeIntervalSince(now) <= 600 { state.session?.append(p) }
        persist()
    }
    func nextDate(_ p: Position) -> Date? { state.cards[term(p)]?.due }
    func answers(_ p: Position) -> Int { state.cards[term(p)]?.reps ?? 0 }

    func dailyWords(priority: [Position], fallback: [Position], now: Date = Date()) -> [Position] {
        let day = Self.day(now)
        if state.day != day { state.today = []; state.day = day }
        state.today = state.today.filter { available(.occurrence($0)) }
        if state.today.count < 3 {
            var used = Set(state.today.map { term(.occurrence($0)) })
            let seen = state.seen.values.sorted().map(Position.occurrence)
            for p in priority + seen + fallback where p.verse > 0 && available(p) {
                let key = term(p)
                if let card = state.cards[key], card.due > now { continue }
                if !used.insert(key).inserted { continue }
                let other = groups[key]?.first { $0/1000 != p.key && available(.occurrence($0)) }
                state.today.append(other ?? p.order)
                if state.today.count == 3 { break }
            }
            persist()
        }
        return state.today.map(Position.occurrence)
    }

    var confusions: [ForkMatch] { state.confusions }
    // Ici, quatre mots identiques mènent ailleurs à un autre mot.
    func forked(_ p: Position) -> Bool { index.forks[p.order] != nil }
    func alternatives(_ expected: Position) -> [Position] {
        (index.forks[expected.order] ?? []).map(Position.occurrence)
    }
    func addMatch(_ expected: Position, heard: Position) {
        let pair = ForkMatch(expected: expected, heard: heard)
        guard alternatives(expected).contains(heard), state.confusions.first != pair else { return }
        state.confusions.removeAll { $0 == pair }
        state.confusions.insert(pair, at: 0)
        state.confusions = Array(state.confusions.prefix(20))
        persist()
    }
    func dismiss(_ match: ForkMatch) { state.confusions.removeAll { $0 == match }; persist() }
}

// La file d'une série est figée au départ. Une échéance qui tombe pendant
// la séance ne transforme jamais une deuxième chance en deuxième note.
struct WordRound {
    private let cards: [Position]
    let free: Bool
    private var retries = [Position]()
    private var index = 0
    private var recovered = 0
    private var lastHit: Bool?
    private var lastAcquired = false
    private(set) var skipped = 0
    private var skippedRetries = 0

    init(_ positions:[Position] = [], free:Bool = false) {
        cards = positions
        self.free = free
    }

    var size: Int { cards.count }
    var retrying: Bool { index >= size && !retries.isEmpty }
    var current: Position? {
        if index < size { return cards[index] }
        return index - size < retries.count ? retries[index - size] : nil
    }
    var progress: Int { retrying ? index - size : index }
    // La place du mot dans la série, un cran plus loin à la deuxième chance : l’exercice n’est plus le même.
    var turn: Int { current.flatMap(cards.firstIndex(of:)).map { $0 + (retrying ? 2 : 1) } ?? 0 }
    var total: Int { retrying ? retries.count : size }
    var firstTry: Int { min(index,size) - retries.count - skipped + skippedRetries }
    var secondTry: Int { recovered }
    var missed: Int { retries.count - recovered - skippedRetries }
    var canUndo: Bool { lastHit != nil || lastAcquired }

    mutating func markAcquired(learning: Learning) {
        guard let p = current else { return }
        learning.setAcquired(true, for:p)
        lastAcquired = true
        lastHit = nil
        skipped += 1
        if index >= size { skippedRetries += 1 }
        index += 1
    }

    mutating func answer(_ grade:Grade, learning:Learning, now:Date = Date()) {
        guard let p = current else { return }
        let hit = grade != .again
        if index < size {
            if !free { learning.grade(p,grade,now:now) }
            if !hit { retries.append(p) }
        } else if hit { recovered += 1 }
        lastAcquired = false
        lastHit = hit
        index += 1
    }

    mutating func undo(learning:Learning) {
        if lastAcquired {
            learning.undo()
            index -= 1
            if index >= size { skippedRetries -= 1 }
            skipped -= 1
            lastAcquired = false
            return
        }
        guard let hit = lastHit else { return }
        index -= 1
        if index < size {
            if !free { learning.undo() }
            if !hit { retries.removeLast() }
        } else if hit { recovered -= 1 }
        lastHit = nil
    }
}

enum Strength: String, CaseIterable {
    case new = "Non appris", weak = "Fragile", practice = "À consolider", solid = "Solide"
}

extension Reader {
    func strength(_ key: Int, difficulties: Set<Int>, now: Date = Date()) -> Strength {
        guard study.memorized.contains(key) else { return .new }
        if difficulties.contains(key) { return .weak }
        guard let card = study.reviews.cards[key] else { return .practice }
        if card.due < now.addingTimeInterval(-86400) { return .weak }
        return card.reps >= 2 && card.due > now && card.stability >= 3 ? .solid : .practice
    }

    var pageLinks: [Drill] {
        let pages = corpus.mushaf.pages
        return zip(pages, pages.dropFirst()).compactMap { left, right -> Drill? in
            guard let p = left.last?.position, let q = right.first?.position,
                  p.verse > 0, q.chapter == p.chapter, q.verse == p.verse+1,
                  let end = right.last(where: { $0.position.key == q.key })?.position else { return nil }
            return Drill(first: .first(p.key), last: end)
        }
    }

    func surprise() -> [Drill] {
        var result: [Drill] = []
        for key in study.memorized.shuffled() {
            let end = study.memorized.contains(key+1) ? key+1 : key
            if var d = drill(from: key, through: end) {
                guard let book = try? corpus.read(d.first.chapter) else { continue }
                let length = book.verse(d.first.verse).words.count
                guard length > 1 || end != key else { continue }
                d.cue = min(3, max(1, length/3))
                result.append(d)
            }
            if result.count == 5 { break }
        }
        return result
    }

    func vocabulary(for keys: Set<Int>, limit: Int = 100) -> [Position] {
        var positions: [Position] = []
        var used = Set<Int>()
        var book: Reading?
        for key in keys.sorted() {
            let start = Position.first(key)
            if book?.chapter.id != start.chapter { book = try? corpus.read(start.chapter) }
            guard let book, book.contains(start) else { continue }
            for i in book.verse(start.verse).words.indices {
                let p = Position(chapter: start.chapter, verse: start.verse, index: i)
                guard learning.available(p), used.insert(learning.term(p)).inserted else { continue }
                positions.append(p)
                if positions.count == limit { return positions }
            }
        }
        return positions
    }

    func nextWords(after p: Position, count: Int) -> [Position] {
        guard let book = try? corpus.read(p.chapter), book.contains(p) else { return [] }
        let start = book.distance(p) + 1
        return (start..<min(start+count,book.wordCount)).map { book.position(at: $0) }
    }
}

struct RecitationClock {
    private var last: TimeInterval = 0
    mutating func heard(at time: TimeInterval) { last = time }
    func expired(at time: TimeInterval, after limit: TimeInterval = 30) -> Bool { time-last >= limit }
}
