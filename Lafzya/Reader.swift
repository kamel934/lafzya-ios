import Foundation
import Observation

enum Panel: String, Identifiable {
    case home, tafsir, program, planning, quiz, vocabulary, readingLog
    case emptyReport, report, chapters, search, options, history, bookmarks, similar, reminder, backup
    var id: String { rawValue }
}

// La première ligne de la barre porte un seul message à la fois, toujours à la même hauteur.
enum ReaderLine: Equatable {
    case resume, pause, alert, undo, note, hidden, preparing, searching, ambiguous, translation, away, outcome, progress

    struct State {
        var microphone = ListeningState.off
        var interrupted = false, paused = false, flagged = false
        var undo = false, note = false
        var masked = false, exam = false
        var recognized = false
        var translation = false, away = false, outcome = false
        var direct = false
    }

    // Du plus urgent au plus calme. Une page cachée ne laisse jamais passer la traduction.
    init(_ now: State) {
        let live = now.microphone != .off
        if now.interrupted && !live { self = .resume }
        else if now.paused && live { self = .pause }
        else if now.flagged && !now.exam { self = .alert }
        else if now.undo { self = .undo }
        else if now.note { self = .note }
        else if now.masked && !now.exam { self = .hidden }
        // Pendant une récitation, la barre reste calme. Seule la traduction en direct dit où elle en est.
        else if now.direct && live && !now.recognized && now.microphone != .stopping {
            self = now.microphone == .preparing ? .preparing : now.microphone == .ambiguous ? .ambiguous : .searching
        }
        else if now.translation && !now.masked && !now.exam { self = .translation }
        else if now.outcome && !live { self = .outcome }
        else if now.away && !live { self = .away }
        else { self = .progress }
    }
}

@Observable final class Reader {
    private(set) var corpus: Corpus
    private(set) var bookmarks: [Position]
    private(set) var highlights: [PassageMark]
    var marker: MarkerDraft?
    var markerUndo: (id:UUID, message:String, list:[PassageMark])?
    private var priorChapters: [Position]
    var recent: [Position] { [home ?? position] + priorChapters }
    let study: Study
    let readLog: ReadingLog
    let learning: Learning
    var course: Course { study.course }
    let quiz = QuizSession()
    // Ouverte à la première fiche de mot, jamais au lancement.
    @ObservationIgnored private(set) lazy var roots = Roots(directory: corpus.mushaf.pdf.deletingLastPathComponent())
    @ObservationIgnored private(set) lazy var index = SearchIndex(file: corpus.mushaf.pdf.deletingLastPathComponent().appendingPathComponent("recherche.sqlite"))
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
    // Une sauvegarde vient de remplacer les données : l’app repart avec un nouveau lecteur.
    var superseded = false
    var pending: Drill?
    var locator: Position?
    // La position de lecture existe même quand aucun mot n’a été choisi.
    private var selectedWord: Position?
    // Sa propre lecture, gardée pendant que la page suit une autre voix ou un Moushaf papier.
    private(set) var home: Position?
    @ObservationIgnored private var visiting = false
    var homePage: Int { corpus.mushaf.page(of: home ?? position) ?? 1 }

    func beginVisit() {
        visiting = true
        if home == nil { home = position }
    }

    // Restée sur la même page, la visite n’a rien à rendre.
    func endVisit() {
        visiting = false
        if let home, homePage == page { settle(from: home) }
    }

    func returnHome() {
        visiting = false
        guard let home else { return }
        // Changer de sourate ferme le panneau ouvert. Ici, il n’a pas à bouger.
        let screen = panel
        select(home)
        panel = screen
    }

    func stayHere() {
        visiting = false
        if let home { settle(from: home) }
    }

    // La position affichée devient sa lecture.
    private func settle(from prior: Position) {
        home = nil
        if position.chapter != prior.chapter {
            priorChapters.removeAll { $0.chapter == position.chapter }
            priorChapters.insert(prior, at: 0)
            priorChapters = Array(priorChapters.prefix(7))
            defaults.set(try? JSONEncoder().encode(priorChapters), forKey: "priorChapters")
        }
        defaults.set(try? JSONEncoder().encode(position), forKey: "position")
    }

    func focusedWord(following: Bool) -> Position? {
        following ? position : selectedWord
    }

    func showsTranslation(manual: Bool, playback: Bool, microphone: ListeningState) -> Bool {
        guard !study.masked, !study.exam else { return false }
        if playback { return translateWhileReciting }
        switch microphone {
        case .off: return manual
        case .following: return translateWhileReciting
        // La phrase reste en place quand Lafzya cherche de nouveau le passage.
        case .preparing, .searching, .ambiguous, .stopping: return translateWhileReciting && !study.spoken.isEmpty
        }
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
        let marks = (try? decoder.decode([PassageMark].self, from:defaults.data(forKey:Self.markerStorageKey) ?? Data())) ?? []
        highlights = marks.filter {
            $0.first.order <= $0.last.order && active.mushaf.page(of:$0.first) != nil && active.mushaf.page(of:$0.last) != nil
        }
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
    // « Al-A’la, verset 7 ». Une basmala liminaire ne porte que le nom de sa sourate.
    func place(_ first: Position, through last: Position? = nil) -> String {
        let end = last ?? first
        let name = corpus.chapters[first.chapter - 1].name
        if first.chapter != end.chapter {
            return "\(name), verset \(max(1, first.verse)) à \(corpus.chapters[end.chapter - 1].name), verset \(max(1, end.verse))"
        }
        if end.verse == 0 { return name }
        let from = max(1, first.verse)
        return name + (from == end.verse ? ", verset \(from)" : ", versets \(from) à \(end.verse)")
    }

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

    // La seule place que désigne la demande, sinon rien.
    func passage(_ query: String) -> Position? {
        let places = corpus.landings(query, at: position).list
        return places.count == 1 ? places[0].position : nil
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
        study.clearOutcome()
        let prior = home ?? position
        // Après une visite, toucher un mot de la page n’engage à rien. La tourner, si.
        let passing = visiting || (home != nil && next != home && corpus.mushaf.page(of: next) == page)
        position = next
        selectedWord = focusWord ? next : nil
        if !passing { settle(from: prior) }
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

    func step(_ delta: Int, focusWord: Bool = false) {
        let offset = reading.distance(position) + delta
        if offset < 0 { open(position.chapter - 1, fromEnd: true, focusWord: focusWord) }
        else if offset >= reading.wordCount { open(position.chapter + 1, focusWord: focusWord) }
        else { choose(reading.position(at: offset), focusWord: focusWord) }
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

    func stepTranslation(_ delta: Int, focusWord: Bool = false) {
        if let next = adjacentVerse(delta) { select(next, focusWord: focusWord) }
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

    static func reads(_ bytes: Data) -> Bool { (try? JSONDecoder().decode(Duration.self, from: bytes)) != nil }

    var seconds: Double { duration.total }
    var todaySeconds: Double { Calendar.current.isDateInToday(duration.date) ? duration.today : 0 }

    static func elapsed(_ seconds: Double) -> String {
        let n = Int(seconds)
        return n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60)
                         : String(format: "%02d:%02d", n / 60, n % 60)
    }

    // Au repos, des secondes qui défilent attireraient l’œil pour rien.
    static func minutes(_ seconds: Double) -> String {
        let n = max(0, Int(seconds / 60))
        return n < 60 ? "\(n)\u{00A0}min" : String(format: "%d\u{00A0}h\u{00A0}%02d", n / 60, n % 60)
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
    static func verseBands(for selection: Position, on page: Int, regions: [WordRegion], hidden: Set<Position>, lead: CGFloat = 0) -> [CGRect] {
        bands(on:page,regions:regions,lead:lead) { $0.key == selection.key && !hidden.contains($0) }
    }

    static func markerBands(for mark:PassageMark, on page:Int, regions:[WordRegion], lead:CGFloat = 0) -> [CGRect] {
        bands(on:page,regions:regions,lead:lead) { mark.contains($0) }
    }

    private static func bands(on page:Int, regions:[WordRegion], lead:CGFloat, include:(Position)->Bool) -> [CGRect] {
        var result: [CGRect] = []
        var previousRow: Int?
        for item in regions {
            guard include(item.position) else {
                previousRow = nil
                continue
            }
            let frame = item.rect(page: page, lead: lead)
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

enum MarkerTone: String, Codable, CaseIterable {
    case honey, rose, sky, violet
    var name: String {
        switch self {
        case .honey: return "Miel"
        case .rose: return "Rose"
        case .sky: return "Ciel"
        case .violet: return "Lavande"
        }
    }
}

struct PassageMark: Identifiable, Codable, Equatable {
    let id: UUID
    let first: Position
    let last: Position
    var tone: MarkerTone

    init(_ a: Position, _ b: Position, tone: MarkerTone, id: UUID = UUID()) {
        self.id = id
        (first, last) = a.order <= b.order ? (a,b) : (b,a)
        self.tone = tone
    }

    func contains(_ p: Position) -> Bool { (first.order...last.order).contains(p.order) }

    var reference: String {
        let start = "\(first.chapter):\(first.verse)"
        if first.key == last.key { return first.verse == 0 ? "Basmala" : start }
        return start + " – " + (first.chapter == last.chapter ? "\(last.verse)" : "\(last.chapter):\(last.verse)")
    }

    func excerpt(in corpus: Corpus) -> String {
        guard let book = try? corpus.read(first.chapter), book.contains(first) else { return "" }
        let start = book.distance(first)
        let end = last.chapter == first.chapter ? book.distance(last) : book.wordCount - 1
        let words = (start...min(end,start+9)).map { offset -> String in
            let p = book.position(at:offset)
            return book.verse(p.verse).words[p.index].arabic
        }
        return words.joined(separator:" ") + (end-start >= 10 || last.chapter != first.chapter ? " …" : "")
    }
}

struct MarkerDraft: Equatable {
    var tone: MarkerTone
    var anchor: Position?
    var end: Position?
    var editing: UUID?
    var selection: PassageMark? {
        guard let anchor else { return nil }
        return PassageMark(anchor,end ?? anchor,tone:tone,id:id)
    }
    let id = UUID()
}

// Les coordonnées suivent les mots, y compris si l’édition change de page.
extension Reader {
    private static let markerStorageKey: String = {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-Surligner") { return "preview.highlights." + UUID().uuidString }
        #endif
        return "reader.highlights"
    }()

    func beginMarker(at start: Position? = nil, through end: Position? = nil) {
        guard !study.exam, !study.masked else { return }
        markerUndo = nil
        marker = MarkerDraft(tone:MarkerTone(rawValue:defaults.string(forKey:"reader.markerTone") ?? "") ?? .honey)
        if let start {
            if let end {
                marker?.anchor = start
                marker?.end = end
            } else { pickMarkerWord(start) }
        }
    }

    func pickMarkerWord(_ p: Position) {
        guard var draft = marker, corpus.mushaf.page(of:p) != nil else { return }
        if draft.anchor != nil {
            draft.end = p
        } else if let old = highlights.first(where:{ $0.contains(p) }) {
            draft = MarkerDraft(tone:old.tone,anchor:old.first,end:old.last,editing:old.id)
        } else {
            draft.anchor = p
        }
        marker = draft
    }

    func selectWholeVerse() {
        guard let p = marker?.anchor, let book = try? corpus.read(p.chapter), book.contains(p) else { return }
        marker?.anchor = Position(chapter:p.chapter,verse:p.verse,index:0)
        marker?.end = Position(chapter:p.chapter,verse:p.verse,index:book.verse(p.verse).words.count - 1)
    }

    private func adjacent(to p: Position, by delta: Int) -> Position? {
        guard let n = corpus.mushaf.page(of:p) else { return nil }
        let page = corpus.mushaf.pages[n-1]
        guard let i = page.firstIndex(where:{ $0.position == p }) else { return nil }
        if page.indices.contains(i+delta) { return page[i+delta].position }
        let target = n - 1 + delta
        guard corpus.mushaf.pages.indices.contains(target) else { return nil }
        let other = corpus.mushaf.pages[target]
        return delta > 0 ? other.first?.position : other.last?.position
    }

    func saveMarker() {
        guard let draft = marker, let next = draft.selection,
              !study.exam, !study.masked,
              corpus.mushaf.page(of:next.first) != nil, corpus.mushaf.page(of:next.last) != nil else { return }
        // Un chevauchement ne doit repeindre que les mots choisis.
        var updated = [next]
        for old in highlights where old.id != draft.editing {
            if old.last.order < next.first.order || old.first.order > next.last.order {
                updated.append(old)
                continue
            }
            if old.first.order < next.first.order, let before = adjacent(to:next.first,by:-1) {
                updated.append(PassageMark(old.first,before,tone:old.tone))
            }
            if old.last.order > next.last.order, let after = adjacent(to:next.last,by:1) {
                updated.append(PassageMark(after,old.last,tone:old.tone))
            }
        }
        defaults.set(next.tone.rawValue,forKey:"reader.markerTone")
        storeMarks(updated, message:draft.editing == nil ? "Passage surligné" : "Surlignage modifié")
    }

    func eraseMarker(_ id: UUID) {
        storeMarks(highlights.filter { $0.id != id }, message:"Surlignage retiré")
    }

    private func storeMarks(_ list: [PassageMark], message: String?) {
        guard let data = try? JSONEncoder().encode(list) else { return }
        markerUndo = message.map { (UUID(),$0,highlights) }
        marker = nil
        highlights = list
        defaults.set(data,forKey:Self.markerStorageKey)
    }

    func undoMarker() {
        if let old = markerUndo { storeMarks(old.list,message:nil) }
    }
}
