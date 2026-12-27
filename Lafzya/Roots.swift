import Foundation
import SQLite3

// Les mots du Coran réunis par mot de base, puis par racine. Outils/racines.py prépare tout :
// l’iPhone lit seulement les lignes affichées, sans charger les 77 000 mots en mémoire.
final class Roots {
    // Un mot arabe tel qu’il s’affiche, avec la place des lettres de sa racine en unités UTF-16.
    struct Form: Equatable {
        let text: String
        let root: [NSRange]

        // Les signes de pause, de prosternation et de division appartiennent à la page, pas au mot.
        // Le masque suit le texte écrit : une lettre garde sa couleur quand un signe retiré la précède.
        init(_ written: String, mask: Int = 0) {
            let units = Array(written.utf16)
            let last = units.lastIndex { (0x0621...0x064A).contains($0) || $0 == 0x0671 } ?? 0
            var kept: [UInt16] = [], ranges: [NSRange] = []
            for (i, unit) in units.enumerated() {
                switch unit {
                case 0x06D6...0x06DB, 0x06DE, 0x06E4, 0x06E9, 0x200E, 0x200F: continue
                // Le petit sīn se lit dans trois mots. Après la dernière lettre, il marque une pause.
                case 0x06DC where i > last: continue
                case 0x0020 where kept.isEmpty || i > last: continue
                default: break
                }
                if mask >> i & 1 == 1 {
                    if let open = ranges.last, NSMaxRange(open) == kept.count {
                        ranges[ranges.count - 1].length += 1
                    } else {
                        ranges.append(NSRange(location: kept.count, length: 1))
                    }
                }
                kept.append(unit)
            }
            text = String(decoding: kept, as: UTF16.self)
            root = ranges
        }
    }

    struct Root: Equatable {
        let id: Int
        let letters: String
        let words: Int
    }

    // Un mot du dictionnaire. Sans racine ou seul de sa racine, il n’a pas de sens propre dans la base.
    struct Lemma: Identifiable, Equatable {
        let id: Int
        let kind: Learning.Category?
        let uses: Int
        let form: Form
        let meaning: String
    }

    struct Entry: Equatable {
        let lemma: Lemma
        let root: Root?
        let mask: Int
    }

    struct Use: Identifiable, Equatable {
        let position: Position
        let mask: Int
        var id: Int { position.order }
    }

    struct Passage: Equatable {
        let form: Form
        let french: String
    }

    private var database: OpaquePointer?

    init?(directory: URL) {
        let words = directory.appendingPathComponent("racines.sqlite").path
        let texts = directory.appendingPathComponent("recherche.sqlite").path
        // Le texte des versets vient de l’index de recherche, déjà dans l’application.
        guard sqlite3_open_v2(words, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              attach(texts) else {
            sqlite3_close(database)
            database = nil
            return nil
        }
    }

    deinit { sqlite3_close(database) }

    private func attach(_ path: String) -> Bool {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(database, "ATTACH DATABASE ?1 AS texts", -1, &statement, nil) == SQLITE_OK else { return false }
        sqlite3_bind_text(statement, 1, path, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        return sqlite3_step(statement) == SQLITE_DONE
    }

    // Chaque lecture passe par une clé : quelques microsecondes, sans tâche de fond.
    private func rows<Row>(_ sql: String, _ keys: Int..., read: (OpaquePointer) -> Row) -> [Row] {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return [] }
        for (i, key) in keys.enumerated() { sqlite3_bind_int64(statement, Int32(i + 1), Int64(key)) }
        var list: [Row] = []
        while sqlite3_step(statement) == SQLITE_ROW { list.append(read(statement)) }
        return list
    }

    private static func number(_ row: OpaquePointer, _ i: Int32) -> Int { Int(sqlite3_column_int64(row, i)) }
    private static func text(_ row: OpaquePointer, _ i: Int32) -> String {
        sqlite3_column_text(row, i).map { String(cString: $0) } ?? ""
    }

    private static let fields = "l.id,l.category,l.uses,l.ar,l.mask,l.fr"
    private static func lemma(_ row: OpaquePointer) -> Lemma {
        Lemma(id: number(row, 0), kind: Learning.Category(rawValue: UInt8(truncatingIfNeeded: number(row, 1))), uses: number(row, 2),
              form: Form(text(row, 3), mask: number(row, 4)), meaning: text(row, 5))
    }

    func entry(at position: Position) -> Entry? {
        let p = position.numbered
        let sql = "SELECT \(Self.fields),u.mask,r.id,r.letters,r.words FROM uses u JOIN lemmas l ON l.id=u.lemma "
            + "LEFT JOIN roots r ON r.id=l.root WHERE u.k=?1 AND u.i=?2"
        return rows(sql, p.key, p.index) { row in
            let words = Self.number(row, 9)
            return Entry(lemma: Self.lemma(row),
                         root: words == 0 ? nil : Root(id: Self.number(row, 7), letters: Self.text(row, 8), words: words),
                         mask: Self.number(row, 6))
        }.first
    }

    // Du mot le plus fréquent au plus rare.
    func family(of root: Root) -> [Lemma] {
        rows("SELECT \(Self.fields) FROM lemmas l WHERE l.root=?1 ORDER BY l.id", root.id, read: Self.lemma)
    }

    func uses(of lemma: Lemma) -> [Use] {
        rows("SELECT k,i,mask FROM uses WHERE lemma=?1 ORDER BY k,i", lemma.id) { row in
            let k = Self.number(row, 0)
            return Use(position: Position(chapter: k / 1000, verse: k % 1000, index: Self.number(row, 1)),
                       mask: Self.number(row, 2))
        }
    }

    // Tout ce que ce mot veut dire dans le Coran, chaque sens une seule fois.
    func meanings(of lemma: Lemma) -> [String] {
        rows("SELECT DISTINCT w.fr FROM uses u JOIN texts.words w ON w.k=u.k AND w.i=u.i WHERE u.lemma=?1", lemma.id) { Self.text($0, 0) }
    }

    func passage(_ use: Use, in corpus: Corpus) -> Passage? {
        let p = use.position
        let sql = "SELECT w.ar,v.fr FROM texts.words w JOIN texts.verses v ON v.k=w.k WHERE w.k=?1 AND w.i=?2"
        return rows(sql, p.key, p.index) { row in
            let verse = Self.text(row, 1)
            return Passage(form: Form(Self.text(row, 0), mask: use.mask),
                           french: Self.excerpt(verse, around: corpus.frenchRange(at: p, in: verse)))
        }.first
    }

    // Deux lignes de français autour du mot, coupées entre deux mots. Sans repère, le début du verset.
    static func excerpt(_ verse: String, around word: NSRange?, limit: Int = 66) -> String {
        var units = Array(verse.utf16)
        let space: Set<UInt16> = [0x20, 0xA0, 0x202F]
        let stop = Set(",;:.!?".utf16), apostrophe: UInt16 = 0x2019
        // Même longueur, donc mêmes repères : apostrophe courbe, espace fixe avant un signe double.
        for i in units.indices {
            if units[i] == 0x27 { units[i] = apostrophe }
            if units[i] == 0x20, i + 1 < units.count, "!?:;»".utf16.contains(units[i + 1]) { units[i] = 0xA0 }
        }
        var start = word?.location ?? 0, end = word.map(NSMaxRange) ?? 0
        while end > start, space.contains(units[end - 1]) || stop.contains(units[end - 1]) { end -= 1 }
        while start < end, space.contains(units[start]) { start += 1 }
        var low = 0, high = units.count
        if units.count > limit {
            let rest = max(0, limit - (end - start))
            // Un peu moins de la moitié avant le mot, davantage quand le verset se termine.
            let before = min(start, max(rest * 45 / 100, rest - (units.count - end)))
            low = start - before
            high = min(units.count, end + rest - before)
            while low > 0, low < start, !space.contains(units[low - 1]), units[low - 1] != apostrophe { low += 1 }
            while high < units.count, high > end, !space.contains(units[high]), !stop.contains(units[high]) { high -= 1 }
        }
        let head = low > 0, tail = high < units.count
        // Ni ponctuation, ni tiret, ni fermeture de la phrase précédente au début.
        while low < start, space.contains(units[low]) || stop.contains(units[low]) || "-»”)]".utf16.contains(units[low]) { low += 1 }
        while high > max(low, end), space.contains(units[high - 1]) || ",;:".utf16.contains(units[high - 1]) { high -= 1 }
        var text: [UInt16] = []
        for unit in units[low..<max(low, high)] {
            guard space.contains(unit), let last = text.last, space.contains(last) else { text.append(unit); continue }
            if unit == 0xA0 { text[text.count - 1] = unit }
        }
        return (head ? "… " : "") + String(decoding: text, as: UTF16.self) + (tail ? " …" : "")
    }
}

extension Word {
    // Le sens en titre de la fiche : ni ponctuation du verset, ni guillemet resté seul, ni crochets vides.
    var heading: String {
        var text = french.replacingOccurrences(of: "[]", with: "")
        for (open, close) in [("«", "»"), ("“", "”")]
        where text.components(separatedBy: open).count != text.components(separatedBy: close).count {
            text = text.replacingOccurrences(of: open, with: "").replacingOccurrences(of: close, with: "")
        }
        // Le tiret de « non- » appartient au mot, celui d’un dialogue à la phrase.
        let edges = "^(?:[\\s.,;:!?…]|-\\s)+|(?:[\\s.,;:!?…]|(?<!\\p{L})-)+$"
        text = text.replacingOccurrences(of: edges, with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\s{2,}", with: " ", options: .regularExpression)
        // Quelques prépositions restent sans équivalent dans la phrase française.
        return text.isEmpty ? "Non traduit ici" : text.prefix(1).uppercased() + text.dropFirst()
    }
}
