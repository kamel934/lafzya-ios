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

// La traduction en direct suit la voix d’un autre : un imam, une radio, une vidéo.
// Un mot qui continue le passage est suivi aussitôt. Après un silence, le moteur poursuit parfois
// de lui-même la récitation déjà finie : la suite doit alors se confirmer. Un saut aussi.
struct LiveTrail {
    private(set) var place: Position?
    private var heard = 0.0
    private var run: [Position] = []

    // Le temps est celui de l’audio reçu, en millisecondes.
    mutating func hear(_ next: Position, at ms: Double) -> Bool {
        // La basmala ouvre presque toutes les sourates : elle ne ramène pas à la première page.
        if let place, place.chapter != 1, next.key == Position.start.key { return false }
        // Le moteur redonne parfois le dernier mot dans un silence : personne n’a récité.
        if next == place && run.isEmpty { return false }
        let need: Int
        if let place { need = !next.follows(place) ? 2 : ms - heard < 8000 ? 1 : 4 } else { need = 1 }
        if let last = run.last, next.follows(last) { run.append(next) } else { run = [next] }
        guard run.count >= need else { return false }
        place = next
        heard = ms
        run = []
        return true
    }
}

private extension Position {
    // Plus loin dans le même verset, ou dans le verset d’après.
    func follows(_ p: Position) -> Bool {
        chapter == p.chapter && (verse == p.verse ? index >= p.index : verse == p.verse + 1)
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
