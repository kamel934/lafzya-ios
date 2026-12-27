import Foundation

// Les deux grands journaux, mots et versets, ont chacun leur fichier. Les essais gardent tout dans leurs préférences.
enum Journal: String, CaseIterable {
    case words = "words.progress", verses = "study.reviews"

    static func folder(for defaults: UserDefaults) -> URL? {
        guard defaults === UserDefaults.standard else { return nil }
        return try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    }
    func file(for defaults: UserDefaults) -> URL? { Self.folder(for: defaults).map(file(in:)) }
    func file(in folder: URL) -> URL {
        folder.appendingPathComponent(self == .words ? "learning.json" : "revisions.json")
    }
}

// Tout ce que l’app retient, dans un seul fichier. Les extraits audio, trop lourds, restent sur l’iPhone.
// Le rappel et le guide de démarrage appartiennent au téléphone : une reprise n’y touche pas.
struct Backup: Codable {
    enum Value: Codable, Equatable {
        case flag(Bool), count(Int), measure(Double), text(String), names([String]), numbers([Int]), block(Data)
    }
    enum Shape { case flag, count, measure, text, names, numbers, block }
    enum Failure: LocalizedError {
        case foreign, newer, damaged, unsaved
        var errorDescription: String? {
            switch self {
            case .foreign: return "Ce fichier n’est pas une sauvegarde de Lafzya, ou il est incomplet."
            case .newer: return "Cette sauvegarde vient d’une version plus récente de Lafzya. Mettez l’app à jour, puis réessayez."
            case .damaged: return "Cette sauvegarde est abîmée. Rien n’a été changé."
            case .unsaved: return "L’enregistrement a échoué sur cet iPhone. Rien n’a été changé."
            }
        }
    }

    private static let mark = "Sauvegarde de Lafzya", current = 1
    let format: String
    let version: Int
    let app: String
    let date: Date
    let values: [String: Value]
    private let sum: String

    // Les blocs sont lus par ceux qui les ont écrits. Un bloc illisible repartirait de zéro sans prévenir.
    private static func reads<T: Decodable>(_ type: T.Type) -> (Data) -> Bool {
        { (try? JSONDecoder().decode(type, from: $0)) != nil }
    }
    private static let blocks: [String: (Data) -> Bool] = [
        "bookmarks": reads([Position].self), "position": reads(Position.self), "priorChapters": reads([Position].self),
        "saved": reads([SavedWord].self), "reader.highlights": reads([PassageMark].self),
        "reading.duration": ReadingLog.reads, "study.totals": reads(RecitationTotals.self),
        "study.history": reads([ReviewItem].self), "course.v1": Course.reads,
        "quiz.history": reads([String].self), "quiz.ranges": reads([String: QuizConfig].self), "quiz.config": reads(QuizConfig.self),
        Journal.words.rawValue: { Learning.started(in: $0) != nil }, Journal.verses.rawValue: Revisions.reads
    ]
    static let shapes: [String: Shape] = {
        var all = blocks.mapValues { _ in Shape.block }
        for key in ["tajwid", "night", "showErrorMarks", "reader.translateWhileReciting", "reading.keepClips", "words.varied",
                    "study.checks", "study.vowels", "study.hideMeaning", "passage.descending", "passage.recited"] { all[key] = .flag }
        for key in ["edition", "words.limit", "study.group"] { all[key] = .count }
        for key in ["reader.markerTone", "reading.mode", "study.feedback", "reciter", "tafsir.edition"] { all[key] = .text }
        all["size"] = .measure
        all["study.corrected"] = .names
        all["study.verses"] = .numbers
        return all
    }()

    init(of defaults: UserDefaults = .standard, folder: URL? = nil, app: String, now: Date = Date()) throws {
        var found = [String: Value]()
        for (key, shape) in Self.shapes { found[key] = shape.read(key, in: defaults) }
        if let folder = folder ?? Journal.folder(for: defaults) {
            for log in Journal.allCases {
                let file = log.file(in: folder)
                guard FileManager.default.fileExists(atPath: file.path) else { continue }
                // Un journal présent mais illisible ne doit jamais manquer sans qu’on le sache.
                guard let bytes = try? Data(contentsOf: file) else { throw Failure.unsaved }
                found[log.rawValue] = .block(bytes)
            }
        }
        // Un contenu vide, ou que l’app elle-même ne sait plus lire, rendrait toute la sauvegarde inutilisable.
        found = found.filter { Self.accepts($0.key, $0.value) }
        format = Self.mark
        version = Self.current
        self.app = app
        date = now
        values = found
        sum = Self.sum(found)
    }

    // Le fichier est entièrement vérifié avant de pouvoir remplacer quoi que ce soit.
    init(reading bytes: Data) throws {
        struct Header: Decodable { let format: String; let version: Int }
        guard let head = try? JSONDecoder().decode(Header.self, from: bytes), head.format == Self.mark else { throw Failure.foreign }
        guard head.version <= Self.current else { throw Failure.newer }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let whole = try? decoder.decode(Backup.self, from: bytes), Self.sum(whole.values) == whole.sum,
              whole.values.allSatisfy({ Self.accepts($0.key, $0.value) }) else { throw Failure.damaged }
        self = whole
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(self)
    }

    private static func accepts(_ key: String, _ value: Value) -> Bool {
        guard shapes[key] == value.shape else { return false }
        if case .block(let bytes) = value { return blocks[key]?(bytes) == true }
        return true
    }

    // Une empreinte du contenu lui-même, et non du texte du fichier : elle ne dépend pas de la version d’iOS.
    static func sum(_ values: [String: Value]) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        func add(_ bytes: Data) { for byte in bytes { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 } }
        for (key, value) in values.sorted(by: { $0.key < $1.key }) {
            add(Data((key + "=").utf8))
            switch value {
            case .flag(let v): add(Data([v ? 1 : 0]))
            case .count(let v): add(Data(String(v).utf8))
            case .measure(let v): add(Data(String(v.bitPattern).utf8))
            case .text(let v): add(Data(v.utf8))
            case .names(let v): add(Data(v.joined(separator: "\n").utf8))
            case .numbers(let v): add(Data(v.map(String.init).joined(separator: ",").utf8))
            case .block(let v): add(v)
            }
        }
        return String(hash, radix: 16)
    }

    // MARK: Reprise

    static func aside(for defaults: UserDefaults = .standard) -> URL? {
        Journal.folder(for: defaults)?.appendingPathComponent("avant-reprise.json")
    }

    // Les données en place sont d’abord mises de côté, dans un fichier du même format.
    func replace(_ defaults: UserDefaults = .standard, folder: URL? = nil, aside: URL, app: String) throws {
        let folder = folder ?? Journal.folder(for: defaults)
        let prior = try Backup(of: defaults, folder: folder, app: app)
        do {
            try prior.encoded().write(to: aside, options: .atomic)
            if let folder { try writeJournals(in: folder) }
        } catch { throw Failure.unsaved }
        // Ce que la sauvegarde ne contient pas est effacé. Un journal rangé dans son fichier quitte les préférences.
        for key in Self.shapes.keys {
            if let value = values[key], folder == nil || Journal(rawValue: key) == nil { defaults.set(value.object, forKey: key) }
            else { defaults.removeObject(forKey: key) }
        }
    }

    // Les deux journaux sont écrits à côté avant de prendre leur place : si l’iPhone est plein, rien n’a changé.
    private func writeJournals(in folder: URL) throws {
        let files = FileManager.default
        var ready = [(draft: URL, file: URL)]()
        do {
            for log in Journal.allCases {
                guard case .block(let bytes)? = values[log.rawValue] else { continue }
                let file = log.file(in: folder), draft = file.appendingPathExtension("reprise")
                try bytes.write(to: draft)
                ready.append((draft, file))
            }
        } catch {
            for item in ready { try? files.removeItem(at: item.draft) }
            throw error
        }
        // Les anciens s’écartent sans être effacés. Si un déplacement échoue, chacun retrouve sa place.
        var old = [(file: URL, kept: URL)](), placed = [URL]()
        do {
            for log in Journal.allCases {
                let file = log.file(in: folder), kept = file.appendingPathExtension("avant")
                guard files.fileExists(atPath: file.path) else { continue }
                try? files.removeItem(at: kept)
                try files.moveItem(at: file, to: kept)
                old.append((file, kept))
            }
            for item in ready {
                try files.moveItem(at: item.draft, to: item.file)
                placed.append(item.file)
            }
        } catch {
            for file in placed { try? files.removeItem(at: file) }
            for item in old { try? files.moveItem(at: item.kept, to: item.file) }
            for item in ready { try? files.removeItem(at: item.draft) }
            throw error
        }
        for item in old { try? files.removeItem(at: item.kept) }
    }

    // MARK: Contenu

    var known: Int { if case .numbers(let v)? = values["study.verses"] { return v.count } else { return 0 } }
    var words: Int {
        guard case .block(let bytes)? = values[Journal.words.rawValue] else { return 0 }
        return Learning.started(in: bytes) ?? 0
    }
    var marks: Int {
        func count<T: Decodable>(_ key: String, _ type: T.Type) -> Int {
            guard case .block(let bytes)? = values[key] else { return 0 }
            return (try? JSONDecoder().decode([T].self, from: bytes))?.count ?? 0
        }
        return count("bookmarks", Position.self) + count("reader.highlights", PassageMark.self)
    }
    var summary: String {
        func part(_ n: Int, _ one: String, _ many: String) -> String? { n == 0 ? nil : "\(n) \(n == 1 ? one : many)" }
        let parts = [part(known, "verset connu", "versets connus"), part(words, "mot commencé", "mots commencés"),
                     part(marks, "marque-page ou surlignage", "marque-pages et surlignages")].compactMap { $0 }
        return parts.isEmpty ? "Vos réglages, sans verset connu ni mot commencé." : parts.joined(separator: ", ") + "."
    }
}

extension Backup.Value {
    var shape: Backup.Shape {
        switch self {
        case .flag: return .flag
        case .count: return .count
        case .measure: return .measure
        case .text: return .text
        case .names: return .names
        case .numbers: return .numbers
        case .block: return .block
        }
    }
    var object: Any {
        switch self {
        case .flag(let v): return v
        case .count(let v): return v
        case .measure(let v): return v
        case .text(let v): return v
        case .names(let v): return v
        case .numbers(let v): return v
        case .block(let v): return v
        }
    }
}

extension Backup.Shape {
    func read(_ key: String, in defaults: UserDefaults) -> Backup.Value? {
        let found = defaults.object(forKey: key)
        switch self {
        case .flag: return (found as? Bool).map(Backup.Value.flag)
        case .count: return (found as? Int).map(Backup.Value.count)
        case .measure: return (found as? Double).map(Backup.Value.measure)
        case .text: return (found as? String).map(Backup.Value.text)
        case .names: return (found as? [String]).map { .names($0.sorted()) }
        case .numbers: return (found as? [Int]).map { .numbers($0.sorted()) }
        case .block: return (found as? Data).map(Backup.Value.block)
        }
    }
}
