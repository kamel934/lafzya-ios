import Foundation
import Observation

enum Panel: String, Identifiable {
    case home, tafsir, program, planning, quiz, vocabulary, readingLog
    case emptyReport, report, chapters, search, options, history, bookmarks, stats
    var id: String { rawValue }
}

@Observable final class Reader {
    private(set) var corpus: Corpus
    private(set) var bookmarks: [Position]
    private var priorChapters: [Position]
    var recent: [Position] { [position] + priorChapters }
    let study: Study
    let readLog: ReadingLog
    let learning: Learning
    var course: Course { study.course }
    let quiz = QuizSession()
    var surpriseQueue: [Drill] = []
    private(set) var reading: Reading
    private(set) var position: Position
    private(set) var saved: [SavedWord]
    // Le Moushaf reste à la racine. Vider le chemin depuis n’importe quel
    // écran ramène directement au verset sélectionné.
    var routes: [Panel] = []
    var panel: Panel? {
        get { routes.first }
        set { routes = newValue.map { [$0] } ?? [] }
    }
    var wantsGuide = false
    var pending: Drill?
    var locator: Position?
    // La position de lecture existe même quand aucun mot n’a été choisi.
    private var selectedWord: Position?

    func focusedWord(following: Bool) -> Position? {
        following ? position : selectedWord
    }

    func showsTranslation(manual: Bool, playback: Bool, microphone: ListeningState) -> Bool {
        guard !study.masked, !study.exam else { return false }
        if playback { return true }
        if microphone == .off { return manual }
        return microphone == .following && translateWhileReciting
    }

    func clearWordSelection() { selectedWord = nil }
    var failed = false
    var translateWhileReciting: Bool {
        didSet { defaults.set(translateWhileReciting, forKey: "reader.translateWhileReciting") }
    }
    var tajwid: Bool { didSet { defaults.set(tajwid, forKey: "tajwid") } }
    var night: Bool { didSet { defaults.set(night, forKey: "night") } }
    var size: Double { didSet { defaults.set(size, forKey: "size") } }
    private let defaults: UserDefaults

    init(corpus: Corpus, defaults: UserDefaults = .standard) throws {
        var active = corpus
        try active.change(to: Edition(rawValue: defaults.integer(forKey: "edition")) ?? .madani1441)
        self.corpus = active
        study = Study(defaults: defaults, corpus: active)
        readLog = ReadingLog(defaults: defaults)
        learning = Learning(defaults: defaults, directory: active.mushaf.pdf.deletingLastPathComponent())
        self.defaults = defaults
        let decoder = JSONDecoder()
        bookmarks = (try? decoder.decode([Position].self, from: defaults.data(forKey: "bookmarks") ?? Data())) ?? []
        let p = (try? decoder.decode(Position.self, from: defaults.data(forKey: "position") ?? Data())) ?? .start
        let book = try corpus.read((1...114).contains(p.chapter) ? p.chapter : 1)
        reading = book
        position = book.contains(p) ? p : book.first
        locator = p != .start && book.contains(p) ? p : nil
        let prior = (try? decoder.decode([Position].self, from: defaults.data(forKey: "priorChapters") ?? Data())) ?? []
        var seen = Set([book.chapter.id])
        priorChapters = Array(prior.filter {
            active.mushaf.page(of: $0) != nil && seen.insert($0.chapter).inserted
        }.prefix(7))
        saved = (try? decoder.decode([SavedWord].self, from: defaults.data(forKey: "saved") ?? Data())) ?? []
        defaults.register(defaults: ["reader.translateWhileReciting": true])
        translateWhileReciting = defaults.bool(forKey: "reader.translateWhileReciting")
        tajwid = defaults.bool(forKey: "tajwid")
        night = defaults.bool(forKey: "night")
        size = min(46, max(24, defaults.object(forKey: "size") as? Double ?? 32))
    }

    var verse: Verse { reading.verse(position.verse) }
    var word: Word { verse.words[position.index] }
    var marked: Bool { saved.contains { $0.position == position } }
    var page: Int { corpus.mushaf.page(of: position) ?? 1 }

    var pageVerses: [Position] {
        var seen = Set<Int>()
        return corpus.mushaf.pages[page - 1].compactMap { area in
            let p = area.position
            return p.verse > 0 && seen.insert(p.key).inserted ? p : nil
        }
    }

    var edition: Edition { corpus.mushaf.edition }
    var section: (juz: Int, hizb: Int) { corpus.partitions.numbers(at: position) }
    var bookmarkHere: Position? {
        let n = page
        return bookmarks.first { corpus.mushaf.page(of: $0) == n }
    }

    func setEdition(_ edition: Edition) {
        do {
            try corpus.change(to: edition)
            course.rebuild(corpus)
            defaults.set(edition.rawValue, forKey: "edition")
        } catch { failed = true }
    }

    func toggleBookmark() {
        if let item = bookmarkHere { removeBookmark(item) }
        else {
            bookmarks.insert(position, at: 0)
            defaults.set(try? JSONEncoder().encode(bookmarks), forKey: "bookmarks")
        }
    }

    func removeBookmark(_ p: Position) {
        bookmarks.removeAll { $0 == p }
        defaults.set(try? JSONEncoder().encode(bookmarks), forKey: "bookmarks")
    }

    func toggleMask() {
        let start = Position(chapter: position.chapter, verse: max(1, position.verse), index: 0)
        if !study.masked, corpus.mushaf.page(of: start) != page,
           let first = corpus.mushaf.pages[page - 1].first?.position, first.key == start.key {
            study.maskFromWord(first)
        } else {
            study.mask(!study.masked, at: position)
        }
    }

    func disclose(_ choice: Reveal) {
        guard !study.exam, study.masked, let p = study.prompt else { return }
        if p.chapter != position.chapter || corpus.mushaf.page(of: p) != page { select(p) }
        guard reading.contains(p) else { return }
        study.reveal(choice, in: reading)
    }

    func passage(_ query: String) -> Position? {
        let terms = query.split(separator: ":", omittingEmptySubsequences: false)
        guard terms.count == 2, let chapter = Int(terms[0].trimmingCharacters(in: .whitespaces)),
              let verse = Int(terms[1].trimmingCharacters(in: .whitespaces)), verse > 0 else { return nil }
        let start = Position(chapter: chapter, verse: verse, index: 0)
        return corpus.mushaf.page(of: start) == nil ? nil : start
    }

    func goToPage(_ number: Int) {
        guard (1...corpus.mushaf.pages.count).contains(number),
              let first = corpus.mushaf.pages[number - 1].first?.position else { return }
        open(first.chapter, at: first)
    }

    func selectInPanel(_ p: Position) {
        do {
            let book = try p.chapter == position.chapter ? reading : corpus.read(p.chapter)
            guard book.contains(p) else { throw CocoaError(.fileReadCorruptFile) }
            reading = book
            choose(p)
        } catch { failed = true }
    }

    func select(_ p: Position, focusWord: Bool = false) {
        if p.chapter == position.chapter { choose(p, focusWord:focusWord) }
        else { open(p.chapter, at: p, tracking: true, focusWord:focusWord) }
    }

    // Une page peut contenir plusieurs sourates. Décoder une seule fois chacune d'elles.
    func pageWords() throws -> [Word] {
        var book = reading
        return try corpus.mushaf.pages[page - 1].map { region in
            let p = region.position
            if book.chapter.id != p.chapter { book = try corpus.read(p.chapter) }
            guard book.contains(p) else { throw CocoaError(.fileReadCorruptFile) }
            return book.verse(p.verse).words[p.index]
        }
    }

    func choose(_ next: Position, focusWord: Bool = false) {
        guard reading.contains(next) else { return }
        if next.chapter != position.chapter {
            priorChapters.removeAll { $0.chapter == next.chapter }
            priorChapters.insert(position, at: 0)
            priorChapters = Array(priorChapters.prefix(7))
            defaults.set(try? JSONEncoder().encode(priorChapters), forKey: "priorChapters")
        }
        position = next
        selectedWord = focusWord ? next : nil
        defaults.set(try? JSONEncoder().encode(next), forKey: "position")
    }

    func open(_ id: Int, at target: Position? = nil, fromEnd: Bool = false, tracking: Bool = false, focusWord: Bool = false) {
        guard (1...114).contains(id) else { return }
        do {
            let book = try id == reading.chapter.id ? reading : corpus.read(id)
            let next = target ?? (fromEnd ? book.last : book.first)
            guard book.contains(next) else { throw CocoaError(.fileReadCorruptFile) }
            locator = panel != nil && !tracking && !study.masked ? next : nil
            reading = book
            choose(next, focusWord:focusWord)
            if study.masked && !tracking { study.reset(at: next) }
            panel = nil
        } catch {
            panel = nil
            failed = true
        }
    }

    var hasPreviousWord: Bool { position != .start }
    var hasNextWord: Bool { position.chapter < corpus.chapters.count || position != reading.last }

    func step(_ delta: Int) {
        let offset = reading.distance(position) + delta
        if offset < 0 { open(position.chapter - 1, fromEnd: true) }
        else if offset >= reading.wordCount { open(position.chapter + 1) }
        else { choose(reading.position(at: offset)) }
    }

    // Les basmalas liminaires non numérotées ne sont pas un verset supplémentaire.
    func adjacentVerse(_ delta: Int) -> Position? {
        guard delta == 1 || delta == -1 else { return nil }
        let chapter = reading.chapter
        let n = position.verse + delta
        if n > chapter.count {
            guard chapter.id < corpus.chapters.count else { return nil }
            return Position(chapter:chapter.id+1, verse:1, index:0)
        }
        if n < 1 {
            guard chapter.id > 1 else { return nil }
            return Position(chapter:chapter.id-1, verse:corpus.chapters[chapter.id-2].count, index:0)
        }
        return Position(chapter:chapter.id, verse:n, index:0)
    }

    func stepTranslation(_ delta: Int) {
        if let next = adjacentVerse(delta) { select(next) }
    }

    func toggleSaved() {
        if marked { forget(position) }
        else {
            saved.insert(SavedWord(position: position, arabic: word.arabic, french: word.french), at: 0)
            persistSaved()
        }
    }

    func forget(_ p: Position) {
        saved.removeAll { $0.position == p }
        persistSaved()
    }

    private func persistSaved() {
        defaults.set(try? JSONEncoder().encode(saved), forKey: "saved")
    }
}

// La consultation de la page mesure uniquement le temps de lecture.
@Observable final class ReadingLog {
    private struct Duration: Codable {
        var total = 0.0
        var today = 0.0
        var date = Date()
    }
    private let defaults: UserDefaults
    private var duration: Duration
    private(set) var sessionSeconds = 0.0
    @ObservationIgnored private var lastTick: TimeInterval?
    @ObservationIgnored private var activeUntil = 0.0
    @ObservationIgnored private var lastSave = 0.0

    init(defaults: UserDefaults) {
        self.defaults = defaults
        let decoder = JSONDecoder()
        duration = (try? decoder.decode(Duration.self, from: defaults.data(forKey: "reading.duration") ?? Data())) ?? Duration()
        lastSave = duration.total
    }

    var seconds: Double { duration.total }
    var todaySeconds: Double { Calendar.current.isDateInToday(duration.date) ? duration.today : 0 }

    static func elapsed(_ seconds: Double) -> String {
        let n = Int(seconds)
        return n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60)
                         : String(format: "%02d:%02d", n / 60, n % 60)
    }

    func resume(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        lastTick = now
        activeUntil = now + 60
    }

    func interact(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard lastTick != nil else { return }
        tick(at: now)
        activeUntil = now + 60
    }

    func tick(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard let lastTick, now > lastTick else { return }
        self.lastTick = now
        let delta = min(activeUntil, now) - lastTick
        guard delta > 0 else { return }
        let date = Date()
        if !Calendar.current.isDate(duration.date, inSameDayAs: date) {
            duration.date = date
            duration.today = 0
        }
        sessionSeconds += delta
        duration.today += delta
        duration.total += delta
        if duration.total - lastSave >= 10 { persistTime() }
    }

    func pause(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        tick(at: now)
        lastTick = nil
        persistTime()
    }

    private func persistTime() {
        guard duration.total > lastSave else { return }
        defaults.set(try? JSONEncoder().encode(duration), forKey: "reading.duration")
        lastSave = duration.total
    }
}

extension WordRegion {
    static func verseBands(for selection: Position, on page: Int, regions: [WordRegion], hidden: Set<Position>) -> [CGRect] {
        var result: [CGRect] = []
        var previousRow: Int?
        for item in regions {
            guard item.position.key == selection.key, !hidden.contains(item.position) else {
                previousRow = nil
                continue
            }
            let frame = item.rect(page: page)
            if previousRow == item.row, let last = result.last {
                result[result.count - 1] = last.union(frame)
            } else {
                result.append(frame)
            }
            previousRow = item.row
        }
        return result
    }
}
