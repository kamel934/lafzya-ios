import Foundation
import SQLite3

struct SearchHit: Identifiable, Sendable {
    let position: Position
    let arabic, gloss, passage, meaning: String
    var id: String { position.id }
}

enum LocalSearch {
    enum Scope { case identical, variants, word, translation }

    static func fold(_ text: String) -> String {
        let raw = text.lowercased().replacingOccurrences(of: "œ", with: "oe")
            .replacingOccurrences(of: "ٱ", with: "ا").replacingOccurrences(of: "ـ", with: "")
            .decomposedStringWithCanonicalMapping
        var result = ""
        for c in raw.unicodeScalars {
            switch c.properties.generalCategory {
            case .nonspacingMark, .enclosingMark, .spacingMark: continue
            default:
                if c.properties.isAlphabetic || c.properties.numericType != nil { result.unicodeScalars.append(c) }
                else if !result.isEmpty && result.last != " " { result += " " }
            }
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    static func find(_ query: String, in file: URL, scope: Scope, limit: Int = 30) throws -> [SearchHit] {
        let key = fold(query)
        guard !key.isEmpty else { return [] }
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        guard sqlite3_open_v2(file.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        let words = "SELECT w.k,i,w.ar,w.fr,v.ar,v.fr FROM words w JOIN verses v ON w.k=v.k WHERE "
        let sql: String
        switch scope {
        case .identical: sql = words + "w.ar=?1 ORDER BY length(v.ar),w.k,i"
        case .variants: sql = words + "w.a=?2 AND w.ar<>?1 ORDER BY length(v.ar),w.k,i"
        case .word:
            sql = words + "(w.a=?2 OR instr(' '||w.f||' ',' '||?2||' ')) ORDER BY (w.ar=?1) DESC,w.k,i"
        case .translation:
            sql = "SELECT k,0,'','',ar,fr FROM verses WHERE instr(' '||f||' ',' '||?2||' ') OR instr(' '||a||' ',' '||?2||' ') ORDER BY k"
        }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(database, sql + " LIMIT ?3", -1, &stmt, nil) == SQLITE_OK else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, query, -1, copy)
        sqlite3_bind_text(stmt, 2, key, -1, copy)
        sqlite3_bind_int64(stmt, 3, Int64(limit))
        func field(_ i: Int32) -> String { String(cString: sqlite3_column_text(stmt, i)) }
        var hits = [SearchHit]()
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_DONE: return hits
            case SQLITE_ROW:
                let k = Int(sqlite3_column_int(stmt, 0))
                let p = Position(chapter: k/1000, verse: k%1000, index: Int(sqlite3_column_int(stmt, 1)))
                hits.append(SearchHit(position: p, arabic: field(2), gloss: field(3), passage: field(4), meaning: field(5)))
            default: throw CocoaError(.fileReadCorruptFile)
            }
        }
    }
}

struct Continuation {
    let prefix: String
    let answer, alternative: Word
    let at, other: Position

    static func make(_ start: Position, pair: Echo, corpus: Corpus) throws -> Self? {
        let a = try corpus.read(start.chapter), b = try corpus.read(pair.chapter)
        let x = a.verse(start.verse).words, y = b.verse(pair.verse).words
        func next(_ book: Reading, _ verse: Int, _ offset: Int) -> Position? {
            let p = Position(chapter: book.chapter.id, verse: verse, index: 0)
            let n = book.distance(p) + offset
            return n < book.wordCount ? book.position(at: n) : nil
        }
        let left = x.map { LocalSearch.fold($0.arabic) }, right = y.map { LocalSearch.fold($0.arabic) }
        var best: Self?
        var length = 1
        for i in x.indices where !pair.left.contains(i) {
            for j in y.indices where !pair.right.contains(j) && left[i] == right[j] {
                var n = 1
                while i+n < x.count && j+n < y.count && left[i+n] == right[j+n] { n += 1 }
                guard n > length, let p = next(a,start.verse,i+n), let q = next(b,pair.verse,j+n) else { continue }
                let u = a.verse(p.verse).words[p.index], v = b.verse(q.verse).words[q.index]
                guard LocalSearch.fold(u.arabic) != LocalSearch.fold(v.arabic) else { continue }
                best = Self(prefix: x[i..<(i+n)].map(\.arabic).joined(separator: " "),
                            answer: u, alternative: v, at: p, other: q)
                length = n
            }
        }
        return best
    }
}
