import Foundation
import SQLite3

struct SearchHit: Identifiable, Sendable {
    let position: Position
    let arabic, gloss, passage, meaning: String
    var id: String { position.id }
}

// Un même mot s’écrit de plusieurs façons. Ces règles rapprochent ce qui est tapé de ce qui est dans l’app.
enum Spelling {
    private static let endings = ["issaient", "issions", "issent", "issant", "eraient", "erions", "aient", "erais", "erait", "erons", "eront",
                                  "erent", "antes", "ement", "ants", "ante", "ions", "iez", "ees", "ant", "ent", "ons", "era", "ait", "ais",
                                  "er", "ez", "ee", "es", "ir", "it", "is", "e", "s", "x"]
    private static let twins = ["cieux": "ciel", "yeux": "oeil"]

    // En français : le singulier et le pluriel, le masculin et le féminin, les formes d’un verbe.
    static func family(_ word: String) -> String {
        if let twin = twins[word] { return twin }
        let size = word.utf8.count
        if size > 5 && word.hasSuffix("aux") { return word.dropLast(3) + "al" }
        for end in endings where size - end.utf8.count > 3 && word.hasSuffix(end) { return String(word.dropLast(end.utf8.count)) }
        return word
    }

    // Une faute pour un mot de cinq lettres, deux à partir de huit. Un mot plus court se cherche tel quel.
    static func slips(_ word: String) -> Int { word.count < 5 ? 0 : word.count < 8 ? 1 : 2 }

    // Lettres ajoutées, oubliées, changées ou inversées entre deux mots. Rien au-delà de `limit`.
    static func distance(_ a: String, _ b: String, limit: Int) -> Int? {
        let x = Array(a.unicodeScalars), y = Array(b.unicodeScalars)
        guard abs(x.count - y.count) <= limit else { return nil }
        var before = [Int](), last = Array(0...y.count)
        for i in x.indices {
            var row = [i + 1]
            for j in y.indices {
                var best = min(last[j + 1] + 1, row[j] + 1)
                best = min(best, last[j] + (x[i] == y[j] ? 0 : 1))
                if i > 0, j > 0, x[i] == y[j - 1], x[i - 1] == y[j] { best = min(best, before[j - 1] + 1) }
                row.append(best)
            }
            if row.min()! > limit { return nil }
            before = last
            last = row
        }
        return last[y.count] <= limit ? last[y.count] : nil
    }

    // Les mots d’un texte français qui ont été trouvés, pour les montrer en gras.
    static func marks(_ found: Set<String>, in text: String) -> [Range<String.Index>] {
        var result = [Range<String.Index>](), i = text.startIndex
        while i < text.endIndex {
            guard text[i].isLetter || text[i].isNumber else { i = text.index(after: i); continue }
            var j = i
            while j < text.endIndex, text[j].isLetter || text[j].isNumber { j = text.index(after: j) }
            if found.contains(LocalSearch.fold(String(text[i..<j]))) { result.append(i..<j) }
            i = j
        }
        return result
    }

    // MARK: L’arabe écrit

    // Le mot tel qu’on le tape aujourd’hui, avec puis sans les petits alifs du Moushaf : العالمين, الرحمن.
    static func modern(_ word: String) -> [String] {
        let scalars = Array(word.unicodeScalars)
        var full = "", short = ""
        func add(_ c: Unicode.Scalar) { full.unicodeScalars.append(c); short.unicodeScalars.append(c) }
        for (i, c) in scalars.enumerated() {
            switch c.value {
            case 0x622, 0x623, 0x625, 0x627, 0x671: add("ا")
            case 0x670: full += "ا"
            case 0x629: add("ه")
            case 0x649, 0x6E7: add("ي")
            case 0x6E8: add("ن")
            // Un waw surmonté d’un petit alif se lit « a » : ٱلصَّلَوٰة s’écrit الصلاة.
            case 0x648 where i + 1 < scalars.count && scalars[i + 1].value == 0x670: short += "و"
            // Un petit waw ou un petit ya compte pour une lettre au milieu d’un mot : داوود, يحيي.
            case 0x6E5, 0x6E6:
                let inside = scalars[(i + 1)...].contains { (0x621...0x64A).contains($0.value) && $0.value != 0x640 }
                if inside || (c.value == 0x6E6 && i > 1 && scalars[i - 2].value == 0x64A) { full += c.value == 0x6E5 ? "و" : "ي" }
            case 0x621...0x63A, 0x641...0x64A: add(c)
            default: continue
            }
        }
        // « La nuit » porte un seul lam dans le Moushaf.
        full = full.replacingOccurrences(of: "اليل", with: "الليل")
        return full == short ? [full] : [full, short]
    }

    // Le même mot sans ce qui est collé devant lui : et, donc, par, pour, comme, l’article.
    static func bare(_ word: String) -> [String] {
        var result = [String](), rest = Substring(word)
        for group in ["وف", "بكل"] {
            if let first = rest.first, group.contains(first), rest.count > 3 { rest = rest.dropFirst(); result.append(String(rest)) }
        }
        for part in [Substring(word), rest] where part.count > 4 && (part.hasPrefix("ال") || part.hasPrefix("لل")) {
            result.append(String(part.dropFirst(2)))
        }
        return result
    }

    // Les consonnes seules, une par octet : le reste change trop d’une écriture à l’autre.
    static func bones(_ word: String) -> [UInt8] {
        var result = [UInt8]()
        let scalars = Array(word.unicodeScalars)
        for (i, c) in scalars.enumerated() {
            switch c.value {
            case 0x648 where i + 1 < scalars.count && scalars[i + 1].value == 0x670: continue
            case 0x629: result.append(0x47)
            case 0x649, 0x6E7: result.append(0x4A)
            case 0x6E8: result.append(0x46)
            case 0x628, 0x62A...0x63A, 0x641...0x648, 0x64A: result.append(UInt8(c.value & 0x7F))
            default: continue
            }
        }
        return result
    }

    // MARK: L’arabe en lettres latines

    // Un son : la lettre qui le représente, et les lettres arabes qui peuvent l’écrire.
    struct Sound { let key: Character; let letters: String }

    private static let pairs: [String: Sound] = [
        "ch": Sound(key: "c", letters: "ش"), "sh": Sound(key: "c", letters: "ش"), "kh": Sound(key: "k", letters: "خ"),
        "gh": Sound(key: "g", letters: "غ"), "th": Sound(key: "t", letters: "ث"), "dh": Sound(key: "d", letters: "ذضظ"),
        "ph": Sound(key: "f", letters: "ف"), "dj": Sound(key: "j", letters: "ج"), "ou": Sound(key: "u", letters: "و"),
        "oo": Sound(key: "u", letters: "و"), "ee": Sound(key: "i", letters: "ي"), "ce": Sound(key: "s", letters: "سص"),
        "ci": Sound(key: "s", letters: "سص")]
    private static let single: [Character: Sound] = [
        "a": Sound(key: "a", letters: "ا"), "e": Sound(key: "a", letters: "ا"), "i": Sound(key: "i", letters: "ي"), "y": Sound(key: "i", letters: "ي"),
        "o": Sound(key: "u", letters: "و"), "u": Sound(key: "u", letters: "و"), "w": Sound(key: "u", letters: "و"),
        "b": Sound(key: "b", letters: "ب"), "p": Sound(key: "b", letters: "ب"), "t": Sound(key: "t", letters: "تط"),
        "j": Sound(key: "j", letters: "ج"), "h": Sound(key: "h", letters: "هح"), "d": Sound(key: "d", letters: "دض"),
        "r": Sound(key: "r", letters: "ر"), "z": Sound(key: "z", letters: "زذظ"), "s": Sound(key: "s", letters: "سص"),
        "g": Sound(key: "g", letters: "غ"), "f": Sound(key: "f", letters: "ف"), "v": Sound(key: "f", letters: "ف"),
        "q": Sound(key: "k", letters: "ق"), "k": Sound(key: "k", letters: "كق"), "c": Sound(key: "k", letters: "كق"),
        "l": Sound(key: "l", letters: "ل"), "m": Sound(key: "m", letters: "م"), "n": Sound(key: "n", letters: "ن")]
    private static let articles: Set<String> = ["al", "el", "an", "en", "ar", "er", "as", "es", "ash", "ach", "ech", "at", "et", "ath", "ad", "ed", "adh", "az", "ez", "l"]

    // Ce qu’on entend dans un mot arabe écrit en lettres latines : « Yassine », « Ya-Sin » et « yâsîn » se rejoignent.
    // Plusieurs lectures sont possibles, selon que l’article et la dernière lettre comptent ou non.
    static func heard(_ text: String) -> [[Sound]] {
        var words = LocalSearch.fold(text).split(separator: " ").map(String.init)
        guard !words.isEmpty, words.allSatisfy({ $0.utf8.count == $0.count }) else { return [] }
        if words.count > 1 && articles.contains(words[0]) { words.removeFirst() }
        let word = words.joined()
        var spellings = [word]
        if words.count == 1 && word.count > 4 && !word.hasPrefix("allah") {
            let letters = Array(word)
            if word.hasPrefix("al") || word.hasPrefix("el") { if word.count > 5 { spellings.append(String(word.dropFirst(2))) } }
            else if "ae".contains(letters[0]) && letters[1] == letters[2] { spellings.append(String(word.dropFirst(2))) }
            else if "ae".contains(letters[0]) && letters[1...2] == letters[3...4] { spellings.append(String(word.dropFirst(3))) }
        }
        for item in spellings where item.count > 3 && (item.hasSuffix("ah") || item.hasSuffix("e")) { spellings.append(String(item.dropLast())) }
        return spellings.map { spelling in
            var result = [Sound](), rest = Substring(spelling)
            while let first = rest.first {
                if let pair = pairs[String(rest.prefix(2))] { result.append(pair); rest = rest.dropFirst(pair.key == "s" ? 1 : 2) }
                else { if let sound = single[first] { result.append(sound) }; rest = rest.dropFirst() }
            }
            // « Salah » : le « h » de la fin annonce un ة.
            if spellings.contains(spelling + "h"), result.last?.key == "a" { result[result.count - 1] = Sound(key: "a", letters: "ة") }
            return joined(result)
        }
    }

    private static func joined(_ sounds: [Sound]) -> [Sound] {
        var result = [Sound]()
        for s in sounds { if s.key != result.last?.key { result.append(s) } else if s.letters == "ة" { result[result.count - 1] = s } }
        return result
    }

    // Les prononciations d’un mot du Moushaf : avec ou sans l’article, la voyelle finale ou le « t » de la fin.
    static func spoken(_ word: String) -> [[Sound]] {
        let scalars = Array(word.unicodeScalars)
        func letters(_ part: ArraySlice<Unicode.Scalar>) -> Int { part.reduce(0) { $0 + ((0x621...0x64A).contains($1.value) || $1.value == 0x671 ? 1 : 0) } }
        var parts = [scalars[...]]
        if let first = scalars.first, first == "و" || first == "ف" {
            let rest = scalars.dropFirst(2)
            if letters(rest) > 2 { parts.append(rest) }
        }
        for i in scalars.indices.prefix(6) where i + 1 < scalars.count && scalars[i + 1] == "ل" && letters(scalars[(i + 2)...]) > 1 {
            if scalars[i].value == 0x671 || (scalars[i].value == 0x650 && i > 0 && scalars[i - 1] == "ل") { parts.append(scalars[(i + 2)...]); break }
        }
        var result = [[Sound]]()
        for part in parts {
            var end = part, last: Unicode.Scalar?
            while let c = end.last, c.properties.generalCategory == .nonspacingMark || c.properties.generalCategory == .modifierLetter, c.value != 0x670 {
                if (0x64E...0x650).contains(c.value) { last = c }
                end = end.dropLast()
            }
            for soft in [false, true] {
                guard !soft || end.contains(where: { $0 == "ذ" || $0 == "ظ" }) else { continue }
                var base = say(end, soft: soft)
                if end.first?.value == 0x671 && base.first?.key != "l" { base.insert(Sound(key: "i", letters: ""), at: 0) }
                if end.first?.value == 0x671 && base.first?.key == "l" { base.insert(Sound(key: "a", letters: ""), at: 0) }
                result.append(joined(base))
                if let last { result.append(joined(base + say([last][...], soft: false))) }
                if end.last == "ة" {
                    result.append(joined(base + [Sound(key: "t", letters: "ة")]))
                    result.append(joined(base + [Sound(key: "a", letters: "ة")]))
                }
            }
        }
        return result
    }

    private static func say(_ part: ArraySlice<Unicode.Scalar>, soft: Bool) -> [Sound] {
        var result = [Sound]()
        for i in part.indices {
            let c = part[i], next = i + 1 < part.endIndex ? part[i + 1].value : 0
            let key: Character
            switch c {
            case "ب": key = "b"
            case "ت", "ث", "ط": key = "t"
            case "ج": key = "j"
            case "ح", "ه": key = "h"
            case "خ", "ق", "ك": key = "k"
            case "د", "ض": key = "d"
            case "ذ", "ظ": key = soft ? "z" : "d"
            case "ر": key = "r"
            case "ز": key = "z"
            case "س", "ص": key = "s"
            case "ش": key = "c"
            case "غ": key = "g"
            case "ف": key = "f"
            case "ل": key = "l"
            case "م": key = "m"
            case "ن", "\u{6E8}": key = "n"
            case "و": if next == 0x670 { continue }; key = "u"
            case "ي", "\u{6E7}", "\u{650}": key = "i"
            case "\u{64E}", "\u{670}", "آ": key = "a"
            case "أ" where next == 0x653: key = "a"
            case "\u{64F}": key = "u"
            default: continue
            }
            result.append(Sound(key: key, letters: String(Character(c))))
        }
        return result
    }

    // Les lettres arabes sont-elles bien celles tapées ? « q » ne désigne que ق, « k » peut désigner les deux.
    static func agrees(_ typed: [Sound], _ word: [Sound]) -> Bool {
        typed.count == word.count && zip(typed, word).allSatisfy { t, w in
            if t.letters == "ة" { return w.letters == "ة" }
            guard let c = w.letters.first, !"aiu".contains(t.key), c.isLetter else { return t.key == w.key }
            return t.letters.contains(c) || c == "ة"
        }
    }
}

enum LocalSearch {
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
}

// MARK: Les places données directement

// Une place écrite en clair : « 71:15 », « Noé 15 », « page 570 », « juz 3 », « verset du Trône ».
struct Landing: Identifiable, Equatable {
    let title: String
    let position: Position
    var id: String { title }
}

extension Chapter {
    private static let labels: Set<String> = ["sourate", "sourates", "surate", "sourat", "surat", "surah", "sourah", "sura", "soura"]
    private static let articles: Set<String> = ["al", "an", "ar", "as", "ash", "at", "ath", "ad", "adh", "az", "la", "le", "les", "l"]

    // Les lettres d’un nom, sans accents, tirets ni espaces, avec puis sans l’article.
    private static func letters(_ text: String) -> [String] {
        let words = LocalSearch.fold(text).split(separator: " ").map(String.init)
        guard words.count > 1, articles.contains(words[0]) else { return [words.joined()] }
        return [words.joined(), words.dropFirst().joined()]
    }

    static func name(in query: String) -> String {
        LocalSearch.fold(query).split(separator: " ").filter { !labels.contains(String($0)) }.joined(separator: " ")
    }

    func matches(_ query: String) -> Bool {
        let term = Self.name(in: query), key = term.replacingOccurrences(of: " ", with: "")
        if key.isEmpty { return true }
        if let n = Int(term) { return n == id }
        if Self.letters(name)[0].contains(key) || Self.letters(title)[0].contains(key) { return true }
        if Spelling.modern(arabic)[0].contains(Spelling.modern(key)[0]) && !Spelling.modern(key)[0].isEmpty { return true }
        return sounds(like: term)
    }

    // « Yassine » pour Ya-Sin, « Bakara » pour Al-Baqarah.
    private func sounds(like term: String) -> Bool {
        let mine = Spelling.heard(name).map { String($0.map(\.key)) }
        return Spelling.heard(term).map { String($0.map(\.key)) }.contains { typed in
            typed.count > 2 && mine.contains { $0 == typed || (typed.count > 3 && $0.contains(typed)) }
        }
    }

    func isCalled(_ term: String) -> Bool {
        let keys = Set(Self.letters(term))
        if !keys.isDisjoint(with: Self.letters(name) + Self.letters(title)) { return true }
        let mine = Set(Spelling.heard(name).map { String($0.map(\.key)) })
        return Spelling.heard(term).contains { mine.contains(String($0.map(\.key))) }
    }

    // Le nombre de fautes entre ce nom et ce qui est tapé.
    func slips(from term: String) -> Int? {
        let key = Self.letters(term).last!, limit = Spelling.slips(key)
        guard limit > 0 else { return nil }
        let written = (Self.letters(name) + Self.letters(title)).compactMap { Spelling.distance(key, $0, limit: limit) }
        // « Youssef » s’entend presque comme Yusuf, alors que les lettres sont loin.
        let mine = Spelling.heard(name).map { String($0.map(\.key)) }
        let spoken = Spelling.heard(term).map { String($0.map(\.key)) }.filter { $0.count > 4 }
            .flatMap { typed in mine.compactMap { Spelling.distance(typed, $0, limit: 1) } }
        return (written + spoken).min()
    }
}

extension Corpus {
    // Les sourates au nom le plus proche, quand aucune ne porte celui qui est tapé.
    func closeChapters(_ query: String) -> [Chapter] {
        let term = Chapter.name(in: query), gaps = chapters.map { $0.slips(from: term) }
        guard let best = gaps.compactMap({ $0 }).min() else { return [] }
        return zip(chapters, gaps).filter { $0.1 == best }.map(\.0)
    }

    private func chapter(named text: String) -> Chapter? {
        let exact = chapters.filter { $0.isCalled(text) }
        if exact.count == 1 { return exact[0] }
        let list = exact.isEmpty ? chapters.filter { $0.matches(text) } : exact
        if list.count == 1 { return list[0] }
        let close = list.isEmpty ? closeChapters(text) : []
        return close.count == 1 ? close[0] : nil
    }

    // Les places que désigne la demande, et la raison quand elle vise une place qui n’existe pas.
    func landings(_ query: String, at here: Position) -> (list: [Landing], hint: String?) {
        guard !query.trimmingCharacters(in: .whitespaces).hasSuffix(":") else { return ([], nil) }
        var words = [String](), numbers = [Int]()
        for part in LocalSearch.fold(query).split(separator: " ") {
            var rest = part
            while !rest.isEmpty {
                let digits = rest.prefix { $0.isWholeNumber }
                if digits.isEmpty {
                    words.append(String(rest.prefix { !$0.isWholeNumber }))
                    rest = rest.drop { !$0.isWholeNumber }
                } else {
                    // Un seul caractère chinois peut valoir des milliards : il ne compte que comme un chiffre.
                    numbers.append(digits.prefix(6).reduce(0) { $0 * 10 + min(9, $1.wholeNumberValue ?? 0) })
                    rest = rest.dropFirst(digits.count)
                }
            }
        }
        // « 71:15-20 » ou « 71:15 à 20 » : le premier verset.
        if numbers.count == 3 && (query.contains("-") || query.contains("–") || words.contains("a") || words.contains("au")) { numbers.removeLast() }
        let fillers: Set<String> = ["sourate", "surate", "sourat", "surat", "surah", "sura", "s", "verset", "versets", "v", "ayat", "ayah", "aya", "ayatul", "ayatoul",
                                    "numero", "no", "n", "du", "de", "des", "la", "le", "les", "l", "a", "au", "et"]
        let verseWords: Set<String> = ["verset", "versets", "v", "ayat", "ayah", "aya", "ayatul", "ayatoul"]
        let named = words.filter { !fillers.contains($0) }, key = named.joined(separator: " ")
        let aboutVerse = words.contains(where: verseWords.contains)

        func verse(_ chapter: Int, _ number: Int, _ label: String? = nil) -> (list: [Landing], hint: String?) {
            guard number > 0 else { return ([], nil) }
            guard (1...chapters.count).contains(chapter) else { return ([], "Le Coran a \(chapters.count) sourates.") }
            let item = chapters[chapter - 1]
            guard number <= item.count else { return ([], "\(item.name) a \(item.count) versets.") }
            let place = Position(chapter: chapter, verse: number, index: 0)
            return ([Landing(title: label.map { "\($0) · \(item.name) \(number)" } ?? "\(item.name) · Verset \(number)", position: place)], nil)
        }
        func page(_ number: Int) -> (list: [Landing], hint: String?) {
            guard number > 0 else { return ([], nil) }
            guard number <= mushaf.pages.count, let first = mushaf.pages[number - 1].first?.position else {
                return ([], "Le Moushaf a \(mushaf.pages.count) pages.")
            }
            return ([Landing(title: "Page \(number)", position: first)], nil)
        }

        if ["page", "pages", "p"].contains(key), numbers.count == 1 { return page(numbers[0]) }
        if let first = named.first, ["juz", "jouz", "djouz", "djuz", "joz", "hizb"].contains(first) {
            let hizb = first == "hizb", limit = hizb ? partitions.hizb.count : partitions.juz.count
            let nicknames = ["amma": 30, "tabarak": 29, "tabaraka": 29]
            guard let n = numbers.first ?? named.dropFirst().first.flatMap({ nicknames[$0] }), n > 0 else { return ([], nil) }
            guard n <= limit, let start = partitions.startOfHizb(hizb ? n : n * 2 - 1) else { return ([], "Le Coran a \(limit) \(hizb ? "hizb" : "juz").") }
            return ([Landing(title: "\(hizb ? "Hizb" : "Juz") \(n)", position: start)], nil)
        }
        if numbers.isEmpty {
            let sound = Set(Spelling.heard(key).map { String($0.map(\.key)) })
            if key == "trone" || !sound.isDisjoint(with: ["kursi"]) { return verse(2, 255, "Verset du Trône") }
            if aboutVerse && (key == "lumiere" || sound.contains("nur")) { return verse(24, 35, "Verset de la lumière") }
            if aboutVerse && (key == "dette" || sound.contains("dain")) { return verse(2, 282, "Verset de la dette") }
            return ([], nil)
        }
        if named.isEmpty {
            if numbers.count == 2 { return verse(numbers[0], numbers[1]) }
            guard numbers.count == 1 else { return ([], nil) }
            if aboutVerse { return verse(here.chapter, numbers[0]) }
            guard words.isEmpty else { return ([], nil) }
            let first = page(numbers[0]), second = verse(here.chapter, numbers[0])
            return (first.list + second.list, first.hint)
        }
        guard numbers.count == 1, let item = chapter(named: key) else { return ([], nil) }
        return verse(item.id, numbers[0])
    }
}

// MARK: L’index

struct SearchAnswer: Sendable {
    struct Part: Sendable { var hits = [SearchHit](); var count = 0 }
    var words = Part(), verses = Part()
    // Les mots arabes ont été trouvés par leur prononciation, et non par leur sens.
    var spoken = false
    // Les mots français à montrer en gras.
    var found: Set<String> = []
    // Pourquoi ce n’est pas exactement ce qui a été tapé.
    var note: String?
}

// Tous les mots du Coran et de sa traduction. L’index se prépare à la première recherche, puis reste en mémoire.
actor SearchIndex {
    private let file: URL
    private var database: OpaquePointer?
    private var plain = [String](), verses = [Int32]()          // la traduction sans accents, et le numéro de son verset
    private var places = [Int32]()                              // chaque mot : son verset * 1000 + son rang
    private var french = [String: [Int32]](), glosses = [String: [Int32]]()
    private var families = [String: [String]]()
    private var shapes = [String: [Int32]]()                    // chaque forme arabe et ses places
    private var spelled = [String: [String]](), sounds = [String: [String]]()
    private var bones = [UInt8](), starts = [Int32]()

    static let small: Set<String> = [
        "a", "ai", "au", "aux", "avec", "c", "ce", "ces", "cet", "cette", "d", "dans", "de", "des", "du", "elle", "elles", "en", "est", "et", "eux",
        "il", "ils", "j", "je", "l", "la", "le", "les", "leur", "leurs", "lui", "m", "ma", "me", "mes", "mon", "n", "ne", "nos", "notre", "nous", "on",
        "ou", "par", "pas", "pour", "qu", "que", "qui", "s", "sa", "se", "ses", "son", "sont", "sur", "t", "ta", "te", "tes", "ton", "tu", "un", "une",
        "vos", "votre", "vous", "y"]

    init(file: URL) { self.file = file }
    deinit { sqlite3_close(database) }

    private func rows(_ sql: String, on base: OpaquePointer?, _ values: [Int32] = [], _ read: (OpaquePointer?) -> Void) throws {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(base, sql, -1, &stmt, nil) == SQLITE_OK else { throw CocoaError(.fileReadCorruptFile) }
        for (i, value) in values.enumerated() { sqlite3_bind_int64(stmt, Int32(i + 1), Int64(value)) }
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW: read(stmt)
            case SQLITE_DONE: return
            default: throw CocoaError(.fileReadCorruptFile)
            }
        }
    }

    func prepare() throws {
        guard database == nil else { return }
        var base: OpaquePointer?
        guard sqlite3_open_v2(file.path, &base, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(base)
            throw CocoaError(.fileReadNoSuchFile)
        }
        func add(_ text: String, _ rank: Int32, to table: inout [String: [Int32]]) {
            for part in text.split(separator: " ") {
                let word = String(part)
                if table[word]?.last != rank { table[word, default: []].append(rank) }
            }
        }
        var texts = [String](), numbers = [Int32](), spots = [Int32](), inside = [String: [Int32]](), meanings = [String: [Int32]](), forms = [String: [Int32]]()
        do {
            try rows("SELECT k,f FROM verses ORDER BY k", on: base) { row in
                let text = String(cString: sqlite3_column_text(row, 1))
                add(text, Int32(texts.count), to: &inside)
                texts.append(text)
                numbers.append(sqlite3_column_int(row, 0))
            }
            try rows("SELECT k,i,ar,f FROM words ORDER BY k,i", on: base) { row in
                let rank = Int32(spots.count)
                forms[String(cString: sqlite3_column_text(row, 2)), default: []].append(rank)
                add(String(cString: sqlite3_column_text(row, 3)), rank, to: &meanings)
                spots.append(sqlite3_column_int(row, 0) * 1000 + sqlite3_column_int(row, 1))
            }
        } catch {
            sqlite3_close(base)
            throw error
        }
        (plain, verses, places, french, glosses, shapes) = (texts, numbers, spots, inside, meanings, forms)
        for word in Set(inside.keys).union(meanings.keys) { families[Spelling.family(word), default: []].append(word) }
        database = base
    }

    // Les écritures arabes et les prononciations servent moins souvent : elles attendent la première demande.
    private func prepareArabic() {
        guard spelled.isEmpty else { return }
        var frame = [[UInt8]](repeating: [], count: places.count)
        for (shape, ranks) in shapes {
            var keys = Set<String>()
            for form in Spelling.modern(shape) { keys.insert(form); keys.formUnion(Spelling.bare(form)) }
            for key in keys { spelled[key, default: []].append(shape) }
            let letters = Spelling.bones(shape)
            for r in ranks { frame[Int(r)] = letters }
        }
        // Le début de chaque mot porte un bit de plus : un passage se retrouve d’une seule lecture.
        for word in frame {
            starts.append(Int32(bones.count))
            for (i, letter) in word.enumerated() { bones.append(i == 0 ? letter | 0x80 : letter) }
        }
    }

    private func prepareSounds() {
        guard sounds.isEmpty else { return }
        for shape in shapes.keys {
            for key in Set(Spelling.spoken(shape).map { String($0.map(\.key)) }) { sounds[key, default: []].append(shape) }
        }
    }

    // MARK: Chercher

    func search(_ query: String, limit: Int = 12) throws -> SearchAnswer {
        try prepare()
        let key = LocalSearch.fold(query)
        let terms = key.split(separator: " ").map(String.init)
        if key.unicodeScalars.contains(where: { (0x621...0x64A).contains($0.value) }) { return try arabic(query, limit) }
        guard key.count > 1 else { return SearchAnswer() }
        return try translation(query, key, terms, limit)
    }

    private func known(_ word: String) -> Bool { french[word] != nil || glosses[word] != nil }

    private func forms(of word: String) -> [String] {
        let near = [word + "s", word + "x"] + (word.count > 3 && (word.hasSuffix("s") || word.hasSuffix("x")) ? [String(word.dropLast())] : [])
        let family = families[Spelling.family(word)] ?? []
        return family + near.filter { known($0) && !family.contains($0) }
    }

    // Les textes qui contiennent au moins un mot de chaque groupe.
    private func having(_ groups: [[String]], in table: [String: [Int32]]) -> Set<Int32> {
        var result: Set<Int32>?
        for group in groups {
            let part = group.reduce(into: Set<Int32>()) { $0.formUnion(table[$1] ?? []) }
            result = result.map { $0.intersection(part) } ?? part
            if result!.isEmpty { return [] }
        }
        return result ?? []
    }

    // D’abord l’expression telle quelle, puis tous ses mots, puis leurs autres formes.
    private func ranked(_ key: String, _ terms: [String], _ groups: [[String]], in table: [String: [Int32]], text: (Int32) throws -> String) rethrows -> [Int32] {
        let exact = having(terms.map { [$0] }, in: table), near = having(groups, in: table).subtracting(exact)
        guard key.contains(" "), exact.count < 400 else { return exact.sorted() + near.sorted() }
        var first = [Int32](), second = [Int32]()
        for r in exact.sorted() { if try " \(text(r)) ".contains(" \(key) ") { first.append(r) } else { second.append(r) } }
        return first + second + near.sorted()
    }

    private func translation(_ query: String, _ key: String, _ terms: [String], _ limit: Int) throws -> SearchAnswer {
        let useful = terms.filter { !Self.small.contains($0) }
        let wanted = useful.isEmpty ? terms : useful
        var groups = wanted.map { word in (known(word) ? [word] : []) + forms(of: word).filter { $0 != word } }
        var answer = SearchAnswer()
        // Un mot absent de la traduction est peut-être de l’arabe en lettres latines : « sabr ». La traduction
        // en garde aussi quelques-uns, avec une majuscule : « Zakât », « Dhikr ».
        var foreign = groups.contains(where: \.isEmpty)
        if !foreign && wanted.count == 1 && groups[0].allSatisfy({ glosses[$0] == nil }) {
            foreign = try display(groups[0]).first?.isUppercase == true
        }
        // Un mot encore incomplet : le dernier tapé.
        if groups.last!.isEmpty, let last = wanted.last, last == terms.last, last.count > 2 {
            groups[groups.count - 1] = families.values.joined().filter { $0.hasPrefix(last) }
        }
        if foreign {
            let ranks = spoken(query)
            if !ranks.isEmpty {
                answer.spoken = true
                answer.words = try words(ranks, limit)
            }
        }
        if groups.contains(where: \.isEmpty) && !answer.spoken {
            var changed = false
            for i in groups.indices where groups[i].isEmpty {
                groups[i] = closest(wanted[i])
                changed = changed || !groups[i].isEmpty
            }
            if changed && !groups.contains(where: \.isEmpty) {
                let shown = try zip(wanted, groups).filter { !known($0.0) && forms(of: $0.0).isEmpty }.map { try display($0.1) }
                answer.note = "« \(query.trimmingCharacters(in: .whitespaces)) » n’apparaît pas dans la traduction. Voici « \(shown.joined(separator: " "))\u{A0}»."
            }
        }
        if !groups.contains(where: \.isEmpty) {
            answer.found = Set(groups.joined())
            var ranks = ranked(key, wanted, groups, in: french) { plain[Int($0)] }
            if ranks.isEmpty {
                ranks = partial(groups)
                if !ranks.isEmpty { answer.note = "Aucun verset ne contient tous ces mots. Voici les plus proches." }
            }
            answer.verses = try passages(ranks, limit)
            if !answer.spoken {
                let ranks = try ranked(key, wanted, groups, in: glosses) { try self.gloss($0) }
                answer.words = try words(ranks, limit)
            }
        } else {
            let ranks = partial(groups)
            if !ranks.isEmpty {
                answer.found = Set(groups.joined())
                answer.note = "Aucun verset ne contient tous ces mots. Voici les plus proches."
                answer.verses = try passages(ranks, limit)
            }
        }
        return answer
    }

    // Les versets qui ont le plus de mots en commun. Un mot rare compte plus qu’un mot courant.
    private func partial(_ groups: [[String]]) -> [Int32] {
        var score = [Int32: (words: Int, weight: Double)](), best = 0.0
        for group in groups where !group.isEmpty {
            let part = having([group], in: french)
            guard !part.isEmpty else { continue }
            let weight = log(Double(plain.count + 1) / Double(part.count))
            best += weight
            for r in part { let old = score[r] ?? (0, 0); score[r] = (old.words + 1, old.weight + weight) }
        }
        return score.filter { $0.value.words > 1 && $0.value.weight > best * 0.5 }
            .sorted { ($1.value.weight, $0.key) < ($0.value.weight, $1.key) }.prefix(30).map(\.key)
    }

    // Le mot du Coran le plus proche de celui qui a été mal écrit.
    private func closest(_ word: String) -> [String] {
        let limit = Spelling.slips(word), root = Spelling.family(word)
        guard limit > 0 else { return [] }
        var best = (distance: limit + 1, uses: 0, words: [String]())
        for (family, words) in families where family.first == word.first {
            var gap = Spelling.distance(root, family, limit: limit) ?? limit + 1
            for w in words where gap > 0 { gap = min(gap, Spelling.distance(word, w, limit: limit) ?? gap) }
            guard gap <= min(limit, best.distance) else { continue }
            let uses = words.reduce(0) { $0 + (french[$1]?.count ?? 0) + (glosses[$1]?.count ?? 0) }
            if gap < best.distance || uses > best.uses || (uses == best.uses && words.lexicographicallyPrecedes(best.words)) { best = (gap, uses, words) }
        }
        return best.words.sorted { ((french[$1]?.count ?? 0), $0) < ((french[$0]?.count ?? 0), $1) }
    }

    // Le mot avec ses accents, comme il est écrit dans la traduction.
    private func display(_ words: [String]) throws -> String {
        guard let word = words.first else { return "" }
        var shown: String?
        for r in french[word]?.prefix(4) ?? [] {
            let text = try verse(verses[Int(r)]).meaning
            for range in Spelling.marks([word], in: text) {
                let token = String(text[range])
                if token == token.lowercased() { return token }
                shown = shown ?? token
            }
        }
        return shown ?? word
    }

    private func spoken(_ query: String) -> [Int32] {
        let typed = Spelling.heard(query).filter { $0.count > 2 }
        guard !typed.isEmpty else { return [] }
        prepareSounds()
        var sure = Set<String>(), near = Set<String>()
        for word in typed {
            let key = String(word.map(\.key))
            for shape in sounds[key] ?? [] {
                if Spelling.spoken(shape).contains(where: { Spelling.agrees(word, $0) }) { sure.insert(shape) } else { near.insert(shape) }
            }
        }
        return (sure.isEmpty ? near : sure).flatMap { shapes[$0] ?? [] }.sorted()
    }

    private func arabic(_ query: String, _ limit: Int) throws -> SearchAnswer {
        prepareArabic()
        var answer = SearchAnswer()
        let typed = query.split { $0.isWhitespace || $0.isPunctuation }.map(String.init).filter { !(Spelling.modern($0).first ?? "").isEmpty }
        guard let word = typed.first else { return answer }
        if typed.count == 1 {
            // Le mot tel quel, puis sans ce qui est collé devant lui, puis ses consonnes seules, puis les mots qui commencent ainsi.
            let form = Spelling.modern(word)[0]
            var ranks = [Int32](), seen = Set<String>()
            for key in [form] + Spelling.bare(form) {
                let found = (spelled[key] ?? []).filter { seen.insert($0).inserted }
                let same = found.filter { Spelling.modern($0).contains(key) }
                ranks += same.flatMap { shapes[$0]! }.sorted() + Set(found).subtracting(same).flatMap { shapes[$0]! }.sorted()
            }
            if ranks.isEmpty { ranks = passagesOf([word], whole: true) }
            if ranks.isEmpty { ranks = passagesOf([word], whole: false) }
            answer.words = try words(ranks, limit)
        } else {
            var known = Set<Int32>()
            let ranks = passagesOf(typed, whole: false).compactMap { r -> Int32? in
                let k = places[Int(r)] / 1000
                return known.insert(k).inserted ? rank(of: k) : nil
            }
            answer.verses = try passages(ranks, limit)
        }
        return answer
    }

    private func rank(of verse: Int32) -> Int32 {
        var low = 0, high = verses.count
        while low < high { let middle = (low + high) / 2; if verses[middle] < verse { low = middle + 1 } else { high = middle } }
        return Int32(low)
    }

    // Les mots où commence cette suite de consonnes. `whole` : elle s’arrête aussi à la fin d’un mot.
    private func passagesOf(_ typed: [String], whole: Bool) -> [Int32] {
        var wanted = typed.flatMap(Spelling.bones)
        guard wanted.count > 1 else { return [] }
        wanted[0] |= 0x80
        var result = [Int32](), rank = 0
        for i in bones.indices where bones[i] | 0x80 == wanted[0] && i + wanted.count <= bones.count {
            // Un passage peut commencer juste après un « et » ou un « donc » collé au mot.
            guard bones[i] & 0x80 != 0 || (i > 0 && (bones[i - 1] == 0xC8 || bones[i - 1] == 0xC1)) else { continue }
            var j = 1
            while j < wanted.count, bones[i + j] & 0x7F == wanted[j] { j += 1 }
            guard j == wanted.count, !whole || i + j == bones.count || bones[i + j] & 0x80 != 0 else { continue }
            while rank + 1 < starts.count, starts[rank + 1] <= Int32(i) { rank += 1 }
            result.append(Int32(rank))
        }
        return result
    }

    // MARK: Lire les textes trouvés

    private func verse(_ key: Int32) throws -> (arabic: String, meaning: String) {
        var result = ("", "")
        try rows("SELECT ar,fr FROM verses WHERE k=?1", on: database, [key]) {
            result = (String(cString: sqlite3_column_text($0, 0)), String(cString: sqlite3_column_text($0, 1)))
        }
        return result
    }

    private func gloss(_ rank: Int32) throws -> String {
        var result = ""
        try rows("SELECT f FROM words WHERE k=?1 AND i=?2", on: database, [places[Int(rank)] / 1000, places[Int(rank)] % 1000]) {
            result = String(cString: sqlite3_column_text($0, 0))
        }
        return result
    }

    private func passages(_ ranks: [Int32], _ limit: Int) throws -> SearchAnswer.Part {
        SearchAnswer.Part(hits: try ranks.prefix(limit).map { r in
            let key = verses[Int(r)], text = try verse(key)
            return SearchHit(position: Position(chapter: Int(key / 1000), verse: Int(key % 1000), index: 0),
                             arabic: "", gloss: "", passage: text.arabic, meaning: text.meaning)
        }, count: ranks.count)
    }

    private func words(_ ranks: [Int32], _ limit: Int) throws -> SearchAnswer.Part {
        SearchAnswer.Part(hits: try ranks.prefix(limit).map { r in
            let place = places[Int(r)], key = place / 1000, text = try verse(key)
            var word = ("", "")
            try rows("SELECT ar,fr FROM words WHERE k=?1 AND i=?2", on: database, [key, place % 1000]) {
                word = (String(cString: sqlite3_column_text($0, 0)), String(cString: sqlite3_column_text($0, 1)))
            }
            return SearchHit(position: Position(chapter: Int(key / 1000), verse: Int(key % 1000), index: Int(place % 1000)),
                             arabic: word.0, gloss: word.1, passage: text.arabic, meaning: text.meaning)
        }, count: ranks.count)
    }
}

// Les mêmes mots, puis deux suites différentes.
struct Continuation: Identifiable {
    let prefix: [Word]
    let from, at, other: Position
    let answer, alternative: Word
    var id: String { at.id + "/" + other.id }

    // Les mots communs se lisent en remontant depuis l’endroit où les deux textes se séparent.
    static func make(_ match: ForkMatch, _ a: Reading, _ b: Reading) -> Self? {
        guard a.contains(match.expected), b.contains(match.heard), match.expected.key != match.heard.key else { return nil }
        func word(_ p: Position, _ book: Reading) -> Word { book.verse(p.verse).words[p.index] }
        // Le petit و et le petit ي ne notent qu’un allongement : le mot reste le même.
        func letters(_ word: Word) -> String { LocalSearch.fold(word.arabic).filter { $0 != "\u{6E5}" && $0 != "\u{6E6}" } }
        func same(_ x: Word, _ y: Word) -> Bool { letters(x) == letters(y) }
        let i = a.distance(match.expected), j = b.distance(match.heard)
        let answer = word(match.expected, a), alternative = word(match.heard, b)
        guard !same(answer, alternative) else { return nil }
        var prefix = [Word](), from = match.expected
        while prefix.count < min(8, i, j) {
            let p = a.position(at: i - prefix.count - 1), q = b.position(at: j - prefix.count - 1)
            guard p.verse > 0, q.verse > 0, same(word(p, a), word(q, b)) else { break }
            prefix.append(word(p, a))
            from = p
        }
        guard !prefix.isEmpty else { return nil }
        return Self(prefix: prefix.reversed(), from: from, at: match.expected, other: match.heard, answer: answer, alternative: alternative)
    }
}

// Un verset proche du verset ouvert, avec ce qui change des deux côtés.
struct SimilarVerse: Identifiable {
    struct Part {
        let position: Position
        let verse: Verse
        let changed: Set<Int>
        let range: Range<Int>
    }
    let own, other: Part
    let fork: Continuation?
    var id: Position { other.position }
    var identical: Bool { own.changed.isEmpty && other.changed.isEmpty }

    static let limit = 24
    // Un long verset se réduit autour de l’endroit où les deux textes se séparent.
    static func window(_ count: Int, after end: Int) -> Range<Int> {
        guard count > limit else { return 0..<count }
        let last = min(count, max(limit, end + 8))
        return (last - limit)..<last
    }

    init(_ p: Position, _ echo: Echo, _ a: Reading, _ b: Reading) {
        let x = a.verse(p.verse), y = b.verse(echo.verse)
        let left = x.words.indices.filter { !echo.left.contains($0) }, right = y.words.indices.filter { !echo.right.contains($0) }
        // Les mots communs gardent le même ordre : le énième d’un côté répond au énième de l’autre.
        var runs = [(own: Int, other: Int, length: Int)]()
        for (i, j) in zip(left, right) {
            if let last = runs.last, last.own == i, last.other == j { runs[runs.count - 1] = (i + 1, j + 1, last.length + 1) }
            else { runs.append((i + 1, j + 1, 1)) }
        }
        runs.sort { $0.length > $1.length }
        func next(_ book: Reading, _ verse: Int, _ end: Int) -> Position? {
            let n = book.distance(Position(chapter: book.chapter.id, verse: verse, index: end - 1)) + 1
            return n < book.wordCount ? book.position(at: n) : nil
        }
        // Avec moins de trois mots communs, trouver la suite reviendrait à deviner.
        fork = runs.lazy.filter { $0.length > 2 }.compactMap { run -> Continuation? in
            guard let u = next(a, p.verse, run.own), let v = next(b, echo.verse, run.other) else { return nil }
            return Continuation.make(ForkMatch(expected: u, heard: v), a, b)
        }.first { $0.prefix.count > 2 }
        own = Part(position: Position(chapter: p.chapter, verse: p.verse, index: 0), verse: x, changed: Set(echo.left),
                   range: Self.window(x.words.count, after: runs.first?.own ?? 0))
        other = Part(position: Position(chapter: echo.chapter, verse: echo.verse, index: 0), verse: y, changed: Set(echo.right),
                     range: Self.window(y.words.count, after: runs.first?.other ?? 0))
    }
}

extension Corpus {
    func echoes(of p: Position) -> [Echo] { echoes["\(p.chapter):\(p.verse)"] ?? [] }

    // Chaque sourate n’est lue qu’une fois, même quand elle contient trente versets proches.
    func similar(to p: Position, books: inout [Int: Reading]) throws -> [SimilarVerse] {
        let found = echoes(of: p)
        for n in Set(found.map(\.chapter)).union([p.chapter]) where books[n] == nil { books[n] = try read(n) }
        return found.map { SimilarVerse(p, $0, books[p.chapter]!, books[$0.chapter]!) }
    }

    func continuations(_ matches: [ForkMatch], books: inout [Int: Reading]) throws -> [Continuation] {
        for n in Set(matches.flatMap { [$0.expected.chapter, $0.heard.chapter] }) where books[n] == nil { books[n] = try read(n) }
        return matches.compactMap { Continuation.make($0, books[$0.expected.chapter]!, books[$0.heard.chapter]!) }
    }
}
