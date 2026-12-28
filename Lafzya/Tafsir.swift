import Foundation
import Compression

enum TafsirEdition: String, CaseIterable, Identifiable {
    case french, saadiFrench, saadi, kathir
    var id: String { rawValue }
    var title: String {
        switch self {
        case .french: return "Ibn Kathir · français"
        case .saadiFrench: return "As-Sa’di · français (IA)"
        case .saadi: return "As-Sa’di · arabe"
        case .kathir: return "Ibn Kathir · arabe"
        }
    }
    var isArabic: Bool { self == .saadi || self == .kathir }
    var resource: Int { self == .saadi ? 91 : 14 }
}

struct Commentary {
    let first, last: Int
    let text: String
    let introduction: String?
    // Ce qui explique le verset demandé, quand le commentaire porte sur un groupe de versets.
    var own: Extract?
    var range: String { Self.range(first,last) }

    struct Extract: Equatable {
        // Les versets voisins que l’auteur explique avec les mêmes phrases.
        let first, last: Int
        let text: String
        var range: String { Commentary.range(first,last) }
    }
    static func range(_ a: Int, _ b: Int) -> String { a == b ? "Verset \(a)" : "Versets \(a) à \(b)" }
}

// Où l’auteur parle de chaque verset : des positions dans le texte, préparées par Outils/tafsir_versets.py.
struct VerseIndex: Decodable {
    struct Passage: Decodable {
        let first, last, size: Int
        let spans: [[Int]]
        init(from decoder: Decoder) throws {
            var row = try decoder.unkeyedContainer()
            first = try row.decode(Int.self)
            last = try row.decode(Int.self)
            size = try row.decode(Int.self)
            spans = try row.decode([[Int]].self)
        }
    }
    let editions: [String:[String:[Passage]]]
    init(from decoder: Decoder) throws {
        editions = try decoder.singleValueContainer().decode([String:[String:[Passage]]].self)
    }

    static let shared: VerseIndex? = Bundle.main.url(forResource:"tafsir-versets",withExtension:"json",subdirectory:"Corpus")
        .flatMap { try? Data(contentsOf:$0) }.flatMap { try? JSONDecoder().decode(VerseIndex.self,from:$0) }

    // Un texte qui a changé depuis la préparation garde sa forme entière : rien n’est attribué au hasard.
    func extract(_ item: Commentary, of request: TafsirRequest) -> Commentary.Extract? {
        guard item.first < item.last, (item.first...item.last).contains(request.verse),
              let row = editions[request.edition.rawValue]?[String(request.chapter)]?.first(where: { $0.first == item.first && $0.last == item.last }),
              row.size == item.text.utf16.count, row.spans.count == item.last - item.first + 1 else { return nil }
        let at = request.verse - item.first, spans = row.spans[at]
        guard spans != [0,row.size] else { return nil }
        let units = item.text.utf16
        var parts: [String] = []
        for i in stride(from:0,to:spans.count - 1,by:2) {
            guard spans[i] >= 0, spans[i] < spans[i+1], spans[i+1] <= row.size,
                  let part = String(units[units.index(units.startIndex,offsetBy:spans[i])..<units.index(units.startIndex,offsetBy:spans[i+1])]) else { return nil }
            parts.append(part)
        }
        guard !parts.isEmpty else { return nil }
        var low = at, high = at
        while low > 0, row.spans[low-1] == spans { low -= 1 }
        while high + 1 < row.spans.count, row.spans[high+1] == spans { high += 1 }
        return Commentary.Extract(first:item.first + low,last:item.first + high,text:parts.joined(separator:"\n\n"))
    }
}

struct TafsirRequest: Hashable {
    let chapter, verse: Int
    let edition: TafsirEdition
    private var url: URL? {
        guard edition != .saadiFrench else { return nil }
        if edition == .french {
            return URL(string: "https://tafsir.be/content/tafsir/" + String(format: "%03d.json",chapter))!
        }
        return URL(string: "https://api.quran.com/api/v4/tafsirs/\(edition.resource)/by_ayah/\(chapter):\(verse)")!
    }

    struct KutubSection: Decodable {
        let chapter, first, last, page, end: Int
        func covers(_ c: Int, _ v: Int) -> Bool {
            chapter == c && first <= v && v <= last && page >= 30 && page <= end && end <= 2140
        }
    }

    private static let sections: [KutubSection] = {
        guard let file = Bundle.main.url(forResource:"saadi-fr",withExtension:"json",subdirectory:"Corpus"),
              let data = try? Data(contentsOf:file) else { return [] }
        return (try? JSONDecoder().decode([KutubSection].self,from:data)) ?? []
    }()

    // Ne lire que le texte visible dans le bloc de traduction.
    static func kutubText(_ data: Data) throws -> String {
        guard let html = String(data:data,encoding:.utf8),
              let start = html.range(of:#"<div\b[^>]*\bclass=["']book-translation-markdown(?:\s[^"']*)?["'][^>]*>"#,options:.regularExpression),
              let end = html.range(of:"</div>",range:start.upperBound..<html.endIndex) else {
            throw URLError(.cannotParseResponse)
        }
        let content = String(html[start.upperBound..<end.lowerBound])
        guard content.contains("<p"), !content.contains("<script"), !content.contains("<div") else {
            throw URLError(.cannotParseResponse)
        }
        let text = plainText(content)
        guard !text.isEmpty else { throw URLError(.cannotParseResponse) }
        return text
    }

    private func kutub() async throws -> Commentary {
        guard let section = Self.sections.first(where:{ $0.covers(chapter,verse) }) else {
            throw URLError(.resourceUnavailable)
        }
        let directory = FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("Kutub-42-fr-v1",isDirectory:true)
        var pages = [String]()
        for n in section.page...section.end {
            try Task.checkCancellation()
            let file = directory.appendingPathComponent("\(n).txt")
            if let text = try? String(contentsOf:file,encoding:.utf8), !text.isEmpty {
                pages.append(text)
                continue
            }
            let url = URL(string:"https://kutub.io/fr/book/42/\(n)")!
            var request = URLRequest(url:url,timeoutInterval:22)
            request.setValue("fr-FR",forHTTPHeaderField:"Accept-Language")
            let (data,response) = try await URLSession.shared.data(for:request)
            try Task.checkCancellation()
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  response.url?.host == url.host, response.url?.path == url.path else {
                throw URLError(.badServerResponse)
            }
            let text = try Self.kutubText(data)
            try? FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
            try? text.write(to:file,atomically:true,encoding:.utf8)
            pages.append(text)
        }
        return Commentary(first:section.first,last:section.last,
                          text:pages.joined(separator:"\n\n"),introduction:nil)
    }

    private struct French: Decodable {
        struct Paragraph: Decodable { let from, to: Int; let html: String }
        struct Intro: Decodable { let html: String }
        let surah: Int
        let intro: Intro?
        let passages: [Paragraph]
    }
    private struct Arabic: Decodable {
        struct Entry: Decodable {
            struct Reference: Decodable { let id: Int }
            let resource_id: Int
            let verses: [String: Reference]
            let text: String
        }
        let tafsir: Entry
    }

    func decode(_ data: Data) throws -> Commentary {
        let invalid = URLError(.cannotParseResponse)
        guard edition != .saadiFrench else { throw invalid }
        let first: Int, last: Int, html: String
        var introduction: String?
        if edition == .french {
            let item = try JSONDecoder().decode(French.self, from: data)
            guard item.surah == chapter,
                  let group = item.passages.first(where: { $0.from <= verse && verse <= $0.to }) else { throw invalid }
            (first,last,html) = (group.from,group.to,group.html)
            if let intro = item.intro {
                let plain = Self.plainText(intro.html)
                if !plain.isEmpty { introduction = plain }
            }
        } else {
            let item = try JSONDecoder().decode(Arabic.self, from: data).tafsir
            guard item.resource_id == edition.resource, item.verses["\(chapter):\(verse)"] != nil else { throw invalid }
            let numbers = item.verses.keys.compactMap { key in
                key.hasPrefix("\(chapter):") ? Int(key.split(separator:":").last ?? "") : nil
            }
            (first,last,html) = (numbers.min() ?? verse,numbers.max() ?? verse,item.text)
        }
        let text = Self.plainText(html)
        guard !text.isEmpty else { throw invalid }
        return Commentary(first:first,last:last,text:text,introduction:introduction)
    }

    private static func plainText(_ html: String) -> String {
        // Lire uniquement le texte. Les balises ne sont jamais exécutées.
        var text = html.replacingOccurrences(of: #"(?i)</(?:p|li|h[1-6])\s*>|<br\s*/?>"#, with:"\n\n",options:.regularExpression)
            .replacingOccurrences(of: #"(?i)<li\b[^>]*>"#,with:"• ",options:.regularExpression)
            .replacingOccurrences(of: #"<[^>]*>"#,with:"",options:.regularExpression)
        for (entity,value) in [("&#x27;","'"),("&#39;","'"),("&apos;","'"),("&nbsp;"," "),("&quot;","\""),("&lt;","<"),("&gt;",">"),("&amp;","&")] {
            text = text.replacingOccurrences(of:entity,with:value)
        }
        text = text.replacingOccurrences(of:"\n{3,}",with:"\n\n",options:.regularExpression)
            .trimmingCharacters(in:.whitespacesAndNewlines)
        return text
    }

    private struct SaadiChapter: Decodable {
        struct Passage: Decodable {
            let from, to: Int
            let text: String
        }
        let source: String
        let surah: Int
        let passages: [Passage]
    }

    // Une sourate par bloc DEFLATE, précédé de sa taille décompressée en octets.
    private func localSaadi(_ data: Data) throws -> Commentary {
        let invalid = URLError(.cannotParseResponse)
        guard data.count > 4 else { throw invalid }
        let size = Int(data.prefix(4).enumerated().reduce(UInt32(0)) {
            $0 | (UInt32($1.element) << (8 * $1.offset))
        })
        guard (1...2_000_000).contains(size) else { throw invalid }
        var decoded = Data(count:size + 1)
        let written = decoded.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
            data.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
                compression_decode_buffer(dst.bindMemory(to:UInt8.self).baseAddress!, dst.count,
                    src.bindMemory(to:UInt8.self).baseAddress!.advanced(by:4), src.count - 4,
                    nil, COMPRESSION_ZLIB)
            }
        }
        guard written == size else { throw invalid }
        decoded.removeLast()
        let item = try JSONDecoder().decode(SaadiChapter.self, from:decoded)
        guard item.source == "https://kutub.io/fr/book/42", item.surah == chapter,
              let passage = item.passages.first(where: { $0.from <= verse && verse <= $0.to }),
              !passage.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { throw invalid }
        return Commentary(first:passage.from,last:passage.to,text:passage.text,introduction:nil)
    }

    private var localDirectory: URL? {
        guard !edition.isArabic else { return nil }
        let name = edition == .saadiFrench ? "SaadiFR" : "TafsirFR"
        return Bundle.main.resourceURL?.appendingPathComponent("Corpus",isDirectory:true)
            .appendingPathComponent(name,isDirectory:true)
    }

    var hasBundledEdition: Bool {
        guard let directory = localDirectory else { return false }
        return FileManager.default.fileExists(atPath:directory.path)
    }

    // Priorité absolue aux ressources intégrées, même si le cache d’une ancienne version existe.
    func bundled(in directory: URL?) throws -> Commentary? {
        guard !edition.isArabic, let directory,
              FileManager.default.fileExists(atPath:directory.path) else { return nil }
        guard (1...114).contains(chapter), verse > 0 else { throw URLError(.badURL) }
        if edition == .saadiFrench {
            let file = directory.appendingPathComponent(String(format:"%03d.deflate",chapter))
            return try localSaadi(Data(contentsOf:file, options:.mappedIfSafe))
        }
        let file = directory.appendingPathComponent(String(format:"%03d.json",chapter))
        return try decode(Data(contentsOf:file, options:.mappedIfSafe))
    }

    func load() async throws -> Commentary {
        var item = try await whole()
        item.own = VerseIndex.shared?.extract(item,of:self)
        return item
    }

    private func whole() async throws -> Commentary {
        if let local = try bundled(in:localDirectory) { return local }
        if edition == .saadiFrench { return try await kutub() }
        return try await online()
    }

    private func online() async throws -> Commentary {
        let directory = FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("Tafsir-v1",isDirectory:true)
        let key = "\(edition.rawValue)-\(chapter)-\(edition == .french ? 0 : verse).json"
        let file = directory.appendingPathComponent(key)
        if let data = try? Data(contentsOf:file), let entry = try? decode(data) { return entry }
        guard let url else { throw URLError(.badURL) }
        var request = URLRequest(url:url,timeoutInterval:18)
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        request.setValue("Lafzya/0.3.0",forHTTPHeaderField:"User-Agent")
        let (data,response) = try await URLSession.shared.data(for:request)
        try Task.checkCancellation()
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let entry = try decode(data)
        try? FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        try? data.write(to:file,options:.atomic)
        return entry
    }
}
