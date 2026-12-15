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

    var status: String? {
        switch self {
        case .preparing: return "Préparation du micro…"
        case .searching: return "Récite, je cherche le verset…"
        case .ambiguous: return "Plusieurs passages possibles. Continue…"
        case .stopping: return "Arrêt du micro…"
        case .off, .following: return nil
        }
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
