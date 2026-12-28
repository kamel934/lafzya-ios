import Foundation

enum ListeningMode: Equatable {
    case anywhere
    case fromVerse
}

struct RecitationLocation: Equatable {
    let chapter: Int
    let verse: Int
    let word: Int

    // Tilawa compte depuis 1. Le nom composé de 37:130 occupe une seule zone dans Lafzya.
    func position(in atlas: Mushaf) -> Position? {
        guard chapter > 0, verse > 0, word > 0 else { return nil }
        let index = (chapter == 37 && verse == 130 && word == 4) ? 2 : word - 1
        let result = Position(chapter: chapter, verse: verse, index: index)
        return atlas.page(of: result) == nil ? nil : result
    }
}

enum ListeningState: Equatable {
    case off, preparing, searching, ambiguous, following, stopping
}

// Un mot que le moteur croit entendre, et le premier mot du passage où il le place.
struct LiveGuess {
    let word: Position
    let first: Position
    var confidence = 1.0
}

// La traduction en direct suit la voix d’un autre : un imam, une radio, une vidéo.
// Un mot certain qui continue le passage est suivi aussitôt, un saut se confirme au mot suivant.
// Avant d’être certain, le moteur propose plusieurs passages. La suite du verset affiché, la basmala
// ou un refrain de la même sourate suffisent alors : le français n’attend pas pour rien.
struct LiveTrail {
    // Après un long silence, le moteur poursuit parfois de lui-même la récitation déjà finie.
    // Une écoute neuve le remplace : elle n’a aucun souvenir.
    static let rest = 8.0
    // Au-delà, le moteur n’a encore rien reconnu.
    private static let limit = 48

    private(set) var place: Position?
    // Vrai quand la voix dit autre chose que le verset affiché, sans que son passage soit déjà trouvé.
    private(set) var lost = false
    private var fresh = true
    private var run: [Position] = []

    mutating func restart() {
        fresh = true
        lost = false
        run = []
    }

    // `words` donne les mots arabes d’un verset, sans leurs signes, et `count` le nombre de versets d’une sourate.
    mutating func hear(_ guesses: [LiveGuess], certain: Bool, words: (Position) -> [String], count: (Int) -> Int) -> Bool {
        let next = guesses.isEmpty ? nil : certain ? confirm(guesses[0], count) : settle(guesses, words, count)
        guard let next else {
            if !certain { lost = place == nil || !guesses.contains { $0.word == place } }
            return false
        }
        lost = false
        guard next != place else { return false }
        place = next
        fresh = false
        run = []
        return true
    }

    private mutating func confirm(_ best: LiveGuess, _ count: (Int) -> Int) -> Position? {
        let next = best.word
        // Le moteur redonne parfois le dernier mot dans un silence : personne n’a récité.
        if next == place { run = []; return nil }
        // La basmala ouvre presque toutes les sourates : elle ne ramène pas à la première page.
        if let place, !fresh, place.chapter != 1, next.key == Position.start.key { return nil }
        if let last = run.last, next.follows(last, count) { run.append(next) } else { run = [next] }
        guard let place, !fresh, !next.follows(place, count) else { return next }
        // Le passage reconnu partait du verset affiché : il en est la suite, même quelques versets plus loin.
        if best.first.follows(place, count), next.chapter == place.chapter, next.order > place.order { return next }
        return run.count > 1 ? next : nil
    }

    private func settle(_ guesses: [LiveGuess], _ words: (Position) -> [String], _ count: (Int) -> Int) -> Position? {
        guard guesses.count < Self.limit else { return nil }
        if let place {
            let next = guesses.filter { guess in
                guard guess.confidence >= 0.05, guess.word.follows(place, count) else { return false }
                // Un seul mot ne suffit pas, et un verset ne commence pas par son milieu.
                return (guess.word.key == place.key || guess.word.index < 6)
                    && (guess.word.key != guess.first.key || guess.word.index > guess.first.index)
            }.map(\.word).min { $0.order < $1.order }
            if let next { return next }
        }
        let start = Position.start
        if fresh, guesses.count <= 16, place?.key != start.key {
            let opening = guesses.first { guess in
                guess.word.key == start.key && guess.first.key == start.key && (guess.first == start || guess.word.index > 1)
            }
            if let opening { return opening.word }
        }
        guard run.isEmpty, let best = guesses.first else { return nil }
        // Les mêmes mots existent ailleurs dans le Coran : s’ils suivent le verset affiché, c’est lui qui continue.
        if let place, best.word.key == best.first.key, best.word.index > best.first.index {
            let text = words(best.word)
            if text.indices.contains(best.word.index), let next = follow(place, Array(text[best.first.index...best.word.index]), words) { return next }
        }
        // Un refrain : partout le même mot du verset, dans une seule sourate.
        guard guesses.count > 1, best.word.index > 1, best.word.chapter != place?.chapter,
              guesses.allSatisfy({ $0.word.chapter == best.word.chapter && $0.word.index == best.word.index }) else { return nil }
        return guesses.map(\.word).min { $0.order < $1.order }
    }

    // Où ces mots continuent-ils le verset affiché ? Plus loin dans ce verset, sinon au début du suivant.
    private func follow(_ place: Position, _ heard: [String], _ words: (Position) -> [String]) -> Position? {
        let verse = words(place), size = heard.count
        for start in max(0, place.index + 1 - size)...(place.index + 1) where start + size > place.index && start + size <= verse.count {
            if Array(verse[start..<(start + size)]) == heard {
                return Position(chapter: place.chapter, verse: place.verse, index: start + size - 1)
            }
        }
        let next = Position(chapter: place.chapter, verse: place.verse + 1, index: size - 1)
        return Array(words(next).prefix(size)) == heard ? next : nil
    }
}

private extension Position {
    // Plus loin dans le même verset, dans le verset d’après, ou au début de la sourate d’après.
    // Dans une prière, n’importe quel passage peut suivre la Fatiha.
    func follows(_ p: Position, _ count: (Int) -> Int) -> Bool {
        if chapter == p.chapter { return verse == p.verse ? index >= p.index : verse == p.verse + 1 }
        return p.chapter != 1 && chapter == p.chapter + 1 && verse == 1 && p.verse == count(p.chapter)
    }
}

// Le moteur classe « incertaine » une erreur entendue au milieu d’un verset dès que la suite ne
// l’aide plus à trancher. Bien entendue et là où l’on récite, elle compte.
enum HeardSlip {
    static let floor = 0.55
    static func counts(_ kind: Slip, confidence: Double, at p: Position, last: Position?) -> Bool {
        guard kind == .wrong || kind == .omitted || kind == .skipped, confidence >= floor, let last else { return false }
        return p.chapter == last.chapter && abs(p.verse - last.verse) <= 1
    }
}

// Les mots laissés derrière la voix sans avoir été dits. Quand on récite autre chose au milieu
// d’un verset, le moteur perd sa place puis reprend plus loin sans rien signaler.
struct MissedWords {
    static let limit = 30
    private var gap: [Position] = []
    private var edge: Position?
    private var resting = false

    // Pendant une pause, la voix n’est plus suivie : rien n’est manqué.
    mutating func rest() { gap = []; edge = nil; resting = true }

    // Arrivé au bout, plus rien ne viendra confirmer.
    mutating func finish() -> [Position] {
        defer { gap = []; edge = nil }
        return gap
    }

    // Rend les mots manqués une fois que la récitation a continué après eux.
    mutating func hear(_ next: Position, from start: Position?, after last: Position?, in book: Reading) -> [Position] {
        guard next != last, book.contains(next) else { return [] }
        let end = book.distance(next)
        let first = start.flatMap { book.contains($0) ? min(book.distance($0), end) : nil } ?? end
        var missed: [Position] = []
        // La récitation est passée à une autre sourate : ces mots n’ont plus de place dans celle-ci.
        if let old = edge, !book.contains(old) {
            if next.order > old.order { missed = gap }
            gap = []
        }
        gap.removeAll { (first...end).contains(book.distance($0)) }
        if let edge, !gap.isEmpty, end > book.distance(edge) { missed = gap; gap = [] }
        if gap.isEmpty { edge = nil }
        defer { resting = false }
        guard !resting, let last, book.contains(last) else { return missed }
        let from = book.distance(last) + 1
        if from < first, first - from <= Self.limit {
            gap = (from..<first).map { book.position(at: $0) }
            edge = next
        }
        return missed
    }
}

// Ne jamais avancer le lecteur sur une hypothèse isolée éloignée du passage.
struct PassageOrder {
    enum Decision: Equatable {
        case accept, wait, skip([Int]), foreign(Position)
    }
    private var candidate: Position?
    private var reported = false

    mutating func inspect(last: Position?, next: Position, start: Position?, book: Reading) -> Decision {
        guard let last, book.contains(last) else { return .accept }
        let other = next.chapter != last.chapter
        if other && last == book.last && next.chapter == last.chapter + 1 &&
            (next.verse == 1 || (start?.chapter == next.chapter && start?.verse == 1)) {
            candidate = nil; reported = false
            return .accept
        }
        let first = last.verse + 1
        if !other && (next.verse == last.verse || next.verse == first) {
            candidate = nil; reported = false
            return .accept
        }
        if !other && next.verse < last.verse { return .wait }
        let prior = candidate
        candidate = next
        guard let prior, prior.chapter == next.chapter, next.order >= prior.order,
              next.verse <= prior.verse + 1 else { return .wait }
        if other {
            guard !reported else { return .wait }
            reported = true
            let expected = book.position(at:book.distance(last)+1)
            return .foreign(expected)
        }
        // Un événement peut couvrir plusieurs versets très courts. L'origine de la
        // fenêtre seule ne prouve pas qu'ils ont été prononcés.
        candidate = nil; reported = false
        return .skip(Array(first..<prior.verse))
    }
}
