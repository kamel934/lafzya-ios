import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

struct Chapter: Codable, Identifiable {
    let id: Int
    let name: String
    let arabic: String
    let title: String
    let count: Int
    let basmala: Bool
}

struct Verse: Codable, Identifiable {
    let id: Int
    let meaning: String
    let words: [Word]
    var title: String { id == 0 ? "Basmala" : "Verset \(id)" }
}

struct Word: Codable {
    let arabic: String
    let french: String
    let spans: [Span]
    let supplement: Bool
}

struct Span: Codable {
    let start: Int
    let end: Int
    let rule: Rule
}

enum Rule: String, Codable, CaseIterable {
    case ham_wasl, slnt, laam_shamsiyah
    case madda_normal, madda_permissible, madda_necessary
    case madda_obligatory_mottasel, madda_obligatory_monfasel
    case ghunnah, idgham_ghunnah, idgham_wo_ghunnah, idgham_shafawi
    case idgham_mutajanisayn, idgham_mutaqaribayn, ikhafa, ikhafa_shafawi, iqlab, qalaqah
}

enum Highlight: String, CaseIterable {
    case heavy = "Prononciation emphatique (tafkhim)"
    case echo = "Rebond (qalqala)"
    case nasal = "Ghounna, ikhfā’, iqlāb et fusion avec nasalisation"
    case quiet = "Lettres muettes et assimilations sans nasalisation"
    case short = "Allongement naturel"
    case flexible = "Allongement permis"
    case obligatory = "Allongement obligatoire"
    case necessary = "Allongement nécessaire"

    var colors: (key: String, day: Int, night: Int) {
        switch self {
        case .heavy: return ("Tafkhim", 0x006694, 0x0088C7)
        case .echo: return ("Qalqalah", 0x00ADEF, 0x56CFFF)
        case .nasal: return ("Ghunna", 0x00A650, 0x0CBF71)
        case .quiet: return ("Silent", 0xB4B4B4, 0xB4B4B4)
        case .short: return ("Madd2", 0xC38A08, 0xC38A08)
        case .flexible: return ("Madd4", 0xF47216, 0xF47216)
        case .obligatory: return ("Madd5", 0xEC008C, 0xFF3FAE)
        case .necessary: return ("Madd6", 0x8C0000, 0xBF0000)
        }
    }
}

extension Rule {
    var highlight: Highlight {
        switch self {
        case .ham_wasl, .slnt, .laam_shamsiyah, .idgham_wo_ghunnah,
             .idgham_mutajanisayn, .idgham_mutaqaribayn: return .quiet
        case .madda_normal: return .short
        case .madda_permissible: return .flexible
        case .madda_obligatory_mottasel, .madda_obligatory_monfasel: return .obligatory
        case .madda_necessary: return .necessary
        case .ghunnah, .ikhafa, .ikhafa_shafawi, .idgham_ghunnah, .idgham_shafawi, .iqlab: return .nasal
        case .qalaqah: return .echo
        }
    }
}

struct Position: Hashable, Codable, Identifiable {
    let chapter: Int
    let verse: Int
    let index: Int
    var id: String { "\(chapter):\(verse):\(index + 1)" }
    // La basmala qui ouvre une sourate n’est pas numérotée. Ses mots sont ceux du premier verset du Coran.
    var numbered: Position { verse == 0 ? Position(chapter: 1, verse: 1, index: index) : self }
    static let start = Position(chapter: 1, verse: 1, index: 0)
}

struct Reading {
    let chapter: Chapter
    let verses: [Verse]
    private let offsets: [Int]
    let wordCount: Int

    init(chapter: Chapter, verses: [Verse]) {
        self.chapter = chapter
        self.verses = verses
        var count = 0
        offsets = verses.map { verse in
            defer { count += verse.words.count }
            return count
        }
        wordCount = count
    }

    var first: Position { position(at: 0) }
    var last: Position { position(at: wordCount - 1) }

    func verse(_ id: Int) -> Verse { verses[id - verses[0].id] }

    func contains(_ p: Position) -> Bool {
        p.chapter == chapter.id && p.verse >= verses[0].id && p.verse <= chapter.count
            && verse(p.verse).words.indices.contains(p.index)
    }

    func distance(_ p: Position) -> Int { offsets[p.verse - verses[0].id] + p.index }

    func position(at offset: Int) -> Position {
        let value = min(max(offset, 0), wordCount - 1)
        let slot = offsets.lastIndex(where: { $0 <= value }) ?? 0
        return Position(chapter: chapter.id, verse: verses[slot].id, index: value - offsets[slot])
    }
}

enum Edition: Int, CaseIterable {
    case madani1441 = 1441, madani1421 = 1421, madani1405 = 1405
    var title: String { "Médine \(rawValue)H" }
}

struct Partitions: Decodable {
    let juz: [Int]
    let hizb: [Int]
    func startOfHizb(_ number: Int) -> Position? {
        guard number > 0, number <= hizb.count else { return nil }
        let key = hizb[number - 1]
        return Position(chapter: key / 1000, verse: key % 1000, index: 0)
    }

    func numbers(at p: Position) -> (juz: Int, hizb: Int) {
        let key = p.chapter * 1000 + max(1, p.verse)
        return (juz.prefix { $0 <= key }.count, hizb.prefix { $0 <= key }.count)
    }
}

struct Corpus {
    let chapters: [Chapter]
    private(set) var mushaf: Mushaf
    let partitions: Partitions
    let echoes: [String: [Echo]]
    private let directory: URL
    private let opening: Verse
    private let frenchRanges: [String:[Int]]

    // L’ordre du catalogue est indépendant du sens d’apprentissage.
    func chapterList(descending: Bool, query: String = "") -> [Chapter] {
        var list = query.isEmpty ? chapters : chapters.filter { $0.matches(query) }
        if list.isEmpty { list = closeChapters(query) }
        return descending ? Array(list.reversed()) : list
    }

    // Les plages suivent le texte français de chaque verset, en unités UTF-16
    // comme TextKit. Les basmalas liminaires reprennent le texte de 1:1.
    func frenchRange(at p: Position, in verse: Verse) -> NSRange? {
        guard p.verse == verse.id, verse.words.indices.contains(p.index),
              frenchEntries(p)?.count == verse.words.count * 2 else { return nil }
        return frenchRange(at: p, in: verse.meaning)
    }

    // Un passage lu dans l’index de recherche ne donne que son texte, sans décoder toute la sourate.
    func frenchRange(at p: Position, in meaning: String) -> NSRange? {
        guard let entries = frenchEntries(p), entries.indices.contains(p.index * 2 + 1) else { return nil }
        let start = entries[p.index * 2], length = entries[p.index * 2 + 1]
        guard start >= 0, length > 0, length <= meaning.utf16.count - start else { return nil }
        return NSRange(location:start, length:length)
    }

    // Toute la phrase, coupée là où un mot arabe la fait avancer. La ponctuation et les petits mots
    // sans équivalent suivent le morceau qui les précède. Une expression commune paraît au premier de ses mots.
    func frenchParts(of verse: Verse, in chapter: Int) -> [FrenchPart] {
        let length = verse.meaning.utf16.count
        guard length > 0 else { return [] }
        var owners = [Int?](repeating: nil, count: length)
        for i in verse.words.indices.reversed() {
            guard let range = frenchRange(at: Position(chapter: chapter, verse: verse.id, index: i), in: verse) else { continue }
            for at in range.location..<NSMaxRange(range) { owners[at] = i }
        }
        var owner = owners.lazy.compactMap { $0 }.first ?? 0
        var parts: [FrenchPart] = []
        var start = 0
        for at in 0..<length {
            guard let next = owners[at], next != owner else { continue }
            if at > start { parts.append(FrenchPart(index: owner, range: NSRange(location: start, length: at - start))) }
            owner = next
            start = at
        }
        parts.append(FrenchPart(index: owner, range: NSRange(location: start, length: length - start)))
        return parts
    }

    private func frenchEntries(_ p: Position) -> [Int]? {
        frenchRanges[p.verse == 0 ? "1:1" : "\(p.chapter):\(p.verse)"]
    }

    init(directory: URL) throws {
        self.directory = directory
        mushaf = try Mushaf(directory: directory)
        let decoder = JSONDecoder()
        frenchRanges = try decoder.decode([String:[Int]].self, from: Data(contentsOf: directory.appendingPathComponent("alignement-fr.json")))
        partitions = try decoder.decode(Partitions.self, from: Data(contentsOf: directory.appendingPathComponent("partitions.json")))
        echoes = try decoder.decode([String: [Echo]].self, from: Data(contentsOf: directory.appendingPathComponent("echos.json")))
        let list = try decoder.decode([Chapter].self, from: Data(contentsOf: directory.appendingPathComponent("index.json")))
        guard list.map(\.id) == Array(1...114) else { throw CocoaError(.fileReadCorruptFile) }
        chapters = list
        let first = try decoder.decode([Verse].self, from: Data(contentsOf: directory.appendingPathComponent("001.json")))
        guard let verse = first.first, verse.words.count == 4 else { throw CocoaError(.fileReadCorruptFile) }
        opening = Verse(id: 0, meaning: verse.meaning, words: verse.words)
    }

    mutating func change(to edition: Edition) throws {
        if mushaf.edition != edition { mushaf = try Mushaf(directory: directory, edition: edition) }
    }

    func read(_ id: Int) throws -> Reading {
        guard id > 0 && id <= chapters.count else { throw CocoaError(.fileReadCorruptFile) }
        let info = chapters[id - 1]
        let file = directory.appendingPathComponent(String(format: "%03d.json", id))
        var verses = try JSONDecoder().decode([Verse].self, from: Data(contentsOf: file))
        guard verses.count == info.count, !verses.isEmpty,
              verses.enumerated().allSatisfy({ $0.element.id == $0.offset + 1 && !$0.element.words.isEmpty })
        else { throw CocoaError(.fileReadCorruptFile) }
        if info.basmala { verses.insert(opening, at: 0) }
        return Reading(chapter: info, verses: verses)
    }
}

struct FrenchPart: Equatable {
    let index: Int
    let range: NSRange
}

struct SavedWord: Codable, Identifiable {
    let position: Position
    let arabic: String
    let french: String
    var id: String { position.id }
}


struct WordRegion: Decodable {
    let position: Position
    let row: Int
    let left: CGFloat
    let right: CGFloat

    init(from decoder: Decoder) throws {
        var values = try decoder.unkeyedContainer()
        position = Position(chapter: try values.decode(Int.self), verse: try values.decode(Int.self),
                            index: try values.decode(Int.self))
        row = try values.decode(Int.self)
        left = try values.decode(CGFloat.self)
        right = try values.decode(CGFloat.self)
        guard values.isAtEnd, (1...15).contains(row), left > 0, right < 450, left < right else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    // Repère en points dans la page 450 × 740, origine en haut à gauche.
    // `lead` : blanc ajouté entre deux lignes à l’écran. Une page de papier n’en a pas.
    func rect(page: Int, lead: CGFloat = 0) -> CGRect {
        let center = CGFloat(row * 46 + (page <= 2 ? 161 : 0)) + lead * CGFloat(row - 1)
        return CGRect(x: left, y: center - 20, width: right - left, height: 40)
    }
}

// La place d’une page à l’écran. Elle ne dépend que de l’écran, jamais du micro ni de la traduction.
struct PageLayout: Equatable {
    static let mostLead: CGFloat = 3
    let scale: CGFloat
    let lead: CGFloat
    let window: CGRect
    var size: CGSize { CGSize(width: Mushaf.size.width, height: Mushaf.size.height + 14 * lead) }

    // Une page plus large que haute pour son écran laisse du blanc en bas : il va entre les lignes.
    init(page: Int, edition: Edition, available: CGSize) {
        var crop = Mushaf.window(page: page, edition: edition)
        scale = min(available.width / crop.width, available.height / crop.height)
        // En 1405, quelques signes de deux lignes se chevauchent : ses lignes ne peuvent pas s’écarter.
        let free = page <= 2 || edition == .madani1405 || scale <= 0 ? 0 : (available.height / scale - crop.height) / 14
        lead = min(Self.mostLead, max(0, free))
        crop.size.height += 14 * lead
        window = crop
    }
}

struct Mushaf {
    static let size = CGSize(width: 450, height: 740)

    // Fenêtre de lecture, en coordonnées PDF depuis le coin supérieur gauche.
    // Les pages d'ouverture sont centrées. Un signe de la page 158 atteint x = 4.
    // Le cadrage est indépendant de la visibilité des commandes.
    static func window(page: Int, edition: Edition) -> CGRect {
        if page <= 2 { return CGRect(x: 53, y: 180, width: 345, height: 374) }
        let left: CGFloat = page == 158 && edition == .madani1405 ? 0 : 8
        return CGRect(x: left, y: 17, width: 442 - left, height: 703)
    }

    // Limites entre les quinze lignes. Sur toutes les feuilles de 1441 et de 1421, au moins un point
    // reste blanc de chaque côté : écarter les lignes ne coupe aucun signe.
    static func cut(after row: Int) -> CGFloat {
        row <= 0 ? 0 : row >= 15 ? size.height : CGFloat(row * 46) + 23.6
    }

    // Les 604 pages de nuit ont les mêmes tracés avec des couleurs adaptées à l’inversion.
    static func sheet(page: Int, tajwid: Bool, night: Bool) -> Int {
        page + (tajwid && night ? 604 : 0)
    }

    let edition: Edition
    let pdf: URL
    let tajwidPDF: URL
    let pages: [[WordRegion]]
    private let lookup: [Position: Int]
    let verseWordCounts: [Int]

    func sheetNumber(page: Int, tajwid: Bool, night: Bool) -> Int {
        let base = Self.sheet(page: page, tajwid: tajwid, night: night)
        return base + (tajwid && edition != .madani1405 ? 604 : 0)
    }

    init(directory: URL, edition: Edition = .madani1441) throws {
        self.edition = edition
        pdf = directory.appendingPathComponent("Moushaf\(edition.rawValue).pdf")
        tajwidPDF = edition == .madani1405 ? directory.appendingPathComponent("Tajwid1405.pdf") : pdf
        let pages = try Self.regions(of: edition, in: directory)
        var numbers: [Position: Int] = [:]
        for (index, regions) in pages.enumerated() {
            for region in regions {
                guard numbers.updateValue(index + 1, forKey: region.position) == nil
                else { throw CocoaError(.fileReadCorruptFile) }
            }
        }
        guard FileManager.default.fileExists(atPath: pdf.path),
              FileManager.default.fileExists(atPath: tajwidPDF.path),
              pages.count == 604, pages.allSatisfy({ !$0.isEmpty }), numbers.count == 77880
        else { throw CocoaError(.fileReadCorruptFile) }
        self.pages = pages
        verseWordCounts = pages.map { row in row.reduce(0) { $0 + ($1.position.verse > 0 ? 1 : 0) } }
        lookup = numbers
    }

    // Les places des mots seules : le Moushaf papier n’a pas toujours la mise en page choisie dans l’app.
    static func regions(of edition: Edition, in directory: URL) throws -> [[WordRegion]] {
        let data = try Data(contentsOf: directory.appendingPathComponent("pages\(edition.rawValue).json"))
        return try JSONDecoder().decode([[WordRegion]].self, from: data)
    }

    func page(of position: Position) -> Int? { lookup[position] }

    func hit(_ point: CGPoint, on number: Int, lead: CGFloat = 0) -> Position? {
        guard (1...pages.count).contains(number) else { return nil }
        // Un petit espace entre deux glyphes va au mot le plus proche, jamais à une autre ligne.
        var closest: Position?
        var best: CGFloat = 7
        for region in pages[number - 1] {
            let frame = region.rect(page: number, lead: lead)
            guard abs(frame.midY - point.y) < 23 + lead / 2 else { continue }
            let distance = max(0, max(frame.minX - point.x, point.x - frame.maxX))
            if distance < best {
                best = distance
                closest = region.position
            }
        }
        return closest
    }
}

// La place de la page ne dépend que de l’écran. La barre garde la même hauteur au repos,
// au micro, à l’écoute et avec la traduction, donc le Moushaf ne bouge jamais.
enum ReaderLayout {
    static let line: CGFloat = 50
    static let row: CGFloat = 50
    static let dock = line + row

    // La barre d’accueil d’iOS recouvre déjà une partie de la marge basse.
    static func margin(bottom: CGFloat) -> CGFloat { bottom > 0 ? max(20, bottom - 12) : 4 }

    static func page(in screen: CGSize, top: CGFloat, bottom: CGFloat) -> CGSize {
        CGSize(width: screen.width, height: max(0, screen.height - top - margin(bottom: bottom) - dock))
    }
}
