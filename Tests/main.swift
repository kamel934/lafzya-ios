import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

let corpus = try Corpus(directory: URL(fileURLWithPath: "Lafzya/Corpus", isDirectory: true))
let suite = "Lafzya-Tests-\(UUID().uuidString)"
let settings = UserDefaults(suiteName: suite)!
defer { settings.removePersistentDomain(forName: suite) }
let reader = try Reader(corpus: corpus, defaults: settings)
precondition(reader.position == .start && reader.verse.id == 1 && !reader.tajwid)
precondition(!reader.hasPreviousWord && reader.hasNextWord)
reader.step(-1)
precondition(reader.position == .start)
reader.step(1)
let word = reader.word.arabic
reader.tajwid = true
reader.night = true
reader.size = 38
reader.toggleSaved()
let restored = try Reader(corpus: corpus, defaults: settings)
precondition(restored.marked && restored.tajwid && restored.night && restored.size == 38)
precondition(restored.position == reader.position && restored.word.arabic == word)
restored.toggleSaved()
precondition(restored.saved.isEmpty)
reader.open(1, fromEnd: true)
precondition(reader.hasPreviousWord && reader.hasNextWord)
reader.step(1)
precondition(reader.position == Position(chapter: 2, verse: 0, index: 0))
reader.step(-1)
precondition(reader.position.chapter == 1 && reader.position == reader.reading.last)
reader.open(9)
precondition(reader.position.verse == 1)
reader.open(114, fromEnd: true)
precondition(reader.hasPreviousWord && !reader.hasNextWord)
reader.step(1)
precondition(reader.position == reader.reading.last && reader.position.chapter == 114)
reader.open(2, at: Position(chapter: 2, verse: 282, index: 0))
precondition(reader.verse.words.count > 120)
reader.open(1, at: Position(chapter: 1, verse: 7, index: 999))
precondition(reader.position.chapter == 2 && reader.failed)
precondition(corpus.chapters[0].matches("fatiha") && corpus.chapters[1].matches("vache"))
var verses = 0, words = 0, supplements = 0, spans = 0
var rules = Set<Rule>()
let atlas = corpus.mushaf
// Écrans portrait, avec les zones réservées par iOS en haut et en bas.
let screens: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [(375,667,20,0), (375,812,44,34), (393,852,59,34),
                                                      (402,874,62,34), (430,932,59,34), (440,956,62,34)]
var ordered: [Position] = []
for chapter in corpus.chapters {
    let book = try corpus.read(chapter.id)
    precondition((book.first.verse == 0) == ![1, 9].contains(chapter.id))
    for verse in book.verses {
        for i in verse.words.indices {
            ordered.append(Position(chapter: chapter.id, verse: verse.id, index: i))
        }
        guard verse.id != 0 else { continue }
        verses += 1
        for (i, w) in verse.words.enumerated() {
            words += 1
            if w.supplement { supplements += 1 }
            precondition(!w.arabic.isEmpty && !w.french.isEmpty && !w.arabic.contains("<"))
            let position = Position(chapter: chapter.id, verse: verse.id, index: i)
            precondition(book.position(at: book.distance(position)) == position)
            var end = 0
            for span in w.spans {
                spans += 1
                precondition(span.start >= end && span.start < span.end && span.end <= w.arabic.utf16.count)
                end = span.end
                rules.insert(span.rule)
            }
        }
    }
}
precondition(verses == 6236 && words == 77432 && supplements == 3 && spans == 69890)
precondition(rules == Set(Rule.allCases))
precondition(atlas.pages.flatMap { $0.map(\.position) } == ordered)
precondition(atlas.pages.count == 604 && ordered.count == 77880)
for (i, regions) in atlas.pages.enumerated() {
    let page = i + 1
    for night in [false, true] {
        precondition(Mushaf.sheet(page: page, tajwid: false, night: night) == page)
        precondition(Mushaf.sheet(page: page, tajwid: true, night: night) == page + (night ? 604 : 0))
    }
    reader.goToPage(page)
    precondition(reader.page == page && reader.position == regions[0].position)
    let content = try reader.pageWords()
    precondition(content.count == regions.count)
    for (width, height, top, bottom) in screens {
        // Une seule place par écran. Ni le micro ni la traduction n’entrent dans ce calcul.
        let available = ReaderLayout.page(in: CGSize(width: width, height: height), top: top, bottom: bottom)
        precondition(available.height + top + ReaderLayout.margin(bottom: bottom) + ReaderLayout.dock == height)
        let place = PageLayout(page: page, edition: atlas.edition, available: available)
        let scale = place.scale, crop = place.window, lead = place.lead
        precondition(CGRect(origin: .zero, size: place.size).contains(crop))
        // Le blanc laissé sous la page va entre les lignes, sans jamais la faire déborder.
        precondition(lead >= 0 && lead <= PageLayout.mostLead && (page > 2 || lead == 0))
        precondition(page <= 2 || lead == PageLayout.mostLead || crop.height * scale > available.height - 0.001)
        precondition(crop.width * scale <= available.width + 0.001)
        precondition(crop.height * scale <= available.height + 0.001)
        let old = min(width / 450, (height - top - bottom - 257) / 740)
        precondition(scale > old * 1.2)
        // Jamais plus petite qu’avec l’ancienne barre du haut, avec ou sans la traduction.
        for dock: CGFloat in [56, 144] {
            let before = height - top - ReaderLayout.margin(bottom: bottom) - 48 - dock
            precondition(scale >= PageLayout(page: page, edition: atlas.edition, available: CGSize(width: width, height: before)).scale)
        }
        for area in regions {
            let frame = area.rect(page: page, lead: lead)
            precondition(crop.contains(frame) && frame.maxY + 3.4 <= crop.maxY)
            precondition(atlas.hit(CGPoint(x: frame.midX, y: frame.maxY), on: page, lead: lead) == area.position)
            let center = CGPoint(x: (frame.midX - crop.minX) * scale, y: (frame.midY - crop.minY) * scale)
            let source = CGPoint(x: center.x / scale + crop.minX, y: center.y / scale + crop.minY)
            precondition(frame.contains(source))
        }
    }
    for area in regions {
        let frame = area.rect(page: page)
        precondition(CGRect(origin: .zero, size: Mushaf.size).contains(frame))
        let hit = atlas.hit(CGPoint(x: frame.midX, y: frame.midY), on: page)
        precondition(hit == area.position && atlas.page(of: area.position) == page)
    }
}
precondition(atlas.pages[0].map(\.row).last == 8)
precondition(atlas.pages[2].first?.position == Position(chapter: 2, verse: 6, index: 0))
precondition(Set(atlas.pages[603].map { $0.position.chapter }) == [112,113,114])
reader.select(Position(chapter: 113, verse: 2, index: 0))
precondition(reader.page == 604 && reader.verse.id == 2 && reader.position.chapter == 113)
reader.goToPage(605)
precondition(reader.page == 604)
reader.goToPage(3)
reader.step(-1)
precondition(reader.page == 2)
reader.step(1)
precondition(reader.page == 3)
let resumed = try Reader(corpus: corpus, defaults: settings)
precondition(resumed.page == 3 && resumed.position == reader.position)
print("OK — 604 pages, \(ordered.count) zones tactiles et ordre de lecture, dont la page 604 multisourate.")
print("OK — \(corpus.chapters.count) sourates, \(verses) versets, \(words) mots, \(spans) plages, \(rules.count) règles.")
print("OK — navigation, basmala, lignes, recherche, carnet, réglages et reprise.")
print("OK — cadrage normal et plein écran sur \(screens.count) formats, zones de texte et repères inclus.")

struct AudioIndex: Decodable {
    struct Entry: Decodable {
        let s, a: Int
        let w: [String]
    }
    let ayahs: [Entry]
}
let audio = URL(fileURLWithPath: "Lafzya/Corpus/Voice", isDirectory: true)
let reference = try JSONDecoder().decode(AudioIndex.self, from: Data(contentsOf: audio.appendingPathComponent("reference/ref-v3.json")))
let modelURL = audio.appendingPathComponent("tilawa-v3-lite-c16-l256-int8@1/model.onnx")
let bytes = try modelURL.resourceValues(forKeys: [.fileSizeKey]).fileSize
let verifierURL = audio.appendingPathComponent("tilawa-v5-word-microscope-int8@1/model.onnx")
let verifierBytes = try verifierURL.resourceValues(forKeys: [.fileSizeKey]).fileSize
precondition(bytes == 24_869_045 && verifierBytes == 2_293_351 && reference.ayahs.count == 6_236)
var locations: [Position] = []
for ayah in reference.ayahs {
    for i in ayah.w.indices {
        let spot = RecitationLocation(chapter: ayah.s, verse: ayah.a, word: i+1)
        let p = spot.position(in: atlas)!
        if p == locations.last {
            precondition(ayah.s == 37 && ayah.a == 130 && i == 3)
        } else { locations.append(p) }
    }
}
precondition(locations == ordered.filter { $0.verse != 0 })
for invalid in [(0,1,1), (2,0,1), (1,1,0), (37,130,5), (115,1,1)] {
    precondition(RecitationLocation(chapter: invalid.0, verse: invalid.1, word: invalid.2).position(in: atlas) == nil)
}
for (s,v,w,page) in [(71,7,6,570), (2,6,4,3), (112,1,4,604), (1,1,1,1)] {
    reader.select(RecitationLocation(chapter: s, verse: v, word: w).position(in: atlas)!)
    precondition(reader.page == page && reader.verse.id == v && reader.position.index == w-1)
}
print("OK — index vocal, 77 433 positions Tilawa vers 77 432 mots Lafzya, changements de page et de sourate.")

let study = reader.study
let chapter112 = corpus.chapters[111]
let start112 = Position(chapter: 112, verse: 1, index: 0)
reader.open(112, at: start112)
study.mask(true, at: start112)
study.begin(at: start112)
precondition(study.revealed.isEmpty && study.prompt == start112)
study.reveal(.word, in: reader.reading)
precondition(study.revealed == [start112] && study.prompt?.index == 1)
precondition(study.memorized.isEmpty)
let last112 = Position(chapter: 112, verse: 1, index: 3)
study.follow(last112, spanStart: last112, in: reader.reading)
precondition(study.memorized.isEmpty)
study.begin(at: start112)
study.follow(last112, spanStart: start112, in: reader.reading)
precondition(study.revealed.count == 4 && study.known(112,1) && study.count(chapter112) == 1)
precondition(study.prompt?.verse == 2 && study.prompt?.index == 0)
study.setKnown(chapter112, true)
precondition(study.count(chapter112) == 4)
study.setKnown(chapter112, false, verse: 3)
precondition(!study.known(112,3) && study.count(chapter112) == 3)
study.mask(false, at: last112)
study.follow(reader.reading.last, spanStart: start112, in: reader.reading)
precondition(study.count(chapter112) == 3 && study.revealed.isEmpty)
let pronunciations: [Slip] = [.vowel, .length, .doubling, .longVowel, .vowelDuration, .consonant, .ghunna, .tafkheem, .qalqalah]
for kind in pronunciations {
    let code = kind == .consonant ? "consonant_h_ha" : kind.rawValue
    precondition(Slip.classify(code,expected:nil,heard:nil) == kind && kind.vocalization)
}
precondition(ReviewItem.difference("حa","هa")?.contains("ح") == true)
for kind in [Slip.wrong, .omitted, .added, .skipped] + pronunciations {
    let n = study.history.count
    study.check(id: kind.rawValue, state: "suspected", at: start112, kind: kind)
    precondition(study.history.count == n)
    for _ in 0...1 { study.check(id: kind.rawValue, state: "confirmed", at: start112, kind: kind) }
    precondition(study.history.count == n + 1 && study.flagged.contains(start112))
    study.check(id: kind.rawValue, state: "resolved", at: start112, kind: kind)
    precondition(study.history.count == n && study.flagged.isEmpty)
}
study.check(id: "a", state: "confirmed", at: start112, kind: .wrong)
study.check(id: "a", state: "uncertain", at: start112, kind: .wrong)
precondition(study.history.isEmpty)
study.vowels = false
for kind in pronunciations {
    study.check(id: kind.rawValue, state: "confirmed", at: start112, kind: kind)
}
precondition(study.history.isEmpty)
study.check(id:"c", state:"confirmed", at: last112, kind: .omitted)
study.note(.vowel, at: last112)
reader.select(last112)
let restart = try Reader(corpus: corpus, defaults: settings)
precondition(restart.position == last112 && restart.page == 604)
precondition(restart.study.history.count == 2 && !restart.study.vowels && restart.study.count(chapter112) == 3)
precondition(Slip.classify("wrong_word",expected:"هuوa",heard:"هiوa") == .vowel)
precondition(Slip.classify("wrong_word",expected:"هuوa",heard:"قuل") == .wrong)
precondition(ReviewItem.difference("هuوa","هiوa")?.contains("kasra") == true)
print("OK — dévoilement, indices, versets entiers, sourates connues, reprise au mot, erreurs et rétractations.")
var sizes = [String:Int]()
for ch in corpus.chapters {
    for v in try corpus.read(ch.id).verses where v.id > 0 { sizes["\(ch.id):\(v.id)"] = v.words.count }
}
for (key, matches) in corpus.echoes {
    precondition(Set(matches.map(\.id)).count == matches.count && sizes[key] != nil)
    for match in matches {
        precondition(match.id != key && sizes[match.id] != nil)
        precondition(match.left.allSatisfy { (0..<sizes[key]!).contains($0) })
        precondition(match.right.allSatisfy { (0..<sizes[match.id]!).contains($0) })
    }
}
precondition(corpus.echoes["94:5"]?.contains { $0.id=="94:6" && $0.left == [0] && $0.right == [0] } == true)
print("OK — \(corpus.echoes.count) versets rapprochés, index et écarts contrôlés.")

let maskedReader = try Reader(corpus: corpus, defaults: settings)
let mode = maskedReader.study
let before = mode.memorized
mode.begin(at: maskedReader.position)
for (n, page) in atlas.pages.enumerated() {
    let places = page.filter { $0.position.verse != 0 }
    let here = places[places.count / 2].position
    let book = try corpus.read(here.chapter)
    mode.mask(true, at: here)
    precondition(mode.concealed(on: page).count == page.count)
    mode.follow(here, spanStart: here, in: book)
    let cut = page.firstIndex(where: { $0.position == here })!
    let hidden = mode.concealed(on: page)
    precondition(hidden == Set(page.dropFirst(cut + 1).map(\.position)), "masque page \(n+1)")
    if book.verse(here.verse).words.count > 1 {
        precondition(before.contains(Study.key(here.chapter,here.verse)) == mode.known(here.chapter,here.verse))
    }
}
let mid = Position(chapter:71, verse:7, index:6)
let nuh = try corpus.read(71)
mode.maskDuringRecitation(at: mid, in: nuh)
precondition(mode.prompt?.index == 7 && !mode.known(71,7))
let remaining = mode.concealed(on: atlas.pages[569])
precondition(remaining.contains(mode.prompt!) && !remaining.contains(mid))
precondition(!remaining.contains(where: { $0.chapter == 70 }))
mode.reveal(.word, in: nuh)
precondition(mode.concealed(on: atlas.pages[569]).count == remaining.count - 1)
print("OK — dévoilement du début de chacune des 604 pages, dont la transition de 70 à 71 et les indices.")

let suite2 = "Lafzya-Read-\(UUID().uuidString)"
let pref2 = UserDefaults(suiteName: suite2)!
defer { pref2.removePersistentDomain(forName: suite2) }
let app = try Reader(corpus: corpus, defaults: pref2)
precondition(app.edition == .madani1441 && app.bookmarks.isEmpty)
app.open(71, at: mid)
precondition(app.page == 570 && app.section.juz == 29 && app.section.hizb == 57)
app.toggleBookmark()
precondition(app.bookmarkHere == mid && app.saved.isEmpty)
let moving = Position(chapter:70, verse:40, index:0)
app.open(70, at:moving)
precondition(app.page == 569)
app.toggleBookmark()
for edition in Edition.allCases {
    app.setEdition(edition)
    let m = app.corpus.mushaf
    precondition(!app.failed && app.edition == edition && app.position == moving)
    precondition(app.page == (edition == .madani1405 ? 570 : 569))
    precondition(app.bookmarks.contains(mid) && app.bookmarks.contains(moving))
    precondition(m.pages.flatMap { $0.map(\.position) } == ordered)
    for (i, regions) in m.pages.enumerated() {
        let n = i + 1
        let box = Mushaf.window(page:n,edition:edition)
        for area in regions {
            let frame = area.rect(page:n)
            precondition(box.contains(frame) && m.page(of:area.position) == n)
            precondition(m.hit(CGPoint(x:frame.midX,y:frame.midY), on:n) == area.position)
        }
        precondition(m.sheetNumber(page:n,tajwid:false,night:false) == n)
        precondition(m.sheetNumber(page:n,tajwid:true,night:true) == n + (edition == .madani1405 ? 604 : 1208))
    }
}
let app2 = try Reader(corpus:corpus,defaults:pref2)
precondition(app2.edition == .madani1405 && app2.bookmarks.count == 2 && app2.position == moving)
app2.removeBookmark(moving)
app2.setEdition(.madani1441)
app2.open(71,at:mid)
precondition(app2.bookmarkHere == mid)
app2.toggleBookmark()
precondition(app2.bookmarks.isEmpty)
app2.open(114,at:Position(chapter:114,verse:6,index:0))
precondition(app2.section.juz == 30 && app2.section.hizb == 60)
print("OK — 3 éditions, 233 640 zones, page 569 ↔ 570, marque-pages, juz et hizb.")
app2.open(112,at:start112)
let stats = app2.study
stats.mask(true,at:start112)
app2.disclose(.word)
precondition(stats.revealed == [start112] && stats.prompt?.index == 1)
app2.disclose(.verse)
precondition(stats.revealed.count == 4 && stats.prompt?.verse == 2)
app2.disclose(.verse)
precondition(stats.revealed.count == 6 && stats.prompt?.verse == 3)
precondition(stats.totals.completed == 0 && stats.memorized.isEmpty)
app2.disclose(.verse)
app2.disclose(.verse)
precondition(stats.prompt?.chapter == 113)
app2.disclose(.word)
precondition(app2.position.chapter == 113 && stats.prompt?.index == 1)
app2.open(112,at:start112)
stats.mask(false,at:start112)
stats.begin(at:start112)
for repeatNo in 0...1 {
    for index in 0..<4 {
        let q = Position(chapter:112, verse:1, index:index)
        stats.follow(q,spanStart:start112,in:app2.reading,timeMs:Double(4*repeatNo+index+1)*500)
    }
}
precondition(stats.totals.completed == 2 && stats.totals.unique.count == 1 && stats.totals.seconds == 4)
precondition(stats.memorized.isEmpty)
stats.mask(true,at:start112)
stats.follow(Position(chapter:112,verse:2,index:1),spanStart:Position(chapter:112,verse:2,index:0),in:app2.reading,timeMs:64000)
stats.finishSession()
let again = try Reader(corpus:corpus,defaults:pref2)
precondition(again.study.totals.completed == 3 && again.study.totals.unique.count == 2)
precondition(again.study.totals.seconds == 7 && again.study.count(chapter112) == 1)
print("OK — mot, verset, passage à une autre sourate, achèvement, répétitions, durée et persistance.")

let nav = try Reader(corpus: corpus, defaults: pref2)
nav.goToPage(571)
let nuh11 = Position(chapter: 71, verse: 11, index: 0)
precondition(nav.position == nuh11 && nav.section.juz == 29 && nav.section.hizb == 57)
precondition(nav.passage(" 71: 11") == nuh11 && nav.passage("71:29") == nil)
precondition(nav.passage("1:0") == nil && nav.passage("71:") == nil && nav.passage("71:11:1") == nil)
nav.step(1)
let lastWord = nav.position
nav.open(18)
nav.open(1)
nav.step(1)
let navAgain = try Reader(corpus: corpus, defaults: pref2)
precondition(navAgain.recent[2] == lastWord && navAgain.recent[0] == nav.position)
navAgain.panel = .chapters
navAgain.open(71, at: lastWord)
precondition(navAgain.locator == lastWord && navAgain.panel == nil)
navAgain.study.mask(true, at: lastWord)
navAgain.panel = .search
navAgain.open(71, at: nuh11)
precondition(navAgain.locator == nil)
let nuhPage = navAgain.corpus.mushaf.pages[570]
precondition(navAgain.study.concealed(on: nuhPage).count == nuhPage.count)
navAgain.disclose(.word)
precondition(navAgain.study.concealed(on: nuhPage).count == nuhPage.count - 1)
navAgain.disclose(.verse)
precondition(navAgain.study.prompt?.verse == 12 && navAgain.study.concealed(on: nuhPage).count == nuhPage.count - 4)
navAgain.study.mask(false, at: nuh11)
precondition(navAgain.recent.filter { $0.chapter == 71 }.count == 1)
do {
    let masad = Position(chapter: 111, verse: 3, index: 3)
    let page = atlas.pages[602]
    let book = try corpus.read(111)
    let mask = Study(defaults: pref2, corpus: corpus)
    mask.mask(true, at: masad)
    precondition(mask.prompt == Position(chapter:111,verse:3,index:0))
    precondition(mask.concealed(on: page).count == page.count)
    mask.reveal(.word, in: book)
    let first = Position(chapter: 111, verse: 3, index: 0)
    precondition(mask.concealed(on: page) == Set(page.map(\.position).filter { $0.order > first.order }))
    mask.reveal(.verse, in: book)
    mask.reveal(.verse, in: book)
    precondition(mask.prompt == Position(chapter: 111, verse: 5, index: 0))
    precondition(mask.concealed(on: page) == Set(page.map(\.position).filter { $0.chapter == 111 && $0.verse == 5 }))
    precondition(!mask.known(111, 3) && !mask.known(111, 4))
}
for n in 1...60 {
    let p = corpus.partitions.startOfHizb(n)!
    precondition(corpus.mushaf.page(of: p) != nil)
    let pair = corpus.partitions.numbers(at: p)
    precondition(pair.hizb == n && pair.juz == (n + 1) / 2)
}
for n in 1...12 { navAgain.open(n) }
precondition(navAgain.recent.map(\.chapter) == [12,11,10,9,8,7,6,5])
print("OK — Nuh, page 571, recherche, reprise au mot près et accès aux 60 hizb.")

let paletteData = try Data(contentsOf: URL(fileURLWithPath: "Outils/tajwid-couleurs.json"))
let referenceColors = try JSONDecoder().decode([String: [String: String]].self, from: paletteData)
precondition(referenceColors.count == 8 && Set(Highlight.allCases.map { $0.colors.key }) == Set(referenceColors.keys))
for h in Highlight.allCases {
    let c = h.colors
    precondition(referenceColors[c.key]?["clair"] == String(format: "#%06X", c.day))
    precondition(referenceColors[c.key]?["sombre"] == String(format: "#%06X", c.night))
}
precondition(Set(Rule.allCases.map(\.highlight)) == Set(Highlight.allCases).subtracting([.heavy]))
precondition(Rule.madda_obligatory_mottasel.highlight == .obligatory)
precondition(Rule.madda_obligatory_monfasel.highlight == .obligatory)
precondition(Rule.madda_necessary.highlight == .necessary)
print("OK — 8 teintes de tajwid de jour et de nuit, 18 règles pour le mot agrandi.")

let practiceID = UUID().uuidString
let pref3 = UserDefaults(suiteName: practiceID)!
defer { pref3.removePersistentDomain(forName: practiceID) }
let coach = try Reader(corpus: corpus, defaults: pref3)
coach.open(71, at: nuh11)
let track = coach.study
let logbook = track.reviews
func token(_ i: Int) -> Position { Position(chapter: 71, verse: 11, index: i) }
track.maskFromWord(token(2))
precondition(track.prompt == token(2) && !track.concealed(on: nuhPage).contains(token(1)))
track.mask(true, at: nuh11)
track.reveal(.word, in: nuh)
track.begin(at: nuh11)
precondition(track.prompt == token(1) && track.revealed == [nuh11])
for i in [0,1,0,2,3] { track.follow(token(i), spanStart: token(i), in: nuh) }
precondition(!track.known(71,11) && track.totals.completed == 0)
track.finishSession()
track.mask(true, at: nuh11)
track.reveal(.word, in: nuh)
track.begin(at: nuh11)
track.follow(start112, spanStart: start112, in: try corpus.read(112))
precondition(!track.revealed.contains(nuh11) && track.prompt?.chapter == 112)
track.finishSession()
track.begin(at: nuh11, exam: true)
track.reveal(.word, in: nuh)
track.reveal(.verse, in: nuh)
precondition(track.revealed.isEmpty)
track.check(id: "old", state: "confirmed", at: nuh11, kind: .wrong)
track.check(id: "old", state: "uncertain", at: nuh11, kind: .wrong)
track.check(id: "exam", state: "confirmed", at: token(2), kind: .omitted)
precondition(track.latest == nil && track.flagged.isEmpty)
for i in [0,1,1,2,3] { track.follow(token(i), spanStart: token(i), in: nuh) }
precondition(track.known(71,11) && track.totals.completed == 1 && track.revealed.count == 4)
precondition(track.finishSession() && logbook.last?.exam == true && logbook.last?.errors.count == 1)
precondition(logbook.last?.grades[nuh11.key] == .again)
logbook.adjust(nuh11.key,.easy)
precondition(logbook.cards[nuh11.key]?.reps == 1 && logbook.last?.grades[nuh11.key] == .easy)
let reload = try Reader(corpus: corpus, defaults: pref3)
precondition(reload.study.reviews.cards[nuh11.key] == logbook.cards[nuh11.key])
precondition(reload.reviewGroups(express: false).isEmpty)
precondition(reload.reviewGroups(express: true).first?.first == nuh11)
let beforePractice = logbook.difficulties()[token(2)]!
for _ in 1...13 {
    track.begin(at: nuh11)
    track.follow(token(3), spanStart: nuh11, in: nuh)
    track.finishSession()
}
precondition(logbook.samples(token(2)).count == 12 && (logbook.difficulties()[token(2)] ?? 0) < beforePractice)
precondition(track.history.count == 1 && logbook.difficulties().isEmpty)
track.setKnown(nuh.chapter, true)
let dueGroup = coach.reviewGroups(express: false).first!
precondition(dueGroup.first.verse == 1 && dueGroup.last.verse == 5)
precondition(coach.boundary(.page)?.last.verse == 28 && coach.boundary(.verse)?.last == token(3))
coach.open(112, at: start112)
precondition(coach.boundary(.page)?.last.chapter == 114 && coach.boundary(.hizb)?.last.key == 114006)
precondition(coach.boundary(.chapter)?.last.key == 112004)
print("OK — reprise, tentative unique, examen silencieux, bilan, FSRS, correction de note, 12 séances et quatre limites.")

// Une date est modifiable sans nouvelle tentative. Un faux positif retire aussi la difficulté.
track.mask(true, at: nuh11)
track.begin(at: nuh11)
track.reveal(.word, in: nuh)
track.follow(token(3), spanStart: nuh11, in: nuh)
track.finishSession()
precondition(logbook.last?.grades[nuh11.key] == .again && logbook.last?.hints[nuh11] == 2)
track.mask(true, at: nuh11)
track.begin(at: nuh11)
track.check(id: "mistake", state: "confirmed", at: token(1), kind: .wrong)
track.follow(token(3), spanStart: nuh11, in: nuh)
track.finishSession()
let reps = logbook.cards[nuh11.key]?.reps
track.remove(track.history[0].id)
precondition(logbook.last?.errors.isEmpty == true && logbook.last?.grades[nuh11.key] == .good)
precondition(logbook.cards[nuh11.key]?.reps == reps && logbook.difficulties()[token(1)] == nil)
track.begin(at: nuh11, exam: true)
track.follow(token(2), spanStart: token(2), in: nuh)
precondition(track.concealed(on: nuhPage).contains(token(1)))
track.follow(token(3), spanStart: token(3), in: nuh)
track.finishSession()
precondition(logbook.last?.grades.isEmpty == true)
track.feedback = .silent
track.mask(true, at: nuh11)
track.begin(at: nuh11)
track.check(id: "v", state: "confirmed", at: token(1), kind: .vowel)
track.follow(token(3), spanStart: nuh11, in: nuh)
precondition(track.flagged.isEmpty && track.latest == nil)
track.finishSession()
precondition(logbook.last?.errors.count == 1 && logbook.last?.grades[nuh11.key] == .good)
track.mask(false, at: nuh11)
track.begin(at: nuh11)
track.follow(token(3), spanStart: nuh11, in: nuh)
track.finishSession()
precondition(logbook.last?.grades.isEmpty == true)
for i in 1...60 {
    let source = corpus.partitions.startOfHizb(i)!
    let range = coach.boundary(.hizb, at: source)!
    precondition(range.first == source && range.contains(source))
    precondition(corpus.partitions.numbers(at: range.last).hizb == i)
}
print("OK — indices, retrait d’une erreur, omissions en examen, mode bilan, voyelles, lecture visible et limites des 60 hizb.")

do {
    let name = "Lafzya-Reading-\(UUID().uuidString)"
    let db = UserDefaults(suiteName: name)!
    defer { db.removePersistentDomain(forName: name) }
    let r = try Reader(corpus: corpus, defaults: db)
    let last = Position(chapter: 73, verse: 2, index: 3)
    r.open(73, at: last)
    precondition(r.page == 574 && r.pageVerses.count == 19)
    let page = r.corpus.mushaf.pages[r.page - 1]
    let words = page.filter { $0.position.key == last.key }
    let bands = WordRegion.verseBands(for: last, on: 574, regions: page, hidden: [])
    precondition(bands.count == 1 && words.allSatisfy { bands[0].intersects($0.rect(page: 574)) })
    let partial = WordRegion.verseBands(for: last, on: 574, regions: page, hidden: [words[1].position])
    precondition(partial.count == 2 && !partial.contains { $0.intersects(words[1].rect(page: 574)) })
    let log = r.readLog
    let voice = r.study
    let first = words[0].position
    r.choose(first)
    for _ in 1...3 { r.step(1) }
    r.toggleMask()
    r.disclose(.verse)
    r.toggleMask()
    r.open(111)
    precondition(Set(r.pageVerses.map(\.chapter)) == [109, 110, 111])
    r.open(73, at: last)
    voice.follow(last, spanStart: first, in: r.reading) // aucun micro actif
    log.resume(at: 0)
    log.tick(at: 80)
    precondition(log.seconds == 60)
    log.interact(at: 100)
    log.pause(at: 105)
    log.tick(at: 200)
    let restored = ReadingLog(defaults: db)
    precondition(restored.seconds == 65 && restored.todaySeconds == 65 && restored.sessionSeconds == 0)
    precondition(ReadingLog.elapsed(65) == "01:05" && ReadingLog.elapsed(3723) == "1:02:03")
    precondition(voice.totals.completed == 0 && voice.totals.letters == 0 && voice.totals.unique.isEmpty)

    voice.begin(at: first)
    voice.follow(last, spanStart: words[1].position, in: r.reading)
    precondition(voice.totals.completed == 0 && voice.totals.letters == 0)
    voice.finishSession()
    voice.begin(at: first)
    voice.follow(words[1].position, spanStart: first, in: r.reading)
    voice.follow(last, spanStart: first, in: r.reading)
    voice.follow(last, spanStart: first, in: r.reading)
    precondition(voice.totals.completed == 1 && voice.totals.letters == 14 && voice.memorized.isEmpty)
    voice.finishSession()
    voice.begin(at: first, exam: true)
    voice.follow(last, spanStart: first, in: r.reading)
    voice.finishSession()
    precondition(voice.totals.unique == [last.key] && voice.memorized.contains(last.key))
    let previous = try Reader(corpus: corpus, defaults: db)
    let stats = previous.study.totals
    precondition(stats.completed == 2 && stats.letters == 28 && stats.unique.count == 1)
    precondition(stats.today.completed == 2 && stats.today.letters == 28)
    precondition(stats.daily(at: Date().addingTimeInterval(172800)).completed == 0)

    // Données 0.1.3 avec une coche manuelle distincte du seul verset suivi au micro.
    db.set(Data(#"{"73002":{"letters":14,"date":0}}"#.utf8), forKey: "reading.entries")
    db.set(Data(#"{"completed":2,"unique":[73001],"seconds":5}"#.utf8), forKey: "study.totals")
    let migrated = try Reader(corpus: corpus, defaults: db)
    let old = migrated.study.totals
    precondition(old.unique == [73001] && old.letters == 11 && old.completed == 2 && old.seconds == 5)
    precondition(old.today.completed == 0 && old.today.letters == 0 && migrated.readLog.seconds == 65)
    migrated.study.begin(at: first)
    migrated.study.follow(last, spanStart: first, in: r.reading)
    migrated.study.finishSession()
    let afterUpgrade = try Reader(corpus: corpus, defaults: db)
    precondition(afterUpgrade.study.totals.letters == 25 && afterUpgrade.study.totals.today.letters == 14)
    precondition(afterUpgrade.study.totals.unique.count == 2 && afterUpgrade.study.totals.completed == 3)
}
print("OK — validation vocale uniquement, temps sans micro, répétitions, examen et migration du journal.")

do {
    let name = "Lafzya-Learning-\(UUID().uuidString)"
    let db = UserDefaults(suiteName:name)!
    defer { db.removePersistentDomain(forName:name) }
    let r = try Reader(corpus:corpus,defaults:db)
    let learning = r.learning
    let at = Position.first(71012)
    let fork = Position.occurrence(11052010)
    precondition(learning.alternatives(at).contains(fork))
    learning.addMatch(at, heard:at)
    precondition(learning.confusions.isEmpty)
    learning.addMatch(at, heard:fork)
    precondition(learning.confusions.count == 1)
    let links = r.pageLinks
    precondition(links.count == 554 && links.contains { $0.first.key == 71010 && $0.last.key == 71011 })
    r.setEdition(.madani1405)
    precondition(r.pageLinks.count == 548)
    r.open(71,at:at)
    r.study.setKnown(r.reading.chapter,true,verse:12)
    let surprise = r.surprise()
    precondition(surprise.count == 1 && surprise[0].cue > 0)
    r.launch(surprise[0])
    r.study.begin(at:at)
    r.study.giveCue(surprise[0], in:r.reading)
    precondition(r.study.revealed.count == surprise[0].cue && r.study.totals.completed == 0)
    r.study.finishSession()
    let words = r.vocabulary(for:[71012])
    learning.encounter(words)
    let three = learning.dailyWords(priority:words,fallback:[])
    precondition(three.count == 3 && three == learning.dailyWords(priority:[],fallback:[]))
    let now = Date()
    learning.grade(at,.good,now:now)
    precondition(learning.nextDate(at) != nil)
    learning.markDay(now)
    learning.markDay(Calendar.current.date(byAdding:.day,value:-1,to:now)!)
    let resumed = try Reader(corpus:corpus,defaults:db)
    precondition(resumed.learning.streak(now) == 2 && resumed.learning.nextDate(at) != nil)
    precondition(resumed.study.totals.completed == 0)
    var clock = RecitationClock()
    clock.heard(at:7)
    precondition(!clock.expired(at:36.99) && clock.expired(at:37))
    let plan = ListeningPlan(chapter:71,first:2,last:3,loops:3,reciter:"ali-hudhaifi")
    let times = try JSONDecoder().decode(Timings.self,from:Data(#"{"data":{"surah":71,"ayahs":[[0,0,1],[1,1,100],[2,110,200],[3,210,300]]}}"#.utf8))
    let selected = try times.selected(for:plan)
    precondition(selected.count == 2 && selected.first?[1] == 110 && selected.last?[2] == 300)
    let repeatPlan = ListeningPlan(chapter:37,first:151,last:151,loops:1,reciter:"mahmoud-husary")
    let repeated = Timings(data:.init(surah:37,ayahs:[[151,1706690,1717226],[151,1719657,1724706]]))
    let complete = try repeated.selected(for:repeatPlan)
    precondition(complete == [[151,1706690,1724706]])
    let reversed = Timings(data:.init(surah:37,ayahs:[[151,1719657,1724706],[151,1706690,1717226]]))
    precondition((try? reversed.selected(for:repeatPlan)) == nil)
    let broken = Timings(data:.init(surah:71,ayahs:[[2,1,100]]))
    precondition((try? broken.selected(for:plan)) == nil)
}
print("OK — exercices, enchaînements, confusions, vocabulaire, calendrier, arrêt du micro et minutages.")

do {
    let name = "LafzyaTraduction-\(UUID().uuidString)"
    let db = UserDefaults(suiteName:name)!
    defer { db.removePersistentDomain(forName:name) }
    let book = try Reader(corpus:corpus,defaults:db)
    precondition(book.adjacentVerse(-1) == nil)
    precondition(book.focusedWord(following:false) == nil)
    // Un premier mot choisi volontairement doit rester sélectionnable.
    book.select(.start, focusWord:true)
    precondition(book.focusedWord(following:false) == .start)
    book.stepTranslation(1)
    precondition(book.position == .first(1002))
    precondition(book.focusedWord(following:false) == nil)
    precondition(book.focusedWord(following:true) == .first(1002))
    precondition(book.focusedWord(following:false) == nil)
    book.stepTranslation(-1)
    precondition(book.position == .start && book.focusedWord(following:false) == nil)
    let selected = Position(chapter:111,verse:3,index:3)
    book.select(selected, focusWord:true)
    precondition(book.focusedWord(following:false) == selected)
    book.stepTranslation(1)
    precondition(book.position == .first(111004) && book.focusedWord(following:false) == nil)
    book.stepTranslation(-1)
    precondition(book.position == .first(111003) && book.focusedWord(following:false) == nil)
    book.select(selected, focusWord:true)
    book.clearWordSelection()
    precondition(book.position == selected && book.focusedWord(following:false) == nil)
    book.open(1,fromEnd:true,focusWord:true)
    book.stepTranslation(1)
    precondition(book.position == .first(2001) && book.focusedWord(following:false) == nil)
    book.select(book.position, focusWord:true)
    book.panel = .tafsir
    book.selectInPanel(book.adjacentVerse(-1)!)
    precondition(book.panel == .tafsir && book.position == .first(1007))
    let copy = try Reader(corpus:corpus,defaults:db)
    precondition(book.focusedWord(following:false) == nil)
    precondition(copy.position == .first(1007) && copy.focusedWord(following:false) == nil)
    print("OK — lecture sans mot actif, sélection explicite, suivi vocal et changement de sourate.")
    book.open(114,fromEnd:true)
    precondition(book.adjacentVerse(1) == nil && book.study.totals.completed == 0)
    do {
        let c = book.course
        var plan = Curriculum()
        plan.weekdays = Set(1...7)
        plan.unit = .verses
        plan.amount = 2
        plan.period = .days
        plan.interval = 2
        let now = Date()
        let known = Set([1001,1002,1003,1004])
        c.configure(plan,corpus:corpus,known:known,weak:[1004],now:now)
        precondition(c.lesson == [114001,114002] && c.revision.first == 1004)
        let first = Set(c.revision)
        first.forEach(c.credit)
        c.refresh(known:known,weak:[],now:Calendar.current.date(byAdding:.day,value:1,to:now)!)
        precondition(first.isDisjoint(with:c.revision) && first.union(c.revision) == known)
        plan.reversed = false
        precondition(plan.target(corpus).first == 78001)
        plan.scope = .tabarak
        precondition(plan.target(corpus).first == 67001)
        plan.scope = .passage
        plan.chapter = 103; plan.from = 1; plan.through = 3
        plan.unit = .lines; plan.amount = 1
        precondition(!c.batch(plan.target(corpus),plan:plan).isEmpty)
        let asr = try corpus.read(103)
        let last = Position.first(103001), next = Position.first(103003)
        var order = PassageOrder()
        precondition(order.inspect(last:nil,next:last,start:nil,book:asr) == .accept)
        precondition(order.inspect(last:last,next:next,start:nil,book:asr) == .wait)
        precondition(order.inspect(last:last,next:next,start:nil,book:asr) == .skip([2]))
        let remote = Position.first(2002)
        precondition(order.inspect(last:last,next:remote,start:nil,book:asr) == .wait)
        if case .foreign(let expected) = order.inspect(last:last,next:remote,start:nil,book:asr) {
            precondition(expected.chapter == 103)
        } else { preconditionFailure("Saut de sourate") }
        precondition(order.inspect(last:asr.last,next:.first(104001),start:nil,book:asr) == .accept)
        // Se tromper au milieu d’un verset : le moteur part ailleurs, puis reprend plus loin.
        let cow = try corpus.read(2)
        func at(_ v: Int, _ i: Int) -> Position { Position(chapter:2,verse:v,index:i) }
        var missed = MissedWords()
        precondition(missed.hear(at(6,4),from:at(6,0),after:nil,in:cow).isEmpty)
        // 2:6, mots 6 à 8 remplacés. Rien n’est dit tant que la suite n’a pas confirmé.
        precondition(missed.hear(at(6,8),from:at(6,8),after:at(6,4),in:cow).isEmpty)
        precondition(missed.hear(at(6,9),from:at(6,8),after:at(6,8),in:cow) == [at(6,5),at(6,6),at(6,7)])
        precondition(missed.hear(at(6,10),from:at(6,8),after:at(6,9),in:cow).isEmpty)
        // La fenêtre du moteur contient les mots : ils ont été dits.
        precondition(missed.hear(at(7,3),from:at(7,0),after:at(6,10),in:cow).isEmpty)
        precondition(missed.hear(at(7,4),from:at(7,0),after:at(7,3),in:cow).isEmpty)
        // Revenir aussitôt dire les mots oubliés les efface.
        precondition(missed.hear(at(7,8),from:at(7,8),after:at(7,4),in:cow).isEmpty)
        precondition(missed.hear(at(7,7),from:at(7,5),after:at(7,8),in:cow).isEmpty)
        precondition(missed.hear(at(7,9),from:at(7,8),after:at(7,7),in:cow).isEmpty)
        // Après une pause, les mots passés ne comptent pas.
        missed.rest()
        precondition(missed.hear(at(8,6),from:at(8,6),after:at(7,9),in:cow).isEmpty)
        precondition(missed.hear(at(8,7),from:at(8,6),after:at(8,6),in:cow).isEmpty)
        // La pause finie, un oubli compte de nouveau.
        precondition(missed.hear(at(8,9),from:at(8,9),after:at(8,7),in:cow).isEmpty)
        precondition(missed.hear(at(8,10),from:at(8,9),after:at(8,9),in:cow) == [at(8,8)])
        // La fenêtre du moteur recouvre souvent les mots d’avant.
        var loose = MissedWords()
        precondition(loose.hear(at(6,7),from:at(6,2),after:at(6,4),in:cow).isEmpty)
        precondition(loose.hear(at(6,8),from:at(6,2),after:at(6,7),in:cow).isEmpty)
        // Un recul ne confirme rien : la récitation n’a pas encore continué.
        precondition(loose.hear(at(7,4),from:at(7,4),after:at(7,1),in:cow).isEmpty)
        precondition(loose.hear(at(7,0),from:at(7,0),after:at(7,4),in:cow).isEmpty)
        precondition(loose.hear(at(7,5),from:at(7,1),after:at(7,0),in:cow).isEmpty)
        // Un oubli juste avant le dernier mot récité compte aussi.
        var tail = MissedWords()
        precondition(tail.finish().isEmpty)
        precondition(tail.hear(at(6,10),from:at(6,10),after:at(6,7),in:cow).isEmpty)
        precondition(tail.finish() == [at(6,8),at(6,9)] && tail.finish().isEmpty)
        // Passer à la sourate suivante, plus courte, rend les mots en attente.
        let imran = try corpus.read(3)
        var turn = MissedWords()
        precondition(turn.hear(at(286,8),from:at(286,8),after:at(286,5),in:cow).isEmpty)
        precondition(turn.hear(Position(chapter:3,verse:1,index:0),from:nil,after:at(286,8),in:imran) == [at(286,6),at(286,7)])
        precondition(turn.finish().isEmpty)
        // Revenir à une sourate d’avant ne confirme rien.
        var back = MissedWords()
        precondition(back.hear(Position(chapter:3,verse:2,index:4),from:nil,after:Position(chapter:3,verse:2,index:1),in:imran).isEmpty)
        precondition(back.hear(at(6,0),from:nil,after:Position(chapter:3,verse:2,index:4),in:cow).isEmpty && back.finish().isEmpty)
        // Un saut trop long n’accuse personne.
        precondition(missed.hear(at(20,0),from:at(20,0),after:at(8,7),in:cow).isEmpty)
        precondition(missed.hear(at(20,1),from:at(20,0),after:at(20,0),in:cow).isEmpty)
        precondition(HeardSlip.counts(.wrong,confidence:0.9,at:at(6,5),last:at(6,4)))
        precondition(HeardSlip.counts(.omitted,confidence:0.55,at:at(7,0),last:at(6,4)))
        precondition(!HeardSlip.counts(.wrong,confidence:0.5,at:at(6,5),last:at(6,4)))
        precondition(!HeardSlip.counts(.added,confidence:0.9,at:at(6,5),last:at(6,4)))
        precondition(!HeardSlip.counts(.vowel,confidence:0.9,at:at(6,5),last:at(6,4)))
        precondition(!HeardSlip.counts(.wrong,confidence:0.9,at:at(8,0),last:at(6,4)))
        precondition(!HeardSlip.counts(.wrong,confidence:0.9,at:at(6,5),last:nil))
        precondition(!HeardSlip.counts(.wrong,confidence:0.9,at:at(6,5),last:Position(chapter:3,verse:6,index:0)))
        // Un passage sauté en plein verset ne rougit pas les mots déjà récités.
        var part = ErrorMarks([ReviewItem(id:"part",position:at(6,5),kind:.skipped,date:Date(),manual:false)])
        precondition(part.ink(at:at(6,4)) == nil && part.ink(at:at(6,5)) == .current && part.ink(at:at(6,10)) == .current && part.ink(at:at(7,5)) == nil)
        part.insert(ReviewItem(id:"tot",position:at(6,2),kind:.skipped,date:Date(),manual:false),recent:true)
        part.insert(ReviewItem(id:"tard",position:at(6,8),kind:.skipped,date:Date(),manual:false),recent:true)
        precondition(part.ink(at:at(6,2)) == .current && part.ink(at:at(6,1)) == nil)
        let study = book.study
        study.checks = true
        study.feedback = .visual
        let otherWord = Position(chapter:103, verse:3, index:1)
        var ink = ErrorMarks()
        ink.insert(ReviewItem(id:"old",position:next,kind:.skipped,date:Date(),manual:false),recent:false)
        precondition(ink.ink(at:otherWord) == .previous && ink.ink(at:last) == nil)
        ink.insert(ReviewItem(id:"new",position:next,kind:.wrong,date:Date(),manual:false),recent:true)
        precondition(ink.ink(at:next) == .current && ink.ink(at:otherWord) == .previous)
        ink.insert(ReviewItem(id:"foreign",position:next,kind:.foreign,date:Date(),manual:false),recent:true)
        precondition(ink.ink(at:otherWord) == .current)
        study.begin(at:next,temporary:true)
        study.check(id:"skipped",state:"confirmed",at:next,kind:.skipped)
        precondition(study.errorMarks(show:true).ink(at:otherWord) == .current)
        precondition(study.errorMarks(show:false).ink(at:next) == nil)
        study.finishSession()
        precondition(study.errorMarks(show:true).ink(at:otherWord) == nil)
        // Laissés de côté : ni un mot déjà dit, ni un mot dévoilé, ni un mot déjà en rouge.
        study.mask(true,at:next)
        study.begin(at:next,temporary:true)
        study.follow(next,spanStart:next,in:asr)
        study.reveal(.word,in:asr)
        let shown = Position(chapter:103,verse:3,index:next.index+1), wrong = Position(chapter:103,verse:3,index:next.index+2)
        let left = Position(chapter:103,verse:3,index:next.index+3)
        study.check(id:"wrong",state:"confirmed",at:wrong,kind:.wrong)
        precondition(study.peeked.contains(shown))
        precondition(study.overlooked([next,shown,wrong,left]) == [left])
        study.finishSession()
        study.mask(false,at:next)
        study.begin(at:last)
        study.check(id:"red",state:"confirmed",at:last,kind:.wrong)
        study.follow(last,spanStart:last,in:asr)
        study.finishSession()
        precondition(study.errorMarks(show:true).red.contains(last) && study.errorMarks(show:false) == ErrorMarks())
        study.begin(at:last)
        precondition(study.errorMarks(show:true).yellow.contains(last))
        study.follow(last,spanStart:last,in:asr)
        study.finishSession()
        precondition(!study.errorMarks(show:true).yellow.contains(last) && study.history.contains { $0.position == last })
        var config = QuizConfig()
        config.chapters = [103]
        let quiz = book.quiz
        let list = config.questions(.chapters,reader:book)
        precondition(!list.isEmpty && Set(list.map(\.id)).count == list.count)
        precondition(list.allSatisfy { !$0.expected.isEmpty && $0.drill.exam && $0.words.allSatisfy { $0.chapter == 103 } })
        quiz.prepare(list)
        quiz.spoken = Set(list[0].expected)
        quiz.finishRound(passed:false)
        precondition(quiz.results.first?.success == true)
        quiz.prepare([list[0]])
        quiz.finishRound(passed:true)
        precondition(quiz.results.first?.success == false)
        for (i,g) in Grade.allCases.enumerated() {
            let ref = [3.8275626e-5,0.5974598,4.7777247,53.869392][i]
            precondition(abs(WordSchedule.initial(g).interval - ref) < 0.003)
        }
        let words = book.learning
        words.limit = 2
        let positions = words.balanced(words.deck(in:corpus.mushaf,keys:Set(plan.target(corpus))),freshOnly:true)
        precondition(positions.count == 2)
        words.beginCards(positions)
        let card = positions[0]
        words.grade(card,.again,now:now)
        precondition(words.nextDate(card) == now.addingTimeInterval(60) && words.session.last == card)
        words.undo()
        precondition(words.nextDate(card) == nil && words.session.first == card)
        let before = study.totals.completed, alerts = study.history.count, learned = study.memorized
        study.begin(at:last,exam:true,temporary:true)
        study.check(id:"private",state:"confirmed",at:last,kind:.wrong)
        for i in asr.verse(1).words.indices {
            study.follow(Position(chapter:103,verse:1,index:i),spanStart:nil,in:asr,timeMs:2000)
        }
        precondition(study.sessionErrors.count == 1 && study.errorMarks(show:true) == ErrorMarks())
        precondition(!study.finishSession() && before == study.totals.completed)
        precondition(study.history.count == alerts && study.memorized == learned)
        words.beginCards([card],deck:[card])
        precondition(words.phase(card) == .fresh)
        words.grade(card,.again)
        precondition(words.phase(card) == .learning && words.phase(card,now:Date().addingTimeInterval(61)) == .review)
        words.undo()
        config.wholeVerse = true
        config.lines = 1
        config.duration = .time
        let simulated = config.questions(.chapters,reader:book)
        precondition(simulated.allSatisfy { q in
            let last = q.words.last!
            return last.index == asr.verse(last.verse).words.count - 1
        })
        let opening = try corpus.read(1)
        let page = corpus.mushaf.pages[0].map(\.position).filter { $0.verse > 0 }
        let firstWord = page.first!
        study.begin(at:firstWord,temporary:true)
        precondition(study.sessionMetrics(in:corpus.mushaf) == nil && study.visibleSessionErrors == 0)
        for p in page + page { study.follow(p,spanStart:nil,in:opening) }
        precondition(study.sessionMetrics(in:corpus.mushaf)?.percent == 100)
        study.check(id:"miss",state:"confirmed",at:firstWord,kind:.omitted)
        precondition(study.visibleSessionErrors == 1 && study.sessionMetrics(in:corpus.mushaf)?.errorsPerPage == 1)
        study.check(id:"miss",state:"resolved",at:firstWord,kind:.omitted)
        precondition(study.visibleSessionErrors == 0 && study.sessionMetrics(in:corpus.mushaf)?.percent == 100)
        study.begin(at:firstWord,exam:true,temporary:true)
        precondition(study.visibleSessionErrors == nil && study.sessionMetrics(in:corpus.mushaf) == nil)
        study.finishSession()
        precondition(study.visibleSessionErrors == nil)
        precondition(Curriculum.Unit.verses.presets.first == 1 && Curriculum.Unit.lines.label(1) == "ligne")
        precondition(config.lineTitle == "1 ligne")
        let deck = words.deck(in:corpus.mushaf,keys:[103001,103002,103003])
        precondition(Set(deck.map(words.term)) == Set(book.vocabulary(for:[103001,103002,103003]).map(words.term)))
        precondition(words.dailyDeck(deck+deck,fallback:[]).count == deck.count)
        let one = [deck[0]]
        words.beginCards(one,deck:one)
        precondition(words.counts(one).fresh == 1)
        let instant = Date()
        words.grade(one[0],.again,now:instant)
        precondition(words.counts(one,now:instant).learning == 1)
        precondition(words.counts(one,now:instant.addingTimeInterval(61)).review == 1)
        precondition(words.forecast(now:instant).reduce(0,+) >= 1 && words.studiedToday > 0)
        words.undo()
        precondition(words.counts(one).fresh == 1)
        print("OK — paquets sans doublons, échéances et annulation.")
        print("OK — précision, omissions, nouvelle séance et confidentialité du test.")
        print("OK — test temporaire, fin de verset et classement des cartes.")
        print("OK — cycle, ordre, erreurs persistantes, manches, FSRS 7 et annulation.")
    }
    let fr = TafsirRequest(chapter:71,verse:11,edition:.french)
    let entry = try fr.decode(Data(#"{"surah":71,"passages":[{"from":1,"to":4,"html":"Premier"},{"from":10,"to":12,"html":"<p>l&#x27;exemple</p><p><i>test</i></p>"}]}"#.utf8))
    precondition(entry.first == 10 && entry.last == 12 && entry.text == "l'exemple\n\ntest")
    let ar = TafsirRequest(chapter:71,verse:11,edition:.saadi)
    let json = Data(#"{"tafsir":{"resource_id":91,"verses":{"71:11":{"id":5430}},"text":"<span>نص</span>"}}"#.utf8)
    let text = try ar.decode(json)
    precondition(text.text == "نص")
    precondition((try? TafsirRequest(chapter:71,verse:11,edition:.kathir).decode(json)) == nil)
    precondition((try? TafsirRequest(chapter:71,verse:12,edition:.saadi).decode(json)) == nil)
    precondition((try? fr.decode(Data(#"{"surah":70,"passages":[{"from":11,"to":11,"html":"test"}]}"#.utf8))) == nil)
}
print("OK — navigation par verset, persistance, changement de sourate et tafsir français et arabe.")

do {
    let source = URL(fileURLWithPath:"Lafzya/Corpus/saadi-fr.json")
    let sections = try JSONDecoder().decode([TafsirRequest.KutubSection].self,from:Data(contentsOf:source))
    let fixture = Data(#"<div class="book-translation-markdown prose" data-v-test><p>Un &amp; deux</p><p>Trois</p></div><div>Menu</div>"#.utf8)
    let parsed = try TafsirRequest.kutubText(fixture)
    precondition(parsed == "Un & deux\n\nTrois")
    precondition((try? TafsirRequest.kutubText(Data("<p>Menu</p>".utf8))) == nil)
    precondition(sections.first(where: { $0.covers(71,11) })?.page == 2023)
    precondition(sections.first(where: { $0.covers(111,3) })?.page == 2136)
    var words = 0
    // Mots placés à côté de leur traduction avant l’alignement par racines.
    var known = ["5:70:5":"d’Israël", "5:70:8":"des Messagers", "6:46:7":"et votre vue", "12:12:1":"Envoie-le",
                 "12:12:8":"veillerons", "17:94:8":"le guide", "17:94:12":"envoie-t-Il", "25:69:1":"sera doublé",
                 "29:41:1":"ressemblent", "36:74:6":"l’espoir", "45:22:6":"soit rétribuée", "47:7:7":"Il vous fera triompher",
                 "86:4:6":"un gardien",
                 // Mots confirmés par la glose, que l’alignement par racines ne doit pas raccourcir ni déplacer.
                 "2:1:1":"Alif, Lām, Mîm", "2:115:2":"l’Est", "2:282:59":"deux hommes", "2:282:61":"et deux femmes",
                 "4:139:13":"Allah", "8:63:11":"tu n’aurais pu unir", "15:73:3":"au lever du soleil",
                 "30:38:4":"son dû", "50:17:8":"assis"]
    for chapter in corpus.chapters {
        let reading = try corpus.read(chapter.id)
        let pages = sections.filter { $0.chapter == chapter.id }
        for verse in reading.verses {
            if verse.id > 0 {
                precondition(pages.filter { $0.covers(chapter.id,verse.id) }.count == 1)
                words += verse.words.count
            }
            for i in verse.words.indices {
                let p = Position(chapter:chapter.id,verse:verse.id,index:i)
                let span = corpus.frenchRange(at:p,in:verse)!
                let range = Range(span,in:verse.meaning)!
                let phrase = String(verse.meaning[range])
                precondition(!phrase.isEmpty && phrase == phrase.trimmingCharacters(in:.whitespacesAndNewlines), p.id)
                for (left,right) in [("(",")"),("[","]")] {
                    precondition(phrase.filter { String($0) == left }.count == phrase.filter { String($0) == right }.count, p.id)
                }
                if p.id == "87:6:1" { precondition(phrase == "Nous te ferons réciter (le Coran)") }
                if p.id == "87:6:2" { precondition(phrase == "de sorte que") }
                if p.id == "87:6:3" { precondition(phrase == "tu n’oublieras") }
                if p.id == "87:7:4" { precondition(phrase == "Allah") }
                if p.id == "2:20:18" { precondition(phrase == "l’ouïe") }
                if p.id == "2:217:14" { precondition(span.location == (verse.meaning as NSString).range(of:"Allah", options:.backwards).location) }
                if p.id == "2:217:24" { precondition(span.location == (verse.meaning as NSString).range(of:"Allah").location) }
                if p.id == "8:34:5" { precondition(phrase == "Allah") }
                if p.id == "81:29:6" { precondition(phrase == "Dieu") }
                if p.id == "30:2:1" { precondition(phrase == "ont été vaincus") }
                if p.id == "30:2:2" { precondition(phrase == "Les Romains") }
                if p.id == "48:24:19" { precondition(phrase == "voit parfaitement") }
                if p.id == "111:3:4" { precondition(phrase == "de flammes") }
                if p.id == "73:2:4" { precondition(phrase == "une petite partie") }
                if p.id == "1:6:2" { precondition(phrase == "chemin") }
                if p.id == "1:6:3" { precondition(phrase == "droit") }
                if p.verse == 0 && p.index == 0 { precondition(phrase == "Au nom") }
                if let expected = known.removeValue(forKey:p.id) { precondition(phrase == expected, "\(p.id) \(phrase)") }
            }
        }
    }
    precondition(words == 77432 && known.isEmpty)
}
print("OK — index As-Sa’di français, extraction et 77 432 plages du texte français.")

do {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
    defer { try? FileManager.default.removeItem(at:dir) }
    let file = dir.appendingPathComponent("071.json")
    let fixture = Data(#"{"surah":71,"intro":{"html":"<p>Introduction</p>"},"passages":[{"from":10,"to":12,"html":"<p>Passage</p>"}]}"#.utf8)
    try fixture.write(to:file)
    for n in 10...12 {
        let local = try TafsirRequest(chapter:71,verse:n,edition:.french).bundled(in:dir)
        precondition(local?.text == "Passage" && local?.introduction == "Introduction")
        precondition(local?.first == 10 && local?.last == 12)
    }
    let arabic = try TafsirRequest(chapter:71,verse:11,edition:.saadi).bundled(in:dir)
    precondition(arabic == nil)
    try Data("{}".utf8).write(to:file)
    precondition((try? TafsirRequest(chapter:71,verse:11,edition:.french).bundled(in:dir)) == nil)
}
print("OK — tafsir français local, introduction, plages de versets, séparation des éditions et fichier invalide.")

do {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
    defer { try? FileManager.default.removeItem(at:dir) }
    let file = dir.appendingPathComponent("071.deflate")
    // Même format que le paquet local, avec un texte de test.
    let sample = Data(base64Encoded:"bAAAAA3LQQrCQAxG4avIvx4aWwQhe08hLqYlbaXVlCQDQumBPIcXc1Zv870drsUGAWOO2JyJlhKlb55Ko1GvutClQ4IXyzP42iZs2T1P4uD7jpBP1Pn2Dvt95bTqkFepfjR9gdtzQmhtdzyOPw==")!
    try sample.write(to:file)
    let request = TafsirRequest(chapter:71,verse:11,edition:.saadiFrench)
    for n in 10...12 {
        let local = try TafsirRequest(chapter:71,verse:n,edition:.saadiFrench).bundled(in:dir)
        precondition(local?.text == "Entrée locale" && local?.first == 10 && local?.last == 12)
    }
    precondition((try? TafsirRequest(chapter:71,verse:13,edition:.saadiFrench).bundled(in:dir)) == nil)
    try sample.write(to:dir.appendingPathComponent("072.deflate"))
    precondition((try? TafsirRequest(chapter:72,verse:11,edition:.saadiFrench).bundled(in:dir)) == nil)
    for invalid in [Data(),Data(sample.prefix(12)),Data([255,255,255,255,0])] {
        try invalid.write(to:file)
        precondition((try? request.bundled(in:dir)) == nil)
    }
}
print("OK — As-Sa’di français hors connexion, décodage DEFLATE, bornes et données invalides.")

do {
    let json = #"{"french":{"71":[[10,13,17,[[0,3],[4,9,14,17],[4,9,14,17],[0,17]]]]}}"#
    let index = try JSONDecoder().decode(VerseIndex.self,from:Data(json.utf8))
    let item = Commentary(first:10,last:13,text:"Un. Deux. É🙂 fin.",introduction:nil)
    precondition(item.text.utf16.count == 18)
    // Une seule lettre de différence : le texte reste entier.
    precondition(index.extract(item,of:TafsirRequest(chapter:71,verse:10,edition:.french)) == nil)
    let exact = Commentary(first:10,last:13,text:"Un. Deux. É🙂 fin",introduction:nil)
    func own(_ v: Int, _ edition: TafsirEdition = .french) -> Commentary.Extract? {
        index.extract(exact,of:TafsirRequest(chapter:71,verse:v,edition:edition))
    }
    precondition(own(10) == .init(first:10,last:10,text:"Un."))
    precondition(own(11) == .init(first:11,last:12,text:"Deux.\n\nfin") && own(12) == own(11))
    precondition(own(13) == nil && own(14) == nil && own(10,.saadiFrench) == nil)
    // Une position tombée au milieu d’un caractère ne coupe rien.
    let broken = try JSONDecoder().decode(VerseIndex.self,from:Data(#"{"french":{"71":[[10,13,17,[[0,12],[4,9],[4,9],[0,17]]]]}}"#.utf8))
    precondition(broken.extract(exact,of:TafsirRequest(chapter:71,verse:10,edition:.french)) == nil)
}
print("OK — extrait du tafsir : positions, texte modifié et passage entier.")

for (edition, folder) in [(TafsirEdition.french,"TafsirFR"),(.saadiFrench,"SaadiFR")] {
    let directory = URL(fileURLWithPath:"Lafzya/Corpus/\(folder)",isDirectory:true)
    guard FileManager.default.fileExists(atPath:directory.path) else { continue }
    let index = try JSONDecoder().decode(VerseIndex.self,from:Data(contentsOf:URL(fileURLWithPath:"Lafzya/Corpus/tafsir-versets.json")))
    var alone = 0, grouped = 0
    for chapter in corpus.chapters {
        let rows = index.editions[edition.rawValue]?[String(chapter.id)] ?? []
        for row in rows {
            let item = try TafsirRequest(chapter:chapter.id,verse:row.first,edition:edition).bundled(in:directory)!
            precondition(item.first == row.first && item.last == row.last && item.text.utf16.count == row.size, "\(chapter.id):\(row.first)")
            for v in row.first...row.last {
                grouped += 1
                guard let own = index.extract(item,of:TafsirRequest(chapter:chapter.id,verse:v,edition:edition)) else {
                    precondition(row.spans[v-row.first] == [0,row.size]); continue
                }
                precondition((own.first...own.last).contains(v) && own.first >= row.first && own.last <= row.last)
                for part in own.text.components(separatedBy:"\n\n") { precondition(item.text.contains(part)) }
                if own.first == own.last { alone += 1 }
            }
        }
    }
    precondition(alone * 5 > grouped * 2)
    print("OK — \(edition.title) : \(alone) versets sur \(grouped) ont leur propre explication dans un groupe.")
}

for (edition, folder) in [(TafsirEdition.french,"TafsirFR"),(.saadiFrench,"SaadiFR")] {
    let directory = URL(fileURLWithPath:"Lafzya/Corpus/\(folder)",isDirectory:true)
    guard FileManager.default.fileExists(atPath:directory.path) else { continue }
    var covered = 0
    for chapter in corpus.chapters {
        var next = 1
        while next <= chapter.count {
            let item = try TafsirRequest(chapter:chapter.id,verse:next,edition:edition).bundled(in:directory)!
            precondition(item.first == next && item.last >= next && item.last <= chapter.count && !item.text.isEmpty)
            covered += item.last - item.first + 1
            next = item.last + 1
        }
    }
    precondition(covered == 6236)
    print("OK — les 6 236 versets disposent du tafsir embarqué \(edition.title).")
}

do {
    let name = "LafzyaMetrics-\(UUID().uuidString)"
    let db = UserDefaults(suiteName:name)!
    defer { db.removePersistentDomain(forName:name) }
    let app = try Reader(corpus:corpus,defaults:db)
    let session = app.study
    let atlas = corpus.mushaf
    let page = atlas.pages[0].map(\.position).filter { $0.verse > 0 }
    let fatiha = try corpus.read(1)
    let start = page[0]
    session.begin(at:start,temporary:true)
    for p in page.prefix(4) { session.follow(p,spanStart:nil,in:fatiha) }
    session.check(id:"a",state:"confirmed",at:start,kind:.wrong)
    let first = session.sessionMetrics(in:atlas)!
    precondition(first.percent == 75 && first.evaluated == 4)
    precondition(first.precisionPercent == 75)
    precondition(Study.SessionMetrics(errorsPerPage:0.7, correct:199, evaluated:200).precisionPercent == 99.5)
    precondition(Study.SessionMetrics(errorsPerPage:0.01, correct:9999, evaluated:10000).precisionPercent == 99.9)
    precondition(Study.SessionMetrics(errorsPerPage:0, correct:200, evaluated:200).precisionPercent == 100)
    precondition(abs(first.errorsPerPage - Double(page.count)/4) < 0.00001)
    session.check(id:"b",state:"confirmed",at:start,kind:.vowel)
    precondition(session.sessionMetrics(in:atlas)?.percent == 75)
    session.check(id:"a",state:"resolved",at:start,kind:.wrong)
    session.check(id:"b",state:"uncertain",at:start,kind:.vowel)
    precondition(session.sessionMetrics(in:atlas)?.percent == 100)
    session.check(id:"skip",state:"confirmed",at:.first(1007),kind:.skipped)
    let skip = session.sessionMetrics(in:atlas)!
    precondition(skip.correct == 4 && skip.evaluated == 4 + fatiha.verse(7).words.count)
    session.feedback = .silent
    precondition(session.sessionMetrics(in:atlas) == nil)
    session.feedback = .visual
    session.checks = false
    precondition(session.sessionMetrics(in:atlas) == nil)
    session.checks = true
    session.finishSession()
    for edition in Edition.allCases {
        let pages = try Mushaf(directory:atlas.pdf.deletingLastPathComponent(),edition:edition)
        session.begin(at:.first(109001),temporary:true)
        var reading = try corpus.read(109)
        for row in pages.pages.suffix(2) {
            for p in row.map(\.position) where p.verse > 0 {
                if reading.chapter.id != p.chapter { reading = try corpus.read(p.chapter) }
                session.follow(p,spanStart:nil,in:reading)
            }
        }
        session.check(id:"one",state:"confirmed",at:.first(112001),kind:.wrong)
        precondition(session.sessionMetrics(in:pages)?.errorsPerPage == 0.5)
        session.finishSession()
    }
    print("OK — erreurs par page, trois éditions, doublons, saut, rétraction et silence.")
    let words = app.learning
    let now = Date()
    let a = Position(chapter:111,verse:3,index:1)
    let same = Position(chapter:71,verse:25,index:4)
    let b = Position.first(103001)
    precondition(words.term(a) == words.term(same))
    words.beginCards([a,b])
    var run = WordRound([a,b])
    run.answer(.again,learning:words,now:now)
    precondition(words.difficult == [a] && run.current == b)
    run.undo(learning:words)
    precondition(words.difficult.isEmpty && run.current == a && words.nextDate(a) == nil)
    run.answer(.again,learning:words,now:now)
    run.answer(.good,learning:words,now:now)
    precondition(run.retrying && run.current == a && run.firstTry == 1)
    let snapshot = db.data(forKey:"words.progress")!
    run.answer(.good,learning:words,now:now.addingTimeInterval(80))
    precondition(run.current == nil && run.secondTry == 1 && run.missed == 0)
    run.undo(learning:words)
    run.answer(.again,learning:words)
    precondition(run.current == nil && run.secondTry == 0 && run.missed == 1)
    var free = WordRound([same,start],free:true)
    free.answer(.again,learning:words)
    free.answer(.good,learning:words)
    free.undo(learning:words)
    free.answer(.good,learning:words)
    free.answer(.good,learning:words)
    precondition(free.current == nil && free.secondTry == 1)
    precondition(db.data(forKey:"words.progress") == snapshot && words.nextDate(start) == nil)
    precondition(words.nextDate(same) == now.addingTimeInterval(60))
    let copy = try Reader(corpus:corpus,defaults:db)
    precondition(copy.learning.difficult == [a])
    words.grade(same,.easy,now:now.addingTimeInterval(90))
    precondition(words.difficult.isEmpty)
    words.grade(start,.hard,now:now)
    words.grade(start,.hard,now:now.addingTimeInterval(86400))
    precondition(words.difficult == [start])
    words.grade(b,.easy,now:now.addingTimeInterval(86400))
    let stats = words.chapterCoverage([b,b,page[1]])
    precondition(stats.known == 2 && stats.total == 3 && stats.percent == 66)
    precondition(words.chapterCoverage([]).percent == 0)
    print("OK — deuxième chance, annulation, entraînement sans écriture, difficulté et couverture.")
}

do {
    let name = "LafzyaNavigation-\(UUID().uuidString)"
    let db = UserDefaults(suiteName:name)!
    defer { db.removePersistentDomain(forName:name) }
    let app = try Reader(corpus:corpus,defaults:db)
    let origin = Position(chapter:111,verse:3,index:1)
    app.open(111,at:origin)
    app.panel = .home
    app.routes.append(.options)
    precondition(app.panel == .home && app.routes == [.home,.options])
    app.routes.removeLast()
    precondition(app.routes == [.home])
    app.routes.removeLast()
    precondition(app.panel == nil && app.position == origin)
    app.routes = [.home,.readingLog,.history]
    app.open(71,at:.first(71012))
    precondition(app.routes.isEmpty && app.position == .first(71012))
    app.panel = .tafsir
    app.selectInPanel(.first(71013))
    precondition(app.routes == [.tafsir])
    app.panel = nil
    precondition(app.position == .first(71013))
    app.routes = [.home,.readingLog]
    let drill = Drill(first:origin,last:origin,hide:true)
    app.launch(drill)
    precondition(app.routes.isEmpty && app.pending?.first == origin && app.position == origin)
    print("OK — retour au Moushaf, navigation imbriquée, tafsir et départ d’exercice.")
}

do {
    let asc = corpus.chapterList(descending:false).map(\.id)
    precondition(asc == Array(1...114))
    precondition(corpus.chapterList(descending:true).map(\.id) == Array(asc.reversed()))
    precondition(corpus.chapterList(descending:true,query:"111").map(\.id) == [111])
    let search = corpus.chapterList(descending:false,query:"al").map(\.id)
    precondition(search.count > 1 && Array(search.reversed()) == corpus.chapterList(descending:true,query:"al").map(\.id))
    print("OK — catalogue partagé, ordre des 114 sourates et recherche par numéro ou nom.")
}

do {
    let name = "LafzyaMicrophone-\(UUID().uuidString)"
    let db = UserDefaults(suiteName:name)!
    defer { db.removePersistentDomain(forName:name) }
    let initial = try Reader(corpus:corpus,defaults:db)
    precondition(initial.translateWhileReciting)
    precondition(initial.showsTranslation(manual:false,playback:false,microphone:.following))
    for phase in [ListeningState.off,.preparing,.searching,.ambiguous,.stopping] {
        precondition(!initial.showsTranslation(manual:false,playback:false,microphone:phase))
    }
    initial.translateWhileReciting = false
    let restored = try Reader(corpus:corpus,defaults:db)
    precondition(!restored.translateWhileReciting)
    for manual in [true,false] {
        precondition(!restored.showsTranslation(manual:manual,playback:false,microphone:.following))
    }
    precondition(restored.focusedWord(following:true) == restored.position)
    precondition(restored.showsTranslation(manual:true,playback:false,microphone:.off))
    // « Fr » reste le seul interrupteur, y compris pendant l’écoute.
    precondition(!restored.showsTranslation(manual:false,playback:true,microphone:.off))
    db.set("NO", forKey:"reader.translateWhileReciting")
    let launched = try Reader(corpus:corpus,defaults:db)
    precondition(!launched.showsTranslation(manual:false,playback:false,microphone:.following))
    restored.translateWhileReciting = true
    precondition(restored.showsTranslation(manual:false,playback:true,microphone:.off))
    // Une recherche en cours de récitation ne retire pas la phrase déjà affichée.
    restored.study.begin(at:restored.position)
    let spoken = Position(chapter:restored.position.chapter,verse:1,index:0)
    restored.study.follow(spoken,spanStart:nil,in:restored.reading)
    precondition(restored.study.spoken == [spoken])
    for phase in [ListeningState.searching,.ambiguous,.stopping] {
        precondition(restored.showsTranslation(manual:false,playback:false,microphone:phase))
    }
    restored.study.finishSession()
    precondition(!restored.showsTranslation(manual:false,playback:false,microphone:.searching))
    restored.toggleMask()
    precondition(!restored.showsTranslation(manual:false,playback:false,microphone:.following))
    restored.toggleMask()
    precondition(restored.showsTranslation(manual:false,playback:false,microphone:.following))
    restored.study.begin(at:restored.position,exam:true)
    precondition(!restored.showsTranslation(manual:true,playback:false,microphone:.following))
    print("OK — français au micro, persistance, suivi arabe, traduction manuelle, écoute, masquage et test.")
}

do {
    let store = "Lafzya-Chapter-\(UUID().uuidString)"
    let prefs = UserDefaults(suiteName:store)!
    defer { prefs.removePersistentDomain(forName:store) }
    let a = Position.first(111001), b = Position.first(112001)
    let first = try corpus.read(111), second = try corpus.read(112)
    let atlas = corpus.mushaf
    let student = try Reader(corpus:corpus,defaults:prefs).study
    student.feedback = .visual
    student.checks = true
    student.begin(at:a)
    precondition(!student.finishSession())
    student.begin(at:a,temporary:true)
    student.follow(a,spanStart:a,in:first)
    precondition(!student.finishSession() && student.chapterHistory(111,in:atlas).isEmpty)
    student.begin(at:a)
    student.follow(a,spanStart:a,in:first)
    student.follow(Position(chapter:111,verse:1,index:1),spanStart:a,in:first)
    student.check(id:"test",state:"confirmed",at:a,kind:.wrong)
    let issue = student.eventID("test")
    student.follow(b,spanStart:b,in:second)
    precondition(student.liveSummary(for:111,in:atlas)?.score?.precisionPercent == 50)
    precondition(student.liveSummary(for:112,in:atlas)?.score?.precisionPercent == 100)
    precondition(student.liveSummary(for:113,in:atlas) == nil)
    precondition(student.finishSession())
    let restored = try Reader(corpus:corpus,defaults:prefs).study
    let old = restored.chapterHistory(111,in:atlas)
    precondition(old.count == 1 && old[0].rangeLabel == "Verset 1" && old[0].errors.first?.id == issue)
    precondition(old[0].pages > 0 && old[0].score?.errorsPerPage == 1.0 / old[0].pages)
    precondition(restored.chapterHistory(112,in:atlas).first?.score?.precisionPercent == 100)
    restored.remove(issue)
    precondition(restored.chapterHistory(111,in:atlas).first?.score?.precisionPercent == 100)
    restored.checks = false
    restored.begin(at:b)
    restored.follow(b,spanStart:b,in:second)
    precondition(restored.finishSession())
    let list = restored.chapterHistory(112,in:atlas)
    precondition(list.count == 2 && list[1].score == nil)
    var legacy = try JSONSerialization.jsonObject(with:prefs.data(forKey:"study.reviews")!) as! [String:Any]
    legacy.removeValue(forKey:"chapters")
    prefs.set(try JSONSerialization.data(withJSONObject:legacy),forKey:"study.reviews")
    let previous = Revisions(prefs)
    precondition(previous.logs(for:111).isEmpty && previous.last != nil)
    print("OK — historique par sourate, précision, corrections, anciennes données et séances temporaires")
}

do {
    let store = "Lafzya-Recall-\(UUID().uuidString)"
    let prefs = UserDefaults(suiteName:store)!
    defer { prefs.removePersistentDomain(forName:store) }
    let learner = try Reader(corpus:corpus,defaults:prefs)
    let study = learner.study, log = study.reviews
    let chapter = try corpus.read(112).chapter
    let base = Date(timeIntervalSince1970:1_750_000_000)
    func day(_ offset:Int) -> Date { Calendar.current.date(byAdding:.day,value:offset,to:base)! }
    let known:Set<Int> = [112001,112002,112003,112004]
    precondition(study.feedback == .chime && Feedback.chime.sounds && Feedback.chime.vibrates)
    precondition(!Feedback.vibration.sounds && !Feedback.silent.vibrates && !Feedback.visual.sounds)
    precondition(log.mastery(chapter,known:known,now:base) == nil)
    func review(_ key:Int, at date:Date, paused:Bool = false, missed:Bool = false, evaluated:Bool = true) {
        let p = Position.first(key)
        var a = Attempt()
        a.started = date
        a.evaluated = evaluated
        a.spoken = [p]
        a.masked = [p]
        a.maskedComplete = [key]
        if paused { a.pauses = [key] }
        if missed {
            let item = ReviewItem(id:UUID().uuidString,position:p,kind:.wrong,date:date,manual:false)
            a.errors[item.id] = item
        }
        precondition(log.finish(a,known:known,now:date))
    }
    review(112002,at:day(-1),evaluated:false)
    precondition(log.cards[112002] == nil)
    review(112001,at:day(-2))
    log.adjust(112001,.easy)
    review(112004,at:day(-2),missed:true)
    let low = log.recall(112004,at:base)!
    let high = log.recall(112001,at:base)!
    precondition(low < 0.90 && high > 0.90)
    let mastery = log.mastery(chapter,known:known,now:base)!
    precondition(mastery.measured == 2 && mastery.percent > 0 && mastery.percent < 100)
    precondition(log.mastery(chapter,known:known,now:day(14))!.percent < mastery.percent)
    precondition(Revisions(prefs).mastery(chapter,known:known,now:base)?.percent == mastery.percent)
    var plan = Curriculum()
    plan.period = .days
    plan.interval = 2
    let course = learner.course
    course.configure(plan,corpus:corpus,known:known,weak:[],now:base)
    precondition(course.revision.first == 112004 && !course.revision.contains(112001))
    let assigned = course.revision
    course.refresh(known:known,weak:[112001],now:base)
    precondition(assigned == course.revision)
    assigned.forEach(course.credit)
    review(112004,at:base,missed:true)
    course.refresh(known:known,weak:[],now:day(1))
    precondition(course.revision.contains(112004) && Set(assigned).union(course.revision) == known)
    precondition(Set(course.revision).count == course.revision.count)
    plan.weekdays = [Calendar.current.component(.weekday,from:base)]
    plan.interval = 14
    course.configure(plan,corpus:corpus,known:known,weak:[],now:day(7))
    let start = course.revision
    course.refresh(known:known,weak:[],now:day(8))
    precondition(course.revision.isEmpty && course.lesson.isEmpty)
    course.refresh(known:known,weak:[],now:day(14))
    precondition(course.revision.starts(with:start))
    review(112003,at:base,paused:true)
    precondition(log.last?.grades[112003] == .good)
    review(112003,at:day(1),paused:true)
    precondition(log.last?.grades[112003] == .hard && log.last?.errors.isEmpty == true)
    review(112003,at:day(2))
    precondition(log.last?.grades[112003] == .good)
    let sample = (0..<8).map { i in
        ChapterSummary(id:UUID(),date:day(i-7),verses:[1],errors:[],pages:1,
                       score:Study.SessionMetrics(pages:1,errorsPerPage:Double(i),correct:10-i,evaluated:10))
    }
    let weekly = TrendPoint.series(sample,period:.week,accuracy:false,now:base)
    precondition(weekly.count == 7 && weekly[3].average == nil && weekly[4].average == 3 && weekly.last?.average == 5)
    let month = TrendPoint.series(sample,period:.month,accuracy:true,now:base)
    precondition(month.count == 8 && month[4].average == 80)
    precondition(TrendPoint.series(sample,period:.year,accuracy:true,now:day(500)).isEmpty)
    precondition(TrendPoint.series(sample,period:.all,accuracy:true,now:day(500)).count == 8)
    print("OK — rappel FSRS, maîtrise, pauses, séance stable, reprise, cycle, jours de repos et courbe sur cinq séances")
}

do {
    // Valeurs relevées sur la maquette validée, de jour puis de nuit.
    let expected: [(Double,Int,Int)] = [
        (100,0x5EDB81,0x4FBF6E),
        (99.9,0x6BDC7D,0x5BBF6A),
        (99.6,0x8DDE70,0x79C15E),
        (99.2,0xB2E15A,0x99C24A),
        (99,0xC5DF52,0xAAC043),
        (98.8,0xD7DD49,0xBABE3A),
        (98.4,0xF7D731,0xD7BA23),
        (98,0xFBC833,0xDCAE26),
        (97.6,0xFFB935,0xE0A129),
        (97.2,0xFFA53E,0xE38E2D),
        (96.8,0xFF9044,0xE47B30),
        (96.4,0xFB784F,0xE5653E),
        (96.2,0xF96B53,0xE55943),
        (96,0xF75D57,0xE54C48)
    ]
    for (percent,day,night) in expected {
        precondition(RateTint(percent:percent,night:false)?.fill == day)
        precondition(RateTint(percent:percent,night:true)?.fill == night)
    }
    // Rouge plein dès 96 %, et rien à colorer tant que rien n’a été évalué.
    for low in [95.9,90,50,0,-4] {
        precondition(RateTint(percent:low,night:false)?.fill == 0xF75D57 && RateTint(percent:low,night:true)?.fill == 0xE54C48)
    }
    precondition(RateTint(percent:120,night:false)?.fill == 0x5EDB81)
    precondition(RateTint(percent:nil,night:false) == nil && RateTint(percent:.nan,night:true) == nil)
    precondition(RateTint(percent:.infinity,night:false) == nil)
    // La teinte descend sans palier. Le chiffre reste lisible sur chacune (contraste de 4,5 au moins).
    func light(_ rgb:Int) -> Double {
        let parts = [16,8,0].map { shift -> Double in
            let c = Double((rgb >> shift) & 255)/255
            return c <= 0.03928 ? c/12.92 : pow((c+0.055)/1.055,2.4)
        }
        return 0.2126*parts[0] + 0.7152*parts[1] + 0.0722*parts[2]
    }
    for night in [false,true] {
        var last: RateTint?
        for step in (960...1000).reversed() {
            let tint = RateTint(percent:Double(step)/10,night:night)!
            precondition((light(tint.fill)+0.05)/(light(tint.text)+0.05) >= 4.5)
            if let last {
                precondition(last != tint)
                for shift in [16,8,0] { precondition(abs((last.fill >> shift & 255)-(tint.fill >> shift & 255)) <= 24) }
            }
            last = tint
        }
    }
    // Quelques erreurs sur une page de 125 mots donnent la couleur annoncée.
    let page = [0,1,2,3,4,5].map { RateTint(percent:Study.SessionMetrics(errorsPerPage:Double($0),correct:125-$0,evaluated:125).precisionPercent,night:false)!.fill }
    precondition(page == [0x5EDB81,0xB2E15A,0xF7D731,0xFFB935,0xFF9044,0xF75D57])
    print("OK — couleur du taux, du vert à 100 % au rouge dès 96 %, jour, nuit et lisibilité")
}

do {
    let suite = "Planning-\(UUID().uuidString)"
    let prefs = UserDefaults(suiteName:suite)!
    defer { prefs.removePersistentDomain(forName:suite) }
    let learner = try Reader(corpus:corpus,defaults:prefs)
    let course = learner.course, cal = Calendar.current
    let base = CourseDay.monday(cal.date(from:DateComponents(year:2026,month:12,day:9))!)
    func day(_ offset:Int) -> Date { cal.date(byAdding:.day,value:offset,to:base)! }
    precondition(cal.component(.weekday,from:base) == 2)
    var plan = Curriculum()
    plan.period = .weeks
    plan.unit = .verses
    plan.amount = 3
    let known = Set(([1]+Array(78...114)).flatMap { ch in
        (1...corpus.chapters[ch-1].count).map { Study.key(ch,$0) }
    })
    precondition(known.count == 571)
    let weak:Set<Int> = [1001,112001]
    course.configure(plan,corpus:corpus,known:known,weak:weak,now:base)
    let first = course.today!
    precondition(first.pending.first == 1001...1001 && first.pending.count > 2)
    precondition(first.pending.flatMap { Array($0) } == first.revision && first.lesson.isEmpty)
    var preview = course.forecast(known:known)
    let saved = prefs.data(forKey:"course.v1")
    course.extend(&preview,through:day(13),weak:weak)
    precondition(course.today == first && saved == prefs.data(forKey:"course.v1"))
    for offset in [0,7] {
        let week = (offset..<(offset+7)).flatMap { preview.days[day($0)]!.revision }
        precondition(Set(week) == known && week.count == 571)
    }
    let queue = first.pending
    let drill = learner.courseDrill(queue[...])!
    precondition(learner.nextCourseDrill(after:drill) == nil)
    course.credit(1001)
    let second = learner.nextCourseDrill(after:drill)!
    precondition(second.first.key == 112001 && second.hide && course.completed == 1)
    let interrupted = course.today!
    let copy = Course(defaults:prefs,corpus:corpus)
    precondition(copy.today == interrupted && !interrupted.pending.contains(1001...1001))
    // Une séance partielle, puis un jour manqué. Tout est repris dans le même cycle.
    var covered:Set<Int> = [1001]
    for i in 2..<7 {
        course.refresh(known:known,weak:weak,now:day(i))
        let pending = course.today!.pending.flatMap { Array($0) }
        precondition(covered.isDisjoint(with:pending))
        covered.formUnion(pending)
        pending.forEach(course.credit)
        precondition(course.today!.complete)
    }
    precondition(covered == known)
    let restored = Course(defaults:prefs,corpus:corpus).forecast(known:known)
    precondition(restored.days[base] == interrupted && restored.days[day(6)]!.complete)
    let fatiha = Set(1001...1007)
    plan.weekdays = [2,4,6]
    course.configure(plan,corpus:corpus,known:fatiha,weak:[],now:day(7))
    var week = course.forecast(known:fatiha)
    course.extend(&week,through:day(13),weak:[])
    precondition(week.days[day(7)]?.lesson == [114001,114002,114003])
    precondition(week.days[day(9)]?.lesson == [114004,114005,114006])
    precondition(week.days[day(11)]?.lesson == [113001,113002,113003])
    for i in [8,10,12,13] { precondition(week.days[day(i)]?.total == 0) }
    precondition(Set((7...13).flatMap { week.days[day($0)]!.revision }) == fatiha)
    // La leçon non validée n'est pas consommée par la prévision.
    course.refresh(known:fatiha,weak:[],now:day(9))
    precondition(course.lesson == [114001,114002,114003])
    plan.weekdays = Set(1...7)
    course.configure(plan,corpus:corpus,known:fatiha,weak:[],now:day(14))
    var small = course.forecast(known:fatiha)
    course.extend(&small,through:day(20),weak:[])
    for i in 14...20 { precondition(small.days[day(i)]?.revision.count == 1) }
    plan.period = .months
    plan.unit = .lines
    plan.amount = 2
    course.configure(plan,corpus:corpus,known:known,weak:weak,now:day(21))
    var month = course.forecast(known:known)
    course.extend(&month,through:day(51),weak:weak)
    let cycle = (21...51).flatMap { month.days[day($0)]!.revision }
    precondition(Set(cycle) == known && cycle.count == known.count)
    print("OK — planning, 571 versets, passages disjoints, reprise, calendrier, repos, mois et historique.")
}

do {
    let suite = "Planning-Voix-\(UUID().uuidString)"
    let prefs = UserDefaults(suiteName:suite)!
    defer { prefs.removePersistentDomain(forName:suite) }
    let learner = try Reader(corpus:corpus,defaults:prefs)
    var plan = Curriculum()
    plan.period = .days
    plan.unit = .verses
    plan.amount = 2
    let known:Set<Int> = [1001,1002,112001,112002]
    let study = learner.study
    study.replaceKnown(known)
    let course = learner.course
    course.configure(plan,corpus:corpus,known:known,weak:[])
    let queue = course.today!.pending
    precondition(queue == [114001...114002,1001...1002,112001...112002])
    let first = learner.courseDrill(queue[...])!
    let book = try corpus.read(114)
    study.mask(false,at:first.first)
    study.begin(at:first.first)
    for i in 0..<book.verse(1).words.count {
        study.follow(Position(chapter:114,verse:1,index:i),spanStart:nil,in:book)
    }
    study.finishSession()
    precondition(course.completed == 0)
    learner.launch(first)
    precondition(study.masked && learner.position == first.first && learner.pending == first)
    study.begin(at:first.first)
    var current:Drill? = first
    var turns = 0
    while let range = current {
        turns += 1
        precondition(turns <= 3)
        if turns > 1 {
            learner.select(range.first)
            study.nextExercise(range.first)
        }
        let reading = learner.reading
        for n in range.first.verse...range.last.verse {
            for i in 0..<reading.verse(n).words.count {
                study.follow(Position(chapter:reading.chapter.id,verse:n,index:i),spanStart:nil,in:reading)
            }
            if n == range.first.verse { precondition(learner.nextCourseDrill(after:range) == nil) }
        }
        current = learner.nextCourseDrill(after:range)
    }
    study.finishSession()
    precondition(turns == 3 && course.today!.complete && course.completed == 6)
    precondition(study.memorized == known.union([114001,114002]))
    print("OK — validation masquée, six versets suivis, trois passages et deux changements de sourate.")
}

do {
    let name = "Lafzya-Vocabulary-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName:name)!
    defer { defaults.removePersistentDomain(forName:name) }
    let dir = URL(fileURLWithPath:"Lafzya/Corpus",isDirectory:true)
    let vocabulary = Learning(defaults:defaults,directory:dir)
    vocabulary.selectCategories(Learning.Category.all)
    func packet(_ chapters:ClosedRange<Int>) -> [Position] {
        let keys = chapters.flatMap { chapter in
            (1...corpus.chapters[chapter-1].count).map { chapter * 1000 + $0 }
        }
        return vocabulary.deck(in:corpus.mushaf,keys:Set(keys))
    }
    let amma = packet(78...114)
    for range in [78...114,67...77,111...111,1...1,2...2,103...103] {
        let deck = packet(range)
        let list = vocabulary.balanced(deck)
        let fresh = vocabulary.balanced(deck + deck,freshOnly:true)
        precondition(fresh.count == 5 && fresh == Array(list.prefix(5)))
        precondition(!fresh.prefix(4).contains(where:vocabulary.isFunctionWord))
        precondition(vocabulary.isFunctionWord(fresh[4]))
        precondition(Set(list.map(vocabulary.term)).count == deck.filter(vocabulary.hasTranslation).count)
        let sample = try fresh.map { p in try corpus.read(p.chapter).verse(p.verse).words[p.index].arabic }
        print("Vocabulaire \(range) — \(sample.joined(separator:" · "))")
    }
    let first = vocabulary.balanced(amma,freshOnly:true)
    let tools = Array(amma.filter(vocabulary.isFunctionWord).prefix(10))
    precondition(vocabulary.balanced(tools,freshOnly:true).count == 5)
    let missing = Position.occurrence(2027004)
    precondition(vocabulary.balanced([missing]).isEmpty && vocabulary.counts([missing]).ready == 0)
    // Une séance ouverte avant la mise à jour contient des mots-outils non notés.
    vocabulary.beginCards(Array(tools.prefix(5)),deck:amma)
    let resumed = Learning(defaults:defaults,directory:dir)
    resumed.beginDeck(amma)
    precondition(resumed.session == first)
    resumed.grade(first[0],.good)
    resumed.beginDeck(amma)
    precondition(resumed.allowance == 4 && resumed.session.filter { resumed.nextDate($0) == nil } == Array(first.dropFirst()))
    resumed.grade(tools[1],.again,now:Date().addingTimeInterval(-120))
    resumed.beginDeck(amma)
    precondition(resumed.session.first == tools[1] && resumed.phase(tools[1]) == .review)
    // À une nouveauté par jour le cinquième jour garde sa place pour la grammaire.
    vocabulary.limit = 1
    let past = Date().addingTimeInterval(-172800)
    for p in first.prefix(4) { vocabulary.grade(p,.easy,now:past) }
    precondition(vocabulary.balanced(amma,freshOnly:true) == [first[4]])
    vocabulary.limit = 30
    let batch = vocabulary.balanced(amma,freshOnly:true)
    precondition(batch.count == 30 && batch.filter(vocabulary.isFunctionWord).count == 6)
    precondition(vocabulary.balanced(amma,shuffle:true).prefix(10).filter(vocabulary.isFunctionWord).count == 2)
    print("OK — diversité, anciennes files, échéances et limites de 1 à 30 nouveautés.")
}

do {
    let name = "Lafzya-Morph-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName:name)!
    defer { defaults.removePersistentDomain(forName:name) }
    let dir = URL(fileURLWithPath:"Lafzya/Corpus",isDirectory:true)
    let w = Learning(defaults:defaults,directory:dir)
    let all = corpus.mushaf.pages.flatMap { $0.map(\.position) }.filter { $0.verse > 0 }
    precondition(all.count == 77432 && all.allSatisfy { w.category($0) != nil })
    precondition(Set(all.compactMap(w.category)) == Learning.Category.all)
    precondition(w.categories == Learning.Category.core)
    let fire = Position.occurrence(111003001), shared = Position.occurrence(71025004)
    let verb = Position.occurrence(1005001)
    precondition(w.category(fire) == .noun && w.category(verb) == .verb)
    precondition(w.category(.occurrence(1001001)) == .proper && w.category(.occurrence(1001002)) == .adjective)
    precondition(w.category(.occurrence(2181002)) == .adverb && w.category(.occurrence(2181003)) == .particle)
    precondition(w.category(.occurrence(2181004)) == .verb && w.category(.occurrence(8006005)) == .verb)
    precondition(w.category(.occurrence(13037008)) == .pronoun && w.category(.occurrence(13037009)) == .verb)
    w.selectCategories([.verb])
    w.selectCategories([])
    precondition(w.balanced([verb,fire]) == [verb] && w.counts([verb,fire]).fresh == 1)
    precondition(Learning(defaults:defaults,directory:dir).categories == [.verb])
    w.selectCategories([.verb,.noun])
    w.beginDeck([fire,verb])
    var run = WordRound([fire,verb])
    run.markAcquired(learning:w)
    precondition(w.acquired == [fire] && w.learned(shared) && !w.available(shared))
    precondition(w.knownCount == 1 && w.coverage > 0 && w.allowance == 5 && run.firstTry == 0)
    precondition(w.session == [verb] && run.current == verb && run.skipped == 1)
    precondition(w.balanced([shared,verb],shuffle:true) == [verb])
    run.undo(learning:w)
    precondition(w.acquired.isEmpty && run.current == fire && w.knownCount == 0)
    run.answer(.again,learning:w,now:Date().addingTimeInterval(-120))
    let due = w.nextDate(fire)
    precondition(w.due == [fire])
    w.selectCategories([.verb])
    precondition(w.due.isEmpty && w.forecast().first == 0 && w.difficult.isEmpty)
    w.selectCategories(.init([.noun,.verb]))
    run.answer(.good,learning:w)
    precondition(run.retrying && run.current == fire)
    run.markAcquired(learning:w)
    precondition(run.current == nil && run.missed == 0 && run.firstTry == 1 && run.skipped == 1)
    let copy = Learning(defaults:defaults,directory:dir)
    precondition(copy.isAcquired(shared) && copy.due.isEmpty && copy.difficult.isEmpty)
    copy.setAcquired(false,for:shared)
    precondition(copy.nextDate(fire) == due && copy.due == [fire] && copy.difficult == [fire])
    print("OK — QuranMorph, 77 432 positions, catégories, acquis partagés, annulation et restauration FSRS.")
}

do {
    let suite = "Lafzya-Marker-\(UUID().uuidString)"
    let prefs = UserDefaults(suiteName:suite)!
    defer { prefs.removePersistentDomain(forName:suite) }
    let r = try Reader(corpus:corpus,defaults:prefs)
    let a = Position(chapter:87,verse:6,index:0)
    let mid = Position(chapter:87,verse:6,index:1)
    let b = Position(chapter:87,verse:6,index:2)
    r.open(87,at:mid)
    r.toggleBookmark()
    r.beginMarker()
    r.pickMarkerWord(b)
    r.pickMarkerWord(a)
    precondition(r.marker?.selection?.first == a && r.marker?.selection?.last == b)
    r.marker?.tone = .violet
    r.saveMarker()
    precondition(r.position == mid && r.bookmarkHere == mid && r.highlights.count == 1)
    let restored = try Reader(corpus:corpus,defaults:prefs)
    precondition(restored.highlights == r.highlights && restored.bookmarks == [mid])
    precondition(!r.highlights[0].excerpt(in:corpus).isEmpty)
    r.beginMarker(at:mid)
    precondition(r.marker?.editing == r.highlights[0].id)
    r.marker?.tone = .rose
    r.saveMarker()
    precondition(r.highlights.count == 1 && r.highlights[0].tone == .rose)
    r.eraseMarker(r.highlights[0].id)
    precondition(r.highlights.isEmpty)
    r.undoMarker()
    r.beginMarker(at:mid,through:mid)
    r.marker?.tone = .sky
    r.saveMarker()
    precondition(r.highlights.count == 3 && r.highlights[0].tone == .sky)
    for p in [a,mid,b] { precondition(r.highlights.filter { $0.contains(p) }.count == 1) }
    r.undoMarker()
    r.eraseMarker(r.highlights[0].id)
    r.beginMarker(at:mid)
    r.selectWholeVerse()
    precondition(r.marker?.selection?.first == a && r.marker?.selection?.last == b)
    r.marker = nil
    precondition(r.highlights.isEmpty)
    let left = corpus.mushaf.pages[1].last!.position
    let right = corpus.mushaf.pages[2].first!.position
    r.beginMarker(at:right,through:left)
    r.saveMarker()
    for page in [2,3] {
        let bands = WordRegion.markerBands(for:r.highlights[0],on:page,regions:corpus.mushaf.pages[page-1])
        precondition(bands.count == 1)
        let region = page == 2 ? corpus.mushaf.pages[1].last! : corpus.mushaf.pages[2].first!
        precondition(bands[0] == region.rect(page:page))
    }
    r.beginMarker(at:right,through:right)
    r.saveMarker()
    precondition(r.highlights.count == 2 && r.highlights.last?.last == left)
    r.undoMarker()
    for edition in Edition.allCases {
        r.setEdition(edition)
        precondition(r.edition == edition && r.highlights[0].contains(left) && r.highlights[0].contains(right))
    }
    r.toggleMask()
    r.beginMarker(at:mid)
    precondition(r.marker == nil && r.highlights.count == 1)
}
print("OK — surlignages, ordre inverse, verset, chevauchement, couleurs, annulation, persistance, pages et éditions.")

do {
    let suite = "Lafzya-MaskedWord-" + UUID().uuidString
    let prefs = UserDefaults(suiteName:suite)!
    defer { prefs.removePersistentDomain(forName:suite) }
    let study = Study(defaults:prefs, corpus:corpus)
    let book = try corpus.read(87)
    let first = Position(chapter:87,verse:6,index:0)
    let second = Position(chapter:87,verse:6,index:1)
    let last = Position(chapter:87,verse:6,index:2)
    study.maskFromWord(first)
    study.begin(at:first, temporary:true)
    study.reveal(.word,in:book)
    precondition(study.lastMaskedWord == nil)
    study.follow(first,spanStart:nil,in:book)
    precondition(study.lastMaskedWord == first)
    study.reveal(.verse,in:book)
    precondition(study.lastMaskedWord == first && study.revealed.contains(last))
    study.follow(last,spanStart:second,in:book)
    precondition(study.lastMaskedWord == last)
    study.follow(second,spanStart:nil,in:book)
    precondition(study.lastMaskedWord == second)
    study.mask(false,at:second)
    precondition(study.lastMaskedWord == nil)
    study.maskDuringRecitation(at:second,in:book)
    precondition(study.lastMaskedWord == second)
    study.nextExercise(first)
    precondition(study.lastMaskedWord == nil)
    study.follow(first,spanStart:nil,in:book)
    study.finishSession()
    precondition(study.lastMaskedWord == nil)
    study.begin(at:first,exam:true,temporary:true)
    study.follow(first,spanStart:nil,in:book)
    precondition(study.lastMaskedWord == nil)
    study.finishSession()
}
print("OK — dernier mot au micro, indices, retour en arrière, changement de mode, exercice et arrêt.")

// Un mot dévoilé compte comme une erreur : dans le nombre, la moyenne, le taux, le bilan et l’historique.
do {
    let store = UserDefaults(suiteName:"mots-devoiles")!
    store.removePersistentDomain(forName:"mots-devoiles")
    let study = Study(defaults:store,corpus:corpus)
    let book = try corpus.read(87)
    func at(_ verse:Int,_ index:Int) -> Position { Position(chapter:87,verse:verse,index:index) }
    func recite(_ verse:Int,_ words:Range<Int>) { for i in words { study.follow(at(verse,i),spanStart:nil,in:book) } }
    let size = book.verse(1).words.count
    study.mask(true,at:at(1,0))
    study.begin(at:at(1,0))
    recite(1,0..<2)
    precondition(study.visibleSessionErrors == 0 && study.sessionMetrics(in:atlas)?.percent == 100)
    study.reveal(.word,in:book)
    precondition(study.visibleSessionErrors == 1 && study.peeked == [at(1,2)])
    let one = study.sessionMetrics(in:atlas)!
    precondition(one.errors == 1 && one.correct == 2 && one.evaluated == 3 && one.errorsPerPage > 0)
    // Le réciter ensuite ne rend pas le point.
    recite(1,2..<size)
    precondition(study.visibleSessionErrors == 1 && study.sessionMetrics(in:atlas)?.correct == size - 1)
    precondition(study.sessionMetrics(in:atlas)?.evaluated == size)
    let marks = study.errorMarks(show:true)
    precondition(marks.ink(at:at(1,2)) == .peeked && marks.ink(at:at(1,1)) == nil && !marks.missed(at:at(1,2)))
    precondition(study.errorMarks(show:false).ink(at:at(1,2)) == nil)
    // Dévoilé puis mal récité : une seule erreur, en rouge.
    study.check(id:"same",state:"confirmed",at:at(1,2),kind:.wrong)
    precondition(study.visibleSessionErrors == 1 && study.sessionMetrics(in:atlas)?.errors == 1)
    precondition(study.errorMarks(show:true).ink(at:at(1,2)) == .current && study.errorMarks(show:true).missed(at:at(1,2)))
    study.check(id:"same",state:"resolved",at:at(1,2),kind:.wrong)
    precondition(study.visibleSessionErrors == 1 && study.errorMarks(show:true).ink(at:at(1,2)) == .peeked)
    // Un verset entier compte autant d’erreurs que de mots dévoilés.
    study.reveal(.verse,in:book)
    let second = book.verse(2).words.count
    precondition(study.visibleSessionErrors == 1 + second && study.peeked.count == 1 + second)
    // Un verset sauté ne compte pas deux fois.
    study.check(id:"skip",state:"confirmed",at:at(2,0),kind:.skipped)
    precondition(study.visibleSessionErrors == 2 && study.sessionMetrics(in:atlas)?.errors == 2)
    study.check(id:"skip",state:"resolved",at:at(2,0),kind:.skipped)
    // Montrer puis cacher les versets n’efface pas ce qui a été compté.
    study.mask(false,at:at(2,0))
    precondition(study.visibleSessionErrors == 1 + second && study.peeked.count == 1 + second)
    let live = study.liveSummary(for:87,in:atlas)!
    precondition(live.count == 1 + second && live.peeked.count == 1 + second && live.errors.isEmpty)
    precondition(live.verses == [1,2] && live.score?.precisionPercent == study.sessionMetrics(in:atlas)?.precisionPercent)
    precondition(study.finishSession(in:atlas) && study.outcome?.errors == 1 + second)
    // Le brun reste sous le bilan, comme le rouge, puis s’efface avec la séance suivante.
    precondition(study.errorMarks(show:true).ink(at:at(1,2)) == .peeked)
    let saved = study.chapterHistory(87,in:atlas).last!
    precondition(saved.count == live.count && saved.peeked == live.peeked && saved.score?.correct == live.score?.correct)
    study.begin(at:at(3,0))
    precondition(study.peeked.isEmpty && study.errorMarks(show:true).peeked.isEmpty)
    study.finishSession()

    // Micro ouvert mais rien de récité : aucun taux. Le verset dévoilé compte dès que la voix est reconnue.
    study.mask(true,at:at(4,0))
    study.begin(at:at(4,0))
    study.reveal(.verse,in:book)
    precondition(study.sessionMetrics(in:atlas) == nil && !study.peeked.isEmpty)
    recite(5,0..<1)
    precondition(study.visibleSessionErrors == book.verse(4).words.count)
    study.finishSession()
    // Dévoilé avant le micro, un autre verset que celui récité n’est qu’un repère.
    study.mask(true,at:at(4,0))
    study.reveal(.verse,in:book)
    precondition(study.peeked.count == book.verse(4).words.count)
    study.begin(at:at(5,0))
    precondition(study.peeked.count == book.verse(4).words.count)
    recite(5,0..<1)
    precondition(study.visibleSessionErrors == 0 && study.peeked.isEmpty)
    study.finishSession()
    // Le même verset, dévoilé puis récité, compte.
    study.mask(true,at:at(4,0))
    study.reveal(.word,in:book)
    study.begin(at:at(4,0))
    recite(4,0..<2)
    precondition(study.visibleSessionErrors == 1 && study.peeked == [at(4,0)])
    // Un passage reconnu ailleurs repart de zéro.
    study.finishSession()
    study.mask(true,at:at(4,0))
    study.begin(at:at(4,0))
    study.reveal(.word,in:book)
    recite(10,0..<1)
    precondition(study.visibleSessionErrors == 0 && study.peeked.isEmpty)
    study.finishSession()
    // Les relevés d’avant la 0.3.27 gardent leur note.
    var old = Attempt()
    old.spoken = [at(1,0),at(1,1)]
    old.hints = [at(1,1):2]
    let log = ChapterLog(chapter:87,attempt:old)
    var fields = try JSONSerialization.jsonObject(with:JSONEncoder().encode(log)) as! [String:Any]
    precondition(log.summary(in:atlas,issues:[:])?.score?.precisionPercent == 50)
    precondition(fields.removeValue(forKey:"peeked") != nil)
    let earlier = try JSONDecoder().decode(ChapterLog.self,from:JSONSerialization.data(withJSONObject:fields))
    precondition(earlier.summary(in:atlas,issues:[:])?.score?.precisionPercent == 100)
    store.removePersistentDomain(forName:"mots-devoiles")
}
print("OK — mots dévoilés comptés, en brun, sans doublon, dans le bilan et l’historique.")

// La page agrandie : lignes écartées seulement dans le blanc, même page dans tous les cas.
do {
    let mine = PageLayout(page:591,edition:.madani1441,available:ReaderLayout.page(in:CGSize(width:440,height:956),top:62,bottom:34))
    precondition(mine.lead == PageLayout.mostLead)
    // Le texte occupe 96 % de la largeur et chaque ligne avance de 49 points au lieu de 46.
    precondition(417.5 * mine.scale / 440 > 0.96 && (46 + mine.lead) * mine.scale / 440 * 402 > 44.77)
    precondition(PageLayout(page:591,edition:.madani1405,available:CGSize(width:440,height:772)).lead == 0)
    precondition(PageLayout(page:1,edition:.madani1441,available:CGSize(width:440,height:772)).lead == 0)
    // Écran trop court : aucune ligne ne s’écarte.
    precondition(PageLayout(page:591,edition:.madani1441,available:CGSize(width:800,height:600)).lead == 0)
    let regions = atlas.pages[590]
    for region in regions {
        let flat = region.rect(page:591), spread = region.rect(page:591,lead:3)
        precondition(spread.minY - flat.minY == CGFloat(3 * (region.row - 1)) && spread.size == flat.size)
        // Chaque mot reste dans sa bande, et sa bande touche la suivante sans la recouvrir.
        precondition(flat.midY > Mushaf.cut(after:region.row - 1) && flat.midY < Mushaf.cut(after:region.row))
        // Un doigt posé entre deux lignes choisit la plus proche.
        precondition(atlas.hit(CGPoint(x:spread.midX,y:spread.minY - 4),on:591,lead:3) == region.position)
    }
    precondition(Mushaf.cut(after:0) == 0 && Mushaf.cut(after:15) == Mushaf.size.height)
}
print("OK — page agrandie, lignes écartées et zones tactiles.")

// La barre du lecteur : un message à la fois, et jamais la traduction sur une page cachée.
do {
    let phases: [ListeningState] = [.off,.preparing,.searching,.ambiguous,.following,.stopping]
    var seen = Set<String>()
    for phase in phases {
        for bits in 0..<2048 {
            func on(_ i:Int) -> Bool { bits >> i & 1 == 1 }
            let now = ReaderLine.State(microphone:phase,interrupted:on(0),paused:on(1),flagged:on(2),undo:on(3),
                                       note:on(4),masked:on(5),exam:on(6),recognized:on(7),translation:on(8),away:on(9),outcome:true,direct:on(10))
            var quiet = now
            quiet.outcome = false
            for state in [now,quiet] {
                let line = ReaderLine(state)
                seen.insert(String(describing:line))
                if state.masked || state.exam { precondition(line != .translation) }
                if state.exam { precondition(line != .hidden && line != .alert) }
                if phase == .off { precondition(![.pause,.preparing,.searching,.ambiguous].contains(line)) }
                else { precondition(line != .resume && line != .outcome && line != .away) }
                // Revenir à sa lecture ne cache jamais la traduction ni un message plus pressant.
                if line == .away { precondition((!state.translation || state.exam) && !state.outcome) }
                if state.interrupted && phase == .off { precondition(line == .resume) }
                if state.paused && phase != .off { precondition(line == .pause) }
                // Un signalement ou une annulation passe devant la lecture, jamais l’inverse.
                if state.flagged && !state.exam { precondition([.resume,.pause,.alert].contains(line)) }
                if !state.direct { precondition(![.preparing,.searching,.ambiguous].contains(line)) }
                if line == .progress { precondition(!state.undo && !state.note && (!state.masked || state.exam)) }
            }
        }
    }
    precondition(seen.count == 13)
    precondition(ReaderLine(.init()) == .progress)
    // Micro ouvert pour réciter, la barre n’annonce rien. En direct, elle dit où en est l’écoute.
    for phase in [ListeningState.preparing,.searching,.ambiguous,.following,.stopping] {
        precondition(ReaderLine(.init(microphone:phase)) == .progress)
        precondition(ReaderLine(.init(microphone:phase,outcome:true)) == .progress)
    }
    precondition(ReaderLine(.init(microphone:.preparing,direct:true)) == .preparing)
    precondition(ReaderLine(.init(microphone:.searching,direct:true)) == .searching)
    precondition(ReaderLine(.init(microphone:.following,recognized:true,translation:true)) == .translation)
    precondition(ReaderLine(.init(microphone:.searching,recognized:true,translation:true)) == .translation)
    precondition(ReaderLine(.init(microphone:.following,masked:true,recognized:true)) == .hidden)
    precondition(ReaderLine(.init(outcome:true)) == .outcome)
    precondition(ReaderLine(.init(away:true)) == .away && ReaderLine(.init(away:true,outcome:true)) == .outcome)
    precondition(ReaderLine(.init(translation:true,away:true)) == .translation)
    precondition(ReadingLog.minutes(0) == "0\u{00A0}min" && ReadingLog.minutes(59) == "0\u{00A0}min")
    precondition(ReadingLog.minutes(12*60+40) == "12\u{00A0}min" && ReadingLog.minutes(-5) == "0\u{00A0}min")
    precondition(ReadingLog.minutes(3600+5*60) == "1\u{00A0}h\u{00A0}05" && ReadingLog.minutes(11*3600+59*60) == "11\u{00A0}h\u{00A0}59")
    print("OK — ligne d’information, priorités et minutes du jour")

    let suite = "Lafzya-Lieu-" + UUID().uuidString
    let prefs = UserDefaults(suiteName:suite)!
    defer { prefs.removePersistentDomain(forName:suite) }
    let r = try Reader(corpus:corpus,defaults:prefs)
    func at(_ chapter:Int,_ verse:Int) -> Position { Position(chapter:chapter,verse:verse,index:0) }
    let name = corpus.chapters[86].name, next = corpus.chapters[87].name
    precondition(r.place(at(87,7)) == "\(name), verset 7" && r.place(at(87,7),through:at(87,7)) == "\(name), verset 7")
    precondition(r.place(at(87,1),through:at(87,5)) == "\(name), versets 1 à 5")
    precondition(r.place(at(87,0)) == name && r.place(at(87,0),through:at(87,1)) == "\(name), verset 1")
    precondition(r.place(at(87,0),through:at(87,3)) == "\(name), versets 1 à 3")
    precondition(r.place(at(87,15),through:at(88,2)) == "\(name), verset 15 à \(next), verset 2")
    print("OK — nom du passage affiché dans la barre")
}

// Après l’arrêt, le résultat reste affiché jusqu’au prochain déplacement.
do {
    let suite = "Lafzya-Bilan-" + UUID().uuidString
    let prefs = UserDefaults(suiteName:suite)!
    defer { prefs.removePersistentDomain(forName:suite) }
    let r = try Reader(corpus:corpus,defaults:prefs)
    r.open(112)
    func recite(_ verses:ClosedRange<Int>,wrong:Position? = nil) {
        for v in verses {
            for i in r.reading.verse(v).words.indices {
                r.study.follow(Position(chapter:112,verse:v,index:i),spanStart:nil,in:r.reading)
            }
        }
        if let wrong { r.study.check(id:"faute",state:"confirmed",at:wrong,kind:.wrong) }
    }
    let first = Position(chapter:112,verse:1,index:0)
    r.study.begin(at:first)
    precondition(r.study.outcome == nil)
    recite(1...4,wrong:Position(chapter:112,verse:2,index:1))
    let live = r.study.sessionMetrics(in:atlas)!
    r.study.finishSession(in:atlas)
    let end = r.study.outcome!
    precondition(end.verses == 4 && end.errors == 1 && (0...2).contains(end.seconds))
    precondition(end.precisionPercent == live.precisionPercent && end.errorsPerPage == live.errorsPerPage)
    precondition(r.study.sessionMetrics(in:atlas) == nil)
    precondition(end.title == "4 versets récités en \(end.clock)")
    func written(_ verses:Int,_ seconds:Int) -> String {
        Study.Outcome(verses:verses,errors:0,seconds:seconds,errorsPerPage:0,precisionPercent:100).title
    }
    precondition(written(1,9) == "1 verset récité en 0:09" && written(10,75) == "10 versets récités en 1:15")
    precondition(written(0,0) == "0 verset récité en 0:00" && written(286,3723) == "286 versets récités en 1:02:03")
    // Un déplacement, un masquage ou une nouvelle séance l’efface.
    r.choose(first)
    precondition(r.study.outcome == nil)
    for gesture in [{ r.toggleMask(); r.toggleMask() },{ r.study.begin(at:first); r.study.finishSession() },{ r.goToPage(50); r.open(112) }] {
        r.study.begin(at:first)
        recite(1...1)
        r.study.finishSession(in:atlas)
        precondition(r.study.outcome?.verses == 1 && r.study.outcome?.precisionPercent == 100)
        gesture()
        precondition(r.study.outcome == nil)
    }
    // Rien à montrer sans mot reconnu, en test, en séance temporaire ou en bilan différé.
    r.study.begin(at:first)
    r.study.finishSession(in:atlas)
    precondition(r.study.outcome == nil)
    r.study.begin(at:first,temporary:true)
    recite(1...2)
    r.study.finishSession(in:atlas)
    precondition(r.study.outcome == nil)
    r.study.begin(at:first,exam:true)
    recite(1...2)
    r.study.finishSession(in:atlas)
    precondition(r.study.outcome == nil)
    r.study.mask(false,at:first)
    r.study.feedback = .silent
    r.study.begin(at:first)
    recite(1...2)
    r.study.finishSession(in:atlas)
    precondition(r.study.outcome == nil)
    print("OK — résultat affiché après l’arrêt, puis effacé au déplacement")
}

do {
    // La fiche du mot : son mot de base, sa racine, sa famille et ses passages.
    let dir = URL(fileURLWithPath:"Lafzya/Corpus",isDirectory:true)
    let roots = Roots(directory:dir)!
    precondition(Roots(directory:URL(fileURLWithPath:"Tests",isDirectory:true)) == nil)
    let keeper = Position(chapter:86,verse:4,index:5)
    let entry = roots.entry(at:keeper)!, root = entry.root!
    precondition(entry.lemma.kind == .noun && entry.lemma.uses == 15 && entry.lemma.form.text == "حَافِظ")
    precondition(root.letters == "ح ف ظ" && root.words == 8)
    let family = roots.family(of:root)
    precondition(family.count == 8 && family.first == entry.lemma && family.allSatisfy { !$0.meaning.isEmpty })
    precondition(family.map(\.uses) == family.map(\.uses).sorted(by:>) && family.reduce(0) { $0 + $1.uses } == 44)
    let uses = roots.uses(of:entry.lemma)
    precondition(uses.count == 15 && uses.contains { $0.position == keeper })
    precondition(uses.map(\.id) == uses.map(\.id).sorted())
    for use in uses {
        let passage = roots.passage(use,in:corpus)!
        precondition(passage.french.utf16.count <= 72 && !passage.form.root.isEmpty)
        precondition(roots.entry(at:use.position)?.lemma == entry.lemma)
    }
    // Les trois lettres de la racine, sans l’alif du participe ni la terminaison.
    let form = Roots.Form(try corpus.read(86).verse(4).words[5].arabic,mask:entry.mask)
    let colored = form.root.map { (form.text as NSString).substring(with:$0) }.joined()
    precondition(colored.unicodeScalars.filter { (0x0621...0x064A).contains($0.value) }.map(String.init) == ["ح","ف","ظ"])
    // La basmala d’ouverture reprend le premier verset. Un nom propre n’a pas de racine.
    let opening = Position(chapter:2,verse:0,index:1)
    precondition(opening.numbered == Position(chapter:1,verse:1,index:1) && keeper.numbered == keeper)
    precondition(roots.entry(at:opening) == roots.entry(at:opening.numbered))
    precondition(roots.entry(at:opening)?.root == nil && roots.entry(at:opening)?.lemma.uses == 2699)
    precondition(roots.entry(at:Position(chapter:86,verse:4,index:99)) == nil)
    // Tout le Coran : chaque mot a sa fiche, et chaque lettre colorée appartient au mot affiché.
    var totals = [Int:Int](), expected = [Int:Int](), known = Set<Int>(), silent = 0
    for chapter in corpus.chapters {
        let book = try corpus.read(chapter.id)
        for verse in book.verses where verse.id > 0 {
            for (i,word) in verse.words.enumerated() {
                let item = roots.entry(at:Position(chapter:chapter.id,verse:verse.id,index:i))!
                let shown = Roots.Form(word.arabic,mask:item.mask)
                precondition(!shown.text.isEmpty && shown.text == shown.text.trimmingCharacters(in:.whitespaces))
                precondition(item.lemma.kind != nil && shown.root.allSatisfy { NSMaxRange($0) <= shown.text.utf16.count })
                precondition((item.root == nil) == shown.root.isEmpty)
                precondition((item.root?.words ?? 1) == 1 || !item.lemma.meaning.isEmpty)
                totals[item.lemma.id,default:0] += 1
                expected[item.lemma.id] = item.lemma.uses
                if let root = item.root { known.insert(root.id) }
                let blank = word.heading == "Non traduit ici"
                precondition(blank != reader.learning.hasTranslation(Position(chapter:chapter.id,verse:verse.id,index:i)))
                if blank { silent += 1 }
            }
        }
    }
    precondition(totals == expected && totals.count == 4632 && known.count == 1638 && silent == 129)
    print("OK — fiche du mot, 1 638 racines, 4 632 mots de base et 77 432 emplois.")

    // Les signes de la page disparaissent du mot. Le petit sīn qui se lit reste.
    precondition(Roots.Form("۞ ٱللَّهُ ").text == "ٱللَّهُ" && Roots.Form("بَعۡضٖۘ").text == "بَعۡضٖ")
    let sin = try corpus.read(2).verse(245).words.first { $0.arabic.unicodeScalars.contains("\u{06DC}") }!
    precondition(Roots.Form(sin.arabic).text.unicodeScalars.contains("\u{06DC}"))
    // Le masque garde ses lettres quand un signe retiré les précède.
    let shifted = Roots.Form("۞ حَق",mask:0b11100)
    precondition(shifted.text == "حَق" && shifted.root == [NSRange(location:0,length:3)])

    // Le sens en titre, et le bout de verset autour du mot.
    func title(_ french:String) -> String { Word(arabic:"",french:french,spans:[],supplement:false).heading }
    precondition(title("un gardien.") == "Un gardien" && title("« Seigneur") == "Seigneur" && title("Eux?") == "Eux")
    precondition(title("« Certes »,") == "« Certes »" && title("[]") == "Non traduit ici" && title("état,") == "État")
    precondition(title("[] leur lumière") == "Leur lumière" && title("Et en Mon Messager !”-") == "Et en Mon Messager")
    precondition(title("(disant) : « Ne pas") == "(disant) : Ne pas" && title("Peu -") == "Peu" && title("non-") == "Non-")
    let verse = "Il n'est pas d'âme qui n'ait sur elle un gardien."
    precondition(Roots.excerpt(verse,around:NSRange(location:41,length:7)) == "Il n’est pas d’âme qui n’ait sur elle un gardien.")
    let long = "Un premier membre de phrase assez long, puis un gardien veille ici, et la suite continue encore bien plus loin que la ligne."
    let place = (long as NSString).range(of:"gardien")
    let cut = Roots.excerpt(long,around:place)
    precondition(cut.hasPrefix("… ") && cut.hasSuffix(" …") && cut.contains("gardien") && cut.utf16.count <= 70)
    precondition(!Roots.excerpt(long,around:nil).hasPrefix("…") && Roots.excerpt(long,around:nil).hasSuffix(" …"))
    precondition(Roots.excerpt("Vois-tu ?",around:nil) == "Vois-tu\u{00A0}?" && Roots.excerpt("",around:nil).isEmpty)
    let quote = "Nous leur avons dit : “Entrez par cette porte et prosternez-vous.” - Ils  répondirent alors qu’ils ne voulaient pas entrer."
    let answer = Roots.excerpt(quote,around:(quote as NSString).range(of:"répondirent"),limit:44)
    precondition(answer.hasPrefix("… Ils répondirent") && answer.hasSuffix(" …"))
    print("OK — mots sans signes de page, titres et extraits de versets.")
}

do {
    // « À apprendre », depuis la fiche d’un mot.
    let name = "Lafzya-Choix-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName:name)!
    defer { defaults.removePersistentDomain(forName:name) }
    let dir = URL(fileURLWithPath:"Lafzya/Corpus",isDirectory:true)
    let w = Learning(defaults:defaults,directory:dir)
    let keeper = Position(chapter:86,verse:4,index:5), particle = Position.occurrence(2181003)
    let deck = corpus.mushaf.pages[0...9].flatMap { $0.map(\.position) }.filter { $0.verse > 0 }
    precondition(w.chosen.isEmpty && !w.isStudied(keeper) && !w.available(particle))
    w.setStudied(false,for:keeper)
    precondition(w.chosen.isEmpty)
    // Une particule choisie est proposée même si sa catégorie n’est pas cochée.
    w.setStudied(true,for:particle)
    w.setStudied(true,for:keeper)
    w.setStudied(true,for:keeper)
    precondition(w.chosen == [particle,keeper] && w.isStudied(particle) && w.available(particle))
    precondition(Array(w.balanced(deck + [keeper,particle],freshOnly:true).prefix(2)) == [particle,keeper])
    precondition(w.balanced(deck + [keeper,particle],freshOnly:true).count == w.allowance)
    precondition(Array(w.dailyDeck(deck,fallback:[]).prefix(2)) == [particle,keeper])
    w.limit = 1
    precondition(w.balanced(deck + [keeper,particle],freshOnly:true) == [particle])
    w.limit = 5
    let copy = Learning(defaults:defaults,directory:dir)
    precondition(copy.chosen == [particle,keeper])
    // Sans réponse, le mot retiré redevient ordinaire.
    copy.setStudied(false,for:particle)
    precondition(copy.chosen == [keeper] && !copy.available(particle))
    copy.beginDeck([keeper])
    precondition(copy.session == [keeper])
    copy.grade(keeper,.again,now:Date().addingTimeInterval(-600))
    let date = copy.nextDate(keeper)
    precondition(copy.due == [keeper] && copy.isStudied(keeper))
    // Déjà étudié, il n’est plus proposé et garde ses réponses jusqu’à son retour.
    copy.setStudied(false,for:keeper)
    precondition(!copy.isStudied(keeper) && !copy.available(keeper) && copy.due.isEmpty && copy.session.isEmpty)
    precondition(!Learning(defaults:defaults,directory:dir).available(keeper))
    copy.setStudied(true,for:keeper)
    precondition(copy.due == [keeper] && copy.nextDate(keeper) == date && copy.chosen == [keeper])
    // Un mot acquis que l’on veut revoir quitte les acquis.
    copy.setAcquired(true,for:keeper)
    precondition(!copy.isStudied(keeper) && copy.chosen.isEmpty)
    copy.setStudied(true,for:keeper)
    precondition(!copy.isAcquired(keeper) && copy.isStudied(keeper) && copy.chosen == [keeper])
    // Quatre mots n’ont pas de traduction : rien à apprendre.
    let blank = Position.occurrence(2027004)
    copy.setStudied(true,for:blank)
    precondition(!copy.hasTranslation(blank) && !copy.isStudied(blank))

    // De mot en mot, la fiche reste ouverte. Le verset voisin commence par son premier mot.
    let r = try Reader(corpus:corpus,defaults:defaults)
    precondition(r.roots?.entry(at:keeper) != nil)
    r.open(86,at:keeper,focusWord:true)
    r.step(1,focusWord:true)
    precondition(r.focusedWord(following:false) == Position(chapter:86,verse:5,index:0))
    r.step(-1,focusWord:true)
    precondition(r.focusedWord(following:false) == keeper)
    r.stepTranslation(1,focusWord:true)
    precondition(r.focusedWord(following:false) == Position(chapter:86,verse:5,index:0))
    r.open(86,fromEnd:true,focusWord:true)
    r.step(1,focusWord:true)
    precondition(r.focusedWord(following:false) == Position(chapter:87,verse:0,index:0))
    precondition(r.roots?.entry(at:r.position)?.root?.letters == "س م و")
    r.step(-1,focusWord:true)
    precondition(r.focusedWord(following:false)?.chapter == 86 && r.position == r.reading.last)
    r.step(-1)
    precondition(r.focusedWord(following:false) == nil)
    print("OK — mots choisis, retirés, repris, et passage d’un mot à l’autre.")
}

do {
    // Traduction en direct : la suite du passage est suivie aussitôt, un mot isolé ailleurs ne déplace rien.
    func at(_ c:Int,_ v:Int,_ w:Int) -> Position { Position(chapter:c,verse:v,index:w - 1) }
    var shelf: [Int:Reading] = [:]
    func words(_ p:Position) -> [String] {
        guard (1...114).contains(p.chapter), (1...corpus.chapters[p.chapter-1].count).contains(p.verse) else { return [] }
        if shelf[p.chapter] == nil { shelf[p.chapter] = try! corpus.read(p.chapter) }
        return shelf[p.chapter]!.verse(p.verse).words.map { LocalSearch.fold($0.arabic) }
    }
    func hear(_ trail: inout LiveTrail,_ list:[(Position,Position)],certain:Bool,confidence:Double = 0.5) -> Bool {
        trail.hear(list.map { LiveGuess(word:$0.0,first:$0.1,confidence:confidence) },certain:certain,words:words,
                   count:{ corpus.chapters[$0-1].count })
    }
    func sure(_ trail: inout LiveTrail,_ p:Position) -> Bool { hear(&trail,[(p,p)],certain:true) }
    func maybe(_ trail: inout LiveTrail,_ list:[(Position,Position)],_ confidence:Double = 0.5) -> Bool {
        hear(&trail,list,certain:false,confidence:confidence)
    }
    var trail = LiveTrail()
    precondition(trail.place == nil && !trail.lost && sure(&trail,at(1,1,2)) && trail.place == at(1,1,2))
    precondition(sure(&trail,at(1,2,1)) && sure(&trail,at(1,2,3)))
    precondition(!sure(&trail,at(36,1,1)) && trail.place == at(1,2,3))
    precondition(sure(&trail,at(1,3,1)) && !sure(&trail,at(36,1,1)))
    precondition(sure(&trail,at(36,2,1)) && trail.place == at(36,2,1))
    precondition(!sure(&trail,at(2,5,1)) && !sure(&trail,at(7,9,1)) && trail.place == at(36,2,1))
    // Un verset repris depuis le début se confirme au deuxième mot.
    precondition(sure(&trail,at(36,3,3)) && !sure(&trail,at(36,3,1)) && trail.place == at(36,3,3))
    precondition(sure(&trail,at(36,3,2)) && trail.place == at(36,3,2))
    // Un passage reconnu depuis le verset affiché est suivi même deux versets plus loin.
    precondition(hear(&trail,[(at(36,5,1),at(36,3,2))],certain:true) && trail.place == at(36,5,1))
    precondition(!hear(&trail,[(at(36,8,1),at(36,7,1))],certain:true) && trail.place == at(36,5,1))
    // Le dernier mot redonné dans un silence ne compte pas comme une récitation, et n’en confirme aucune.
    precondition(!sure(&trail,at(36,5,1)) && !sure(&trail,at(36,8,2)) && trail.place == at(36,5,1))
    // La basmala ouvre presque toutes les sourates : elle ne ramène pas à la première page.
    precondition(!sure(&trail,at(1,1,1)) && !sure(&trail,at(1,1,2)) && !sure(&trail,at(1,1,4)) && trail.place == at(36,5,1))
    // Une écoute neuve n’a aucun souvenir : son premier mot certain est suivi, la basmala aussi.
    trail.restart()
    precondition(trail.place == at(36,5,1) && sure(&trail,at(1,1,2)) && trail.place == at(1,1,2))
    trail.restart()
    precondition(sure(&trail,at(67,1,3)) && !sure(&trail,at(18,1,1)) && trail.place == at(67,1,3))
    // Une sourate finie, la suivante commence. Après la Fatiha, n’importe quel passage peut venir.
    trail.restart()
    precondition(sure(&trail,at(112,4,5)) && sure(&trail,at(113,1,1)) && trail.place == at(113,1,1))
    trail.restart()
    precondition(sure(&trail,at(112,2,1)) && !sure(&trail,at(113,1,1)) && trail.place == at(112,2,1))
    trail.restart()
    precondition(sure(&trail,at(1,7,9)) && !sure(&trail,at(2,1,1)) && trail.place == at(1,7,9))
    precondition(!sure(&trail,at(113,1,1)) && trail.place == at(1,7,9))

    // Avant d’être certain, le moteur propose plusieurs passages. Rien de reconnu : l’ancien verset n’est plus le bon.
    trail.restart()
    let unknown = (1...64).map { (at(2,$0,2),at(2,$0,1)) }
    precondition(!trail.lost && !maybe(&trail,unknown) && trail.lost && trail.place == at(1,7,9))
    trail.restart()
    precondition(!trail.lost)
    var blank = LiveTrail()
    precondition(!maybe(&blank,unknown) && blank.lost && blank.place == nil && !maybe(&blank,[]) && blank.lost)
    // La suite du verset affiché est prise parmi les propositions, même si elle n’est pas la première.
    precondition(sure(&trail,at(36,1,1)) && maybe(&trail,[(at(68,1,1),at(68,1,1)),(at(36,2,2),at(36,2,1)),(at(36,3,1),at(36,2,1))]))
    precondition(trail.place == at(36,2,2) && !trail.lost)
    // Un seul mot, un milieu de verset ou une proposition trop faible ne suffisent pas.
    precondition(!maybe(&trail,[(at(36,3,1),at(36,3,1)),(at(9,3,1),at(9,3,1))]) && trail.lost)
    precondition(!maybe(&trail,[(at(36,3,8),at(36,3,7)),(at(9,3,1),at(9,3,1))]))
    precondition(!maybe(&trail,[(at(9,3,1),at(9,3,1)),(at(36,3,2),at(36,3,1))],0.01) && trail.place == at(36,2,2))
    // Le verset affiché est encore proposé : il reste le bon.
    precondition(!maybe(&trail,[(at(9,3,1),at(9,3,1)),(at(36,2,2),at(36,2,1))]) && !trail.lost)
    precondition(!maybe(&trail,[(at(9,3,1),at(9,3,1))]) && trail.lost)
    precondition(!maybe(&trail,[(at(9,3,1),at(9,3,1)),(at(36,2,2),at(36,2,2))]) && !trail.lost && trail.place == at(36,2,2))
    // Trop de propositions : même la suite du verset n’y prouve rien.
    precondition(!maybe(&trail,unknown + [(at(36,3,2),at(36,3,1))]) && trail.lost && trail.place == at(36,2,2))
    // Les mêmes mots ailleurs dans le Coran : « al-hamdu lillah » après la basmala est le verset 2 de la Fatiha.
    trail.restart()
    precondition(sure(&trail,at(1,1,4)) && maybe(&trail,[(at(10,10,12),at(10,10,11)),(at(39,75,15),at(39,75,14)),(at(40,65,12),at(40,65,11))]))
    precondition(trail.place == at(1,2,2) && !trail.lost)
    precondition(maybe(&trail,[(at(10,10,14),at(10,10,11)),(at(39,75,17),at(39,75,14)),(at(40,65,14),at(40,65,11))]) && trail.place == at(1,2,4))
    precondition(!maybe(&trail,[(at(10,10,14),at(10,10,11)),(at(39,75,17),at(39,75,14))]) && !trail.lost && trail.place == at(1,2,4))
    // La basmala d’une écoute neuve, parmi les rares versets qui la contiennent.
    let opening = [(at(27,30,5),at(27,30,5)),(at(1,1,1),at(1,1,1)),(at(11,41,4),at(11,41,4))]
    precondition(!maybe(&trail,opening))
    precondition(sure(&trail,at(36,1,1)) == false && sure(&trail,at(36,2,1)) && !maybe(&trail,opening) && trail.place == at(36,2,1))
    trail.restart()
    precondition(maybe(&trail,opening) && trail.place == at(1,1,1))
    // Un refrain montre sa première place dans la sourate, jamais quand une autre sourate dit la même chose.
    let blessings = [13,16,18,21,23,25].map { (at(55,$0,4),at(55,$0,1)) }
    trail.restart()
    precondition(sure(&trail,at(1,7,9)) && !maybe(&trail,blessings + [(at(53,55,4),at(53,55,1))]) && trail.lost)
    precondition(!maybe(&trail,[(at(55,13,4),at(55,13,1)),(at(55,16,3),at(55,16,1))]) && !maybe(&trail,[blessings[0]]))
    precondition(!maybe(&trail,[(at(55,13,2),at(55,13,1)),(at(55,16,2),at(55,16,1))]) && trail.place == at(1,7,9))
    precondition(maybe(&trail,blessings.reversed()) && trail.place == at(55,13,4))
    // Un mot certain ailleurs attend sa confirmation : une proposition ne la remplace pas.
    precondition(!sure(&trail,at(71,1,1)) && !maybe(&trail,[(at(67,3,4),at(67,3,2)),(at(67,9,4),at(67,9,2))]) && trail.place == at(55,13,4))
    precondition(sure(&trail,at(71,1,2)) && trail.place == at(71,1,2))
    var clock = RecitationClock()
    clock.heard(at:100)
    precondition(!clock.expired(at:107.9,after:8) && clock.expired(at:108,after:8) && !clock.expired(at:129.9) && clock.expired(at:130))

    // Toute la phrase française est couverte, dans l’ordre, sans trou ni morceau vide.
    var pieces = 0
    for chapter in 1...114 {
        let book = try corpus.read(chapter)
        for verse in book.verses {
            let parts = corpus.frenchParts(of:verse,in:chapter)
            var end = 0
            for (i,part) in parts.enumerated() {
                precondition(part.range.location == end && part.range.length > 0 && verse.words.indices.contains(part.index))
                precondition(i == 0 || parts[i-1].index != part.index)
                end += part.range.length
            }
            precondition(end == verse.meaning.utf16.count)
            for w in verse.words.indices {
                guard let own = corpus.frenchRange(at:Position(chapter:chapter,verse:verse.id,index:w),in:verse) else { continue }
                // Un mot récité allume toujours sa propre traduction.
                for part in parts where part.range.location < NSMaxRange(own) && NSMaxRange(part.range) > own.location {
                    precondition(part.index <= w)
                }
            }
            pieces += parts.count
        }
    }
    print("OK — traduction en direct, suite, sauts, propositions, écoute neuve, basmala, refrains et \(pieces) morceaux de français")
}

do {
    // Suivre une autre voix ou un Moushaf papier ne perd jamais sa propre lecture.
    let name = "Lafzya-Visite-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName:name)!
    defer { defaults.removePersistentDomain(forName:name) }
    let r = try Reader(corpus:corpus,defaults:defaults)
    let mine = Position(chapter:18,verse:10,index:2), heard = Position(chapter:67,verse:2,index:0)
    r.open(18,at:mine)
    precondition(r.home == nil && r.homePage == r.page)
    r.beginVisit()
    r.select(heard,focusWord:true)
    precondition(r.position == heard && r.focusedWord(following:false) == heard)
    precondition(r.home == mine && r.homePage == corpus.mushaf.page(of:mine) && r.homePage != r.page && r.recent.first == mine)
    // L’app fermée pendant la visite rouvre sur la lecture.
    let reopened = try Reader(corpus:corpus,defaults:defaults)
    precondition(reopened.position == mine && reopened.home == nil)
    r.endVisit()
    r.beginVisit()
    r.select(Position(chapter:36,verse:1,index:0))
    precondition(r.home == mine)
    r.panel = .home
    r.returnHome()
    precondition(r.position == mine && r.home == nil && r.homePage == r.page && r.panel == .home)
    r.panel = nil
    r.returnHome()
    precondition(r.position == mine)
    // Toucher un mot de la page visitée n’engage à rien : on peut toujours revenir.
    r.beginVisit()
    r.select(Position(chapter:67,verse:3,index:1))
    r.endVisit()
    r.select(heard,focusWord:true)
    precondition(r.home == mine && r.position == heard && r.focusedWord(following:false) == heard)
    let waiting = try Reader(corpus:corpus,defaults:defaults)
    precondition(waiting.position == mine)
    // Rester sur la page visitée en fait sa lecture. La précédente reste dans les récentes.
    r.stayHere()
    precondition(r.home == nil && r.position == heard && Array(r.recent.prefix(2)) == [heard,mine])
    let adopted = try Reader(corpus:corpus,defaults:defaults)
    precondition(adopted.position == heard && adopted.recent[1] == mine)
    // Tourner la page après une visite aussi.
    r.beginVisit()
    r.select(mine)
    r.endVisit()
    precondition(r.homePage != r.page)
    r.goToPage(r.page + 1)
    precondition(r.home == nil && r.homePage == r.page && r.position.chapter == 18 && r.recent[1] == heard)
    precondition(r.recent.filter { $0.chapter == 18 }.count == 1)
    // Un test parcourt d’autres pages : la visite en cours et la lecture se retrouvent ensuite, sans trace.
    r.beginVisit()
    r.select(heard)
    r.endVisit()
    let kept = r.home, before = r.recent
    r.beginVisit()
    r.selectInPanel(Position(chapter:111,verse:1,index:0))
    r.selectInPanel(Position(chapter:2,verse:5,index:0))
    r.selectInPanel(heard)
    r.endVisit()
    precondition(kept != nil && r.home == kept && r.position == heard && r.recent == before)
    r.returnHome()
    // Sans visite en cours, le test rend simplement la lecture.
    let start = r.position
    r.beginVisit()
    r.selectInPanel(heard)
    r.selectInPanel(start)
    r.endVisit()
    precondition(r.home == nil && r.position == start && r.recent == before)
    // Une visite restée sur la même page n’a rien à rendre.
    let spot = r.position, near = corpus.mushaf.pages[r.page-1].last!.position
    r.beginVisit()
    r.select(near)
    precondition(r.home == spot && near != spot)
    r.endVisit()
    precondition(r.home == nil && r.position == near)
    print("OK — lecture gardée pendant une visite, retour, page adoptée et sourates récentes")
}

do {
    // Moushaf papier : des photos simulées d’une édition qui n’est pas celle de l’app.
    let folder = URL(fileURLWithPath:"Lafzya/Corpus",isDirectory:true)
    let index = try PageIndex(Data(contentsOf:folder.appendingPathComponent("empreintes.bin"),options:.mappedIfSafe))
    precondition(index.sheets == 3 * 604 && (0..<index.sheets).allSatisfy { index.points(of:$0).count >= 40 })
    precondition((try? PageIndex(Data(repeating:7,count:4096))) == nil)
    func image(_ name:String,_ width:Int = 540,_ height:Int = 960) throws -> GrayImage {
        let file = try Data(contentsOf:URL(fileURLWithPath:"Tests/Papier/\(name).pgm"))
        return GrayImage(width:width,height:height,pixels:[UInt8](file.suffix(width * height)))
    }
    let layouts = try Edition.allCases.map { try Mushaf.regions(of:$0,in:folder) }
    precondition(layouts.allSatisfy { $0.count == 604 })
    // Les pages 387 et 388 telles qu’elles sont imprimées dans les trois éditions.
    let size = PagePrint.width * PagePrint.height, strip = try image("imprimees",PagePrint.width,6 * PagePrint.height)
    let prints = Dictionary(uniqueKeysWithValues:(0..<6).map { k -> (Int,PagePrint) in
        let sheet = k / 2 * 604 + 386 + k % 2, page = sheet % 604 + 1
        let paper = GrayImage(width:PagePrint.width,height:PagePrint.height,pixels:Array(strip.pixels[(k * size)..<((k + 1) * size)]))
        return (sheet,PagePrint(paper,layouts[k / 2][page - 1],page:page))
    })
    let layout = layouts[Edition.allCases.firstIndex(of:.madani1405)!]
    let right = try image("page-387"), open = try image("pages-387-388"), hand = try image("doigt-388")
    let blank = GrayImage(width:540,height:960,pixels:[UInt8](repeating:140,count:540 * 960))
    // Les couleurs du doigt, rangées par cases de quatre points. Les autres photos sont en noir et blanc.
    let cells = try image("doigt-388-couleurs",270,240).pixels
    var color = [UInt8](repeating:0,count:960 * 1080)
    for i in color.indices {
        let row = i / 1080 / 4, cell = i % 1080 / 8
        color[i] = cells[row * 270 + cell * 2 + i % 2]
    }
    let gray = Tint(light:right,color:[UInt8](repeating:128,count:960 * 1080),stride:1080), warm = Tint(light:hand,color:color,stride:1080)
    precondition(gray.values.allSatisfy { $0 == 1 } && warm.values.max()! > 1.2)

    var reader = PaperReader(index) { prints[$0] }
    let nothing = reader.read(blank,gray)
    precondition(PaperShot(blank).map.points.isEmpty && nothing.looks.isEmpty && nothing.word == nil)
    // Un mot touché à l’écran, puis plus rien tant que rien ne change.
    let first = Spot(238,185.2), second = Spot(169.8,225.5), word = layout[386][32].position
    reader.touch(first)
    let one = reader.read(right,gray)
    precondition(one.word == word && one.looks[0].page == 387 && Edition.allCases[one.looks[0].sight.edition] == .madani1405)
    precondition(one.looks[0].word(at:Spot(20,940)) == nil && one.looks[0].outline(of:.start).isEmpty)
    // Le contour du mot entoure bien son centre sur la photo.
    let ring = one.looks[0].outline(of:word), middle = ring.reduce(Spot(),+) / Double(ring.count) - Spot(243.7,172.5)
    precondition(ring.count == 10 && middle.square < 25)
    let again = reader.read(right,gray)
    precondition(again.word == nil && again.looks[0].page == 387)
    // Livre ouvert : le mot touché sur la page de gauche, sans parcourir de nouveau tout le Moushaf.
    reader.touch(second)
    let two = reader.read(open,gray)
    precondition(two.word == layout[387][36].position && two.looks.contains { $0.page == 388 })
    // Le doigt traverse la page de droite pour montrer un mot de celle de gauche. Il compte à la troisième image.
    let shown = (0..<5).map { _ in reader.read(hand,warm).word }
    precondition(shown == [nil,nil,layout[387][64].position,nil,nil])
    // Un mot touché à l’écran reste choisi, même si un pouce tient la page. Le doigt compte de nouveau une fois retiré.
    var holding = PaperReader(index) { prints[$0] }
    let pages = holding.read(hand,warm).looks, chosen = layout[387][20].position, spots = pages.flatMap { $0.outline(of:chosen) }
    holding.touch(spots.reduce(Spot(),+) / Double(spots.count))
    precondition(holding.read(hand,warm).word == chosen && (0..<5).allSatisfy { _ in holding.read(hand,warm).word == nil })
    precondition((0..<3).allSatisfy { _ in holding.read(hand,gray).word == nil })
    precondition((0..<3).map { _ in holding.read(hand,warm).word } == [nil,nil,layout[387][64].position])
    // Un doigt peint sur une photo : des taches unies et arrondies, sans lettres, plus ou moins rouges.
    typealias Blob = (x:Double,y:Double,wide:Double,tall:Double,rise:UInt8)
    func painted(_ paper:GrayImage,_ blobs:Blob...,shade:UInt8 = 150,shadow:Blob? = nil) -> (light:GrayImage,tint:Tint) {
        painted(paper,blobs,shade:shade,shadow:shadow)
    }
    func painted(_ paper:GrayImage,_ blobs:[Blob],shade:UInt8 = 150,shadow:Blob? = nil) -> (light:GrayImage,tint:Tint) {
        var light = paper, tones = [UInt8](repeating:128,count:960 * 1080)
        let layers = (shadow.map { [($0,UInt8(90))] } ?? []) + blobs.map { ($0,shade) }
        for (b,shade) in layers {
            for i in light.pixels.indices {
                let across = (Double(i % 540) - b.x) / b.wide, along = (Double(i / 540) - b.y) / b.tall
                if across * across + along * along < 1 { light.pixels[i] = shade; tones[i / 540 * 1080 + i % 540 * 2 + 1] = 128 + b.rise }
            }
        }
        return (light,Tint(light:light,color:tones,stride:1080))
    }
    // La page de gauche seule, tenue par un pouce qui mord sur la dernière ligne.
    var alone = open
    for i in alone.pixels.indices where i % 540 > 300 { alone.pixels[i] = 60 }
    let thumb = painted(alone,(120,800,34,90,27))
    var pointer = PaperReader(index) { prints[$0] }
    let bitten = (0..<4).map { _ in pointer.read(thumb.light,thumb.tint) }
    precondition(bitten.allSatisfy { $0.looks.map(\.page) == [388] } && bitten.filter { $0.word != nil }.count == 1 && bitten[2].word != nil)
    // Après un mot touché à l’écran, le pouce déjà là quand la page suivante apparaît ne montre rien. Retiré puis reposé, il compte.
    var keeper = PaperReader(index) { prints[$0] }
    keeper.touch(first)
    precondition(keeper.read(right,gray).word == word && keeper.read(blank,gray).looks.isEmpty)
    precondition((0..<5).allSatisfy { _ in keeper.read(thumb.light,thumb.tint).word == nil })
    precondition((0..<3).allSatisfy { _ in keeper.read(alone,gray).word == nil })
    precondition((0..<3).map { _ in keeper.read(thumb.light,thumb.tint).word } == [nil,nil,bitten[2].word])
    // Un doigt qui entre loin dans la nouvelle page, lui, montre un mot.
    let entering = painted(alone,(120,760,34,200,27))
    var turner = PaperReader(index) { prints[$0] }
    turner.touch(first)
    precondition(turner.read(right,gray).word == word && turner.read(blank,gray).looks.isEmpty)
    precondition((0..<4).compactMap { _ in turner.read(entering.light,entering.tint).word }.count == 1)
    // Un doigt très pâle posé dans la marge ne cache aucune lettre : il n’est reconnu qu’après avoir été vu sur le texte.
    let pale = painted(right,(300,760,36,200,6),shade:190), margin = painted(right,(300,832,36,90,6),shade:190)
    var shy = PaperReader(index) { prints[$0] }
    precondition((0..<4).allSatisfy { _ in shy.read(margin.light,margin.tint).word == nil })
    precondition((0..<3).compactMap { _ in shy.read(pale.light,pale.tint).word }.count == 1)
    let low = (0..<3).compactMap { _ in shy.read(margin.light,margin.tint).word }
    precondition(low.count == 1 && prints[2 * 604 + 386]!.words.suffix(9).contains(low[0]))
    // Posé sous la dernière ligne, un doigt la montre. L’ongle est presque aussi pâle que le papier : la peau, plus bas, le fait reconnaître.
    // Encore plus bas, le doigt tient seulement le livre.
    let nail = painted(right,(300,832,36,90,27),(300,770,28,28,10)), lower = painted(right,(300,856,36,90,27))
    for (shot,words) in [(nail,low),(lower,[])] {
        var fresh = PaperReader(index) { prints[$0] }
        precondition((0..<4).compactMap { _ in fresh.read(shot.light,shot.tint).word } == words)
    }
    // Un peu moins pâle, il se reconnaît aussitôt à sa largeur. Une tache plus large de la même couleur n’est pas un doigt.
    for (wide,words) in [(36.0,low),(80,[]),(170,[])] {
        let shot = painted(right,(300,832,wide,90,8),shade:190)
        var fresh = PaperReader(index) { prints[$0] }
        precondition((0..<4).compactMap { _ in fresh.read(shot.light,shot.tint).word } == words,"largeur \(wide)")
    }
    // Sur le côté de la page, la même tache pâle, sans aucune lettre disparue, n’est pas un doigt non plus.
    let beside = painted(right,(505,420,40,20,8),shade:190)
    precondition(Finger(PaperShot(beside.light),beside.tint,on:one.looks[0]) == nil)
    // L’ombre du doigt rougit un peu le papier : elle ne déplace pas son bout.
    let bare = painted(right,(300,700,34,160,14),shade:190), shaded = painted(right,(300,700,34,160,14),shade:190,shadow:(270,690,60,190,5))
    let bareTip = Finger(PaperShot(bare.light),bare.tint,on:one.looks[0])!.tip, shadedTip = Finger(PaperShot(shaded.light),shaded.tint,on:one.looks[0])!.tip
    precondition((bareTip - shadedTip).square < 100,"ombre \(bareTip) \(shadedTip)")
    // Un doigt court, sous la dernière ligne, penche comme un long : son bout est du côté où il va.
    for side in [-1.0,1] {
        let leans = [690.0,780].map { y -> Double in
            let slanted = painted(right,(0..<20).map { step in (300 - side * Double(step) * 14,y + Double(step) * 14,34,34,27) as Blob })
            return Finger(PaperShot(slanted.light),slanted.tint,on:one.looks[0])!.tip.x - one.looks[0].sight.onPage(Spot(300,y)).x
        }
        precondition(leans[0] * side > 4 && abs(leans[1] - leans[0]) < 4,"penché \(side) \(leans)")
    }
    // Un pouce posé à plat au bord de la page la tient : il ne montre rien avant d’avancer ou de glisser. Un doigt posé ensuite, lui, montre un mot.
    let holder = painted(right,(500,420,70,34,27)), helped = painted(right,(500,420,70,34,27),(250,700,34,200,27))
    for moved in [painted(right,(460,420,110,34,27)),painted(right,(500,550,70,34,27))] {
        var held = PaperReader(index) { prints[$0] }
        precondition((0..<5).allSatisfy { _ in held.read(holder.light,holder.tint).word == nil })
        precondition((0..<4).compactMap { _ in held.read(helped.light,helped.tint).word }.count == 1)
        precondition((0..<5).allSatisfy { _ in held.read(holder.light,holder.tint).word == nil })
        precondition((0..<4).compactMap { _ in held.read(moved.light,moved.tint).word }.count == 1)
    }
    // Retiré puis reposé ailleurs, il la tient toujours. Un doigt posé à plat juste après un autre, lui, montre un mot.
    let moved = painted(right,(500,550,70,34,27))
    var laid = PaperReader(index) { prints[$0] }
    precondition((0..<4).allSatisfy { _ in laid.read(holder.light,holder.tint).word == nil } && (0..<4).allSatisfy { _ in laid.read(right,gray).word == nil })
    precondition((0..<5).allSatisfy { _ in laid.read(moved.light,moved.tint).word == nil } && (0..<4).allSatisfy { _ in laid.read(right,gray).word == nil })
    precondition((0..<4).compactMap { _ in laid.read(helped.light,helped.tint).word }.count == 1 && laid.read(right,gray).word == nil)
    precondition((0..<4).compactMap { _ in laid.read(moved.light,moved.tint).word }.count == 1)
    precondition((0..<4).allSatisfy { _ in laid.read(right,gray).word == nil } && (0..<5).allSatisfy { _ in laid.read(holder.light,holder.tint).word == nil })
    // Un doigt à plat qui avance loin sur la page montre un mot dès le début.
    let deep = painted(right,(460,420,110,34,27))
    var flat = PaperReader(index) { prints[$0] }
    precondition((0..<4).compactMap { _ in flat.read(deep.light,deep.tint).word }.count == 1)
    // Un doigt qui tremble entre deux mots garde celui qu’il vient de montrer.
    let steady = one.looks[0], row = (0..<40).map { step -> (shot:(light:GrayImage,tint:Tint),finger:Finger) in
        let shot = painted(right,(250 + Double(step),700,30,160,27))
        return (shot,Finger(PaperShot(shot.light),shot.tint,on:steady)!)
    }
    let pairs = row.indices.flatMap { a in row.indices.map { (a,$0) } }.filter { a, b in
        let from = steady.printed.word(at:row[a].finger.aim), gap = row[a].finger.tip - row[b].finger.tip
        return gap.square < 100 && from != nil && steady.printed.word(at:row[b].finger.aim,keeping:from) != from
    }
    precondition(!pairs.isEmpty)
    var calm = PaperReader(index) { prints[$0] }
    precondition((0..<3).map { _ in calm.read(row[pairs[0].0].shot.light,row[pairs[0].0].shot.tint).word }.last! != nil)
    precondition((0..<4).allSatisfy { _ in calm.read(row[pairs[0].1].shot.light,row[pairs[0].1].shot.tint).word == nil })
    // Hors de la partie visible à l’écran, il ne montre rien. Sans couleur non plus.
    for (tint,seen) in [(warm,false),(gray,true)] {
        var other = PaperReader(index) { prints[$0] }
        let reads = (0..<4).map { _ in other.read(hand,tint,shows:{ _ in seen }) }
        precondition(reads.allSatisfy { !$0.looks.isEmpty && $0.word == nil })
    }
    // L’ombre d’une main sur la moitié de la page n’empêche pas de la lire.
    var shade = right
    for i in shade.pixels.indices where i % 540 > 270 { shade.pixels[i] = UInt8(Double(shade.pixels[i]) * 0.3) }
    var dark = PaperReader(index) { prints[$0] }
    dark.touch(first)
    precondition(dark.read(shade,gray).word == word)
    // La page perdue de vue est oubliée à la quatrième image.
    let finder = PageFinder(index:index) { prints[$0] }, empty = PaperShot(blank)
    var tracker = PageTracker(finder)
    precondition(tracker.look(PaperShot(right)).first?.page == 387)
    for _ in 0..<3 { precondition(tracker.look(empty).isEmpty && tracker.sheet != nil) }
    precondition(tracker.look(empty).isEmpty && tracker.sheet == nil)
    // Une autre page n’est jamais confirmée par son encre, et rien n’est sûr sans page imprimée.
    precondition(finder.look(for:387,by:[387],in:PaperShot(right)) == nil && PageFinder(index:index) { _ in nil }.find(PaperShot(right)) == nil)
    // Entre deux mots, celui déjà montré reste. Bien au milieu du suivant, il change.
    let line = prints[2 * 604 + 386]!, k = (0..<line.frames.count - 1).first { line.frames[$0].midY == line.frames[$0 + 1].midY && line.frames[$0 + 1].width > 40 }!
    let left = line.frames[k + 1], edge = Spot(Double(left.maxX) - 1,Double(left.midY)), center = Spot(Double(left.midX),Double(left.midY))
    precondition(line.word(at:edge) == line.words[k + 1] && line.word(at:edge,keeping:line.words[k]) == line.words[k])
    precondition(line.word(at:center,keeping:line.words[k]) == line.words[k + 1] && line.word(at:Spot(-40,300)) == nil)
    #if canImport(CoreGraphics)
    // Les pages dessinées par iOS ont leurs lettres à la même place que celles de l’index.
    let drawn = PagePrints(folder)!, scale = 450 / Double(PagePrint.width)
    let square = Projection(m:[scale,0,scale / 2,0,scale,scale / 2,0,0,1])
    for (sheet,paper) in prints {
        let page = drawn.page(sheet)!, sight = PageSight(sheet:sheet,anchor:sheet,support:0,toPage:square,toPhoto:square.inverse!,marks:[])
        var same = 0
        for frame in paper.frames {
            guard let found = PageFinder.compare(frame,sight,page.ink,paper.ink) else { continue }
            let gap: Spot = square.apply(found.place) - Spot(Double(frame.midX),Double(frame.midY))
            if found.agreement > 0.8 && gap.square < 4 { same += 1 }
        }
        precondition(page.words == paper.words && same > paper.frames.count * 9 / 10)
    }
    #endif

    // Un mot compte quand il reste montré. Retirer le doigt permet de montrer de nouveau le même.
    var finger = Pointing<Position>()
    precondition(finger.see(word) == nil && finger.see(word) == nil && finger.see(word) == word && finger.see(word) == nil)
    precondition(finger.see(.start) == nil && finger.see(word) == nil && finger.see(word) == nil && finger.see(word) == nil)
    precondition(finger.see(nil) == nil && finger.current == word && finger.see(nil) == nil && finger.see(nil) == nil && finger.current == nil)
    precondition(finger.see(word) == nil && finger.see(word) == nil && finger.see(word) == word)
    precondition((0..<3).map { _ in finger.see(.start) } == [nil,nil,.start])
    // De l’image à l’écran et retour, sur un petit et un grand iPhone.
    for size in [CGSize(width:375,height:343),CGSize(width:402,height:550),CGSize(width:440,height:632)] {
        let frame = PaperFrame(size:size)
        let center = frame.onScreen(Spot(270,480))
        precondition(abs(center.x - size.width / 2) < 0.001 && abs(center.y - size.height / 2) < 0.001)
        let back = frame.onImage(frame.onScreen(first)) - first
        precondition(back.square < 1e-9 && frame.shows(Spot(270,480)) && !frame.shows(Spot(270,4)))
    }
    // Réduire l’image de moitié ignore le reste de chaque ligne.
    let grid: [UInt8] = [10,20,30,40,99, 30,40,50,60,99, 0,0,255,255,99, 0,1,255,255,99]
    precondition(GrayImage(halving:grid,width:4,height:4,stride:5).pixels == [25,45,0,255])
    print("OK — Moushaf papier, \(index.count) empreintes, page, mot, livre ouvert, doigt, ombre et cadrage")
}

do {
    // La recherche : ce qui est tapé n’est presque jamais écrit exactement comme dans l’app.
    let index = SearchIndex(file: URL(fileURLWithPath: "Lafzya/Corpus/recherche.sqlite"))
    final class Box: @unchecked Sendable { var result: Result<SearchAnswer, Error>? }
    func search(_ query: String, _ limit: Int = 500) -> SearchAnswer {
        let box = Box(), done = DispatchSemaphore(value: 0)
        Task.detached {
            do { box.result = .success(try await index.search(query, limit: limit)) } catch { box.result = .failure(error) }
            done.signal()
        }
        done.wait()
        return try! box.result!.get()
    }
    func verses(_ query: String) -> [Int] { search(query).verses.hits.map { $0.position.key } }
    func words(_ query: String) -> [String] { search(query).words.hits.map { $0.position.id } }
    func bold(_ query: String, _ key: Int) -> [String] {
        let answer = search(query), text = answer.verses.hits.first { $0.position.key == key }!.meaning
        return Spelling.marks(answer.found, in: text).map { String(text[$0]) }
    }

    // Le français : singulier et pluriel, expression exacte d’abord, mots dans le désordre, mot en cours de frappe.
    let rain = search("PLUIE")
    precondition(rain.words.count == 22 && rain.verses.count == 21 && rain.note == nil && !rain.spoken)
    precondition(rain.verses.hits.contains { $0.position.key == 71011 } && rain.words.hits.contains { $0.position.id == "71:11:3" || $0.position.key == 71011 })
    precondition(bold("pluie", 71011) == ["pluies"] && bold("PLUIES", 2022).contains("pluie"))
    precondition(verses("des pluies").prefix(2) == [11052, 71011] && verses("des pluies").count == 21)
    precondition(verses("cheval") == verses("chevaux") && verses("cheval").contains(16008) && search("cheval").note == nil)
    precondition(verses("pharaons") == verses("pharaon") && search("pharaons").note == nil && verses("ciel").contains(21104) && verses("cieux").contains(2022))
    precondition(verses("patience prière") == [31017] && verses("prière patience") == [31017])
    let day = search("le jour dernier").verses.hits.map { " \(LocalSearch.fold($0.meaning)) ".contains(" le jour dernier ") }
    precondition(day.first == true && day.last == false && day == day.filter { $0 } + day.filter { !$0 })
    precondition(verses("ne tuez pas vos enfants").first == 6151 && bold("ne tuez pas vos enfants", 17031) == ["tuez", "enfants"])
    let typing = search("miséric")
    precondition(typing.note == nil && typing.found.contains("misericorde") && typing.verses.count >= verses("miséricorde").count)
    let page = search("Allah", 14)
    precondition(page.verses.hits.count == 14 && page.words.hits.count == 14 && page.verses.count > 1500 && page.words.count > 2500)

    // Une faute de frappe est corrigée et annoncée ; un mot inconnu ne donne rien.
    let bee = search("abeile")
    precondition(bee.verses.hits.first?.position.key == 16068 && bee.note?.contains("« abeilles\u{A0}»") == true && search("abeille").note == nil)
    precondition(search("mizericorde").note?.contains("« miséricorde\u{A0}»") == true && search("égipte").note?.contains("Égypte") == true)
    precondition(verses("mizerricorde") == verses("mizericorde") && verses("abbeile").isEmpty)
    for query in ["zzzzqq", "genoux", "a", "", "  ", "?"] {
        let none = search(query)
        precondition(none.words.count == 0 && none.verses.count == 0 && none.note == nil, query)
    }
    let near = search("voyage nocturne mosquée")
    precondition(near.verses.hits.map(\.position.key) == [17001] && near.note?.hasPrefix("Aucun verset") == true)
    precondition(verses("noé arche déluge") == [29014, 11042, 17003] && search("adorateurs zzzzqq feu").verses.count == 0)
    precondition(search("adorateurs du feu").verses.count == 0)

    // L’arabe tel qu’on le tape aujourd’hui, avec ou sans ce qui est collé devant le mot.
    precondition(words("السماء").contains("71:11:2") && words("سماء").contains("71:11:2") && words("سماء").first == "41:12:9")
    precondition(words("الصلاة").count == 67 && Set(words("صلاة")) == Set(words("الصلاة")) && words("ٱلصَّلَوٰةَ") == words("الصلاة"))
    precondition(words("العالمين").first == "1:2:4" && words("الليل").count == 74 && words("إبراهيم").first == "2:124:3")
    precondition(words("داوود") == words("داود") && words("داود").count == 15 && words("يسألونك").contains("2:189:1"))
    precondition(words("الرحمان") == words("الرحمن") && words("ص") == ["38:1:1"] && words("النبيين").contains("2:61:52"))
    precondition(verses("بسم الله الرحمن الرحيم") == [1001, 27030] && search("بسم الله").words.count == 0)
    precondition(verses("من يتوكل على الله") == [8049, 65003] && verses("ربنا آتنا").contains(2201) && verses("حمن الرحيم").isEmpty)
    let land = verses("في الأرض")
    precondition(land.count == Set(land).count && land == land.sorted() && land.contains(5032) && land.count == 174)
    let ask = search("يسألون").words.hits.map { Spelling.bones($0.arabic) }
    precondition(ask.count == 5 && ask.allSatisfy { $0.suffix(5) == Spelling.bones("يسألون")[...] } && words("المتوكل").count == 4)

    // L’arabe en lettres latines, seulement quand le mot n’existe pas en français.
    let sabr = search("sabr")
    precondition(sabr.spoken && sabr.words.count == 14 && sabr.words.hits.contains { $0.position.id == "2:45:2" } && sabr.verses.count == 0)
    precondition(search("salat").spoken && search("salat").verses.count == 76 && words("salat").contains("2:3:5") && words("salah").contains("2:3:5"))
    precondition(words("rahmah") == words("rahma") && words("sourah") == words("sura") && words("jannah").count == 66 && words("jannat").count == 135)
    precondition(!search("patience").spoken && !search("coran").spoken && !search("peine").spoken && search("dhikr").verses.count == 1)
    precondition(words("chaytane") == words("shaytan") && words("shaytan").count == 70 && words("al hamd") == words("hamd") && words("alhamd") == words("hamd"))
    precondition(!words("qalb").contains { $0.hasPrefix("7:176:") } && words("kalb").contains { $0.hasPrefix("7:176:") } && words("qalb").contains { $0.hasPrefix("50:37:") })
    precondition(words("ihdina").first == "1:6:1" && words("rahma").contains { $0.hasPrefix("3:107:") } && words("dhikr") == words("zikr"))
    precondition(words("annas").contains("114:1:4") && words("achchams").contains("81:1:2") && words("alhaqq").contains { $0.hasPrefix("2:71:") })
    precondition(words("kitab").count == 238 && words("mouminine").count == 130 && !words("taqwa").isEmpty && !words("akhira").isEmpty)

    // Une place donnée directement, de toutes les façons courantes.
    let cave = Position(chapter: 18, verse: 1, index: 0)
    func places(_ query: String) -> [String] { corpus.landings(query, at: cave).list.map { "\($0.position.chapter):\($0.position.verse)" } }
    for query in ["71:15", " 71: 15", "71 15", "71.15", "71/15", "71-15", "٧١:١٥", "s71v15", "sourate 71 verset 15", "Sourate Noé verset 15", "Noé 15",
                  "nouh 15", "71:15-20", "71:15 à 20"] { precondition(places(query) == ["71:15"], query) }
    for query in ["al baqara 255", "bakara:255", "la vache 255", "trône", "ayat al kursi", "ayatoul koursi", "Verset du Trône"] {
        precondition(places(query) == ["2:255"], query)
    }
    precondition(places("verset 15") == ["18:15"] && places("verset de la lumière") == ["24:35"] && places("lumière").isEmpty)
    precondition(places("p. 570") == places("page 570") && places("page 570").count == 1 && places("15").count == 2 && places("120").count == 1)
    precondition(places("juz amma") == ["78:1"] && places("juz' 3") == ["2:253"] && places("hizb 5") == ["2:253"] && places("hizb 60").count == 1)
    for query in ["71:", "71:11:1", "1:0", "pluie", "sourate 71", "0", "ouverture 3", "京京京京京京", "兆億 京京京京"] { precondition(places(query).isEmpty, query) }
    for (query, hint) in ["71:29": "Nuh a 28 versets.", "115:1": "Le Coran a 114 sourates.", "700": "Le Moushaf a 604 pages.", "hizb 61": "Le Coran a 60 hizb."] {
        precondition(corpus.landings(query, at: cave).hint == hint && places(query).isEmpty, query)
    }

    // Les noms des sourates, malgré l’article, l’orthographe ou une faute.
    func chapters(_ query: String) -> [Int] { corpus.chapterList(descending: false, query: query).map(\.id) }
    for (query, id) in ["yassine": 36, "ya sin": 36, "Bakara": 2, "noe": 71, "sourate 71": 71, "الفاتحه": 1, "بقرة": 2, "moulk": 67, "ar-rahman": 55, "maryam": 19,
                        "mariam": 19, "abeille": 16, "youssef": 12, "vachee": 2] { precondition(chapters(query) == [id], query) }
    precondition(chapters("fatia").contains(1) && chapters("sourate").count == 114 && chapters("zzzzqq").isEmpty)
    for (query, id) in ["yassine": 36, "yasin": 36, "moulk": 67, "Bakara": 2, "nour": 24, "الفاتحه": 1, "sourate noé": 71] {
        precondition(corpus.chapters.filter { $0.matches(query) }.map(\.id) == [id], query)
    }
    precondition(corpus.closeChapters("nas").isEmpty && corpus.chapters.filter { $0.matches("fatia") }.isEmpty)
    print("OK — recherche en français, en arabe et en lettres latines, fautes de frappe, références et noms de sourates.")
}

do {
    // Les exercices de vocabulaire : une bonne réponse, trois mauvaises que rien ne permet de défendre.
    struct Draw: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }
    let name = "Lafzya-Exercices-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }
    let dir = URL(fileURLWithPath: "Lafzya/Corpus", isDirectory: true)
    let w = Learning(defaults: defaults, directory: dir), roots = Roots(directory: dir)!
    var draw = Draw(state: 11)
    func make(_ p: Position, _ turn: Int, _ base: Roots? = roots) -> WordExercise {
        WordExercise.make(p, turn: turn, corpus: corpus, learning: w, roots: base, using: &draw)
    }
    func word(_ p: Position) -> Word { try! corpus.read(p.chapter).verse(p.verse).words[p.index] }

    let clothing = Position(chapter: 78, verse: 10, index: 2)
    precondition((0...6).map { make(clothing, $0).kind } == [.card, .meaning, .gap, .card, .meaning, .gap, .card])
    precondition(make(clothing, 1, nil).kind == .card && make(clothing, 0).choices.isEmpty)
    // Sans sens propre, un mot garde sa carte : « dans », « il était », « quand ». Un mot-outil aussi : « sauf ».
    for id in [Position(chapter: 2, verse: 10, index: 0), Position(chapter: 28, verse: 81, index: 14), Position(chapter: 9, verse: 92, index: 3),
               Position(chapter: 2, verse: 9, index: 6)] {
        precondition(make(id, 1).kind == .card && make(id, 2).kind == .card, id.id)
    }
    precondition(WordExercise.window(20, around: 10) == 5..<16 && WordExercise.window(3, around: 0) == 0..<3)
    // « Le plus honorable » et « l’honneur » se suivent dans le même verset et viennent d’une même racine : jamais ensemble.
    let honour = roots.entry(at: Position(chapter: 63, verse: 8, index: 10))!
    var offered = Set<Position>()
    for _ in 0..<60 {
        let choices = make(Position(chapter: 63, verse: 8, index: 6), 1).choices
        offered.formUnion(choices.map(\.position))
        precondition(choices.count == 4 && choices.filter { roots.entry(at: $0.position)?.root == honour.root }.count == 1)
    }
    precondition(offered.count > 12)
    precondition(WordExercise.senses("Et (les) croyants, (étant) avec eux") == ["croy"] && WordExercise.senses("il était").isEmpty)

    let all = corpus.mushaf.pages.flatMap { $0.map(\.position) }.filter { $0.verse > 0 && !w.isFunctionWord($0) }
    var places = [Int](repeating: 0, count: 4), alike = 0, linked = 0, made = 0
    for n in 0..<240 {
        let p = n < 60 ? all[all.count - 1 - n * 3] : all.randomElement(using: &draw)!
        let turn = 1 + n % 2, exercise = make(p, turn)
        guard exercise.kind != .card else { continue }
        made += 1
        let entry = roots.entry(at: p)!, known = roots.meanings(of: entry.lemma).map(WordExercise.senses).reduce(Set()) { $0.union($1) }
        precondition(exercise.kind.rawValue == turn && exercise.position == p && exercise.choices.count == 4)
        precondition(Set(exercise.choices.map(\.french)).count == 4 && Set(exercise.choices.map(\.arabic)).count == 4)
        places[exercise.choices.firstIndex { $0.position == p }!] += 1
        let words = try corpus.read(p.chapter).verse(p.verse).words
        let around = WordExercise.window(words.count, around: p.index).map { Roots.Form(words[$0].arabic).text }
        precondition(Set(exercise.choices.map { roots.entry(at: $0.position)!.lemma.id }).count == 4, p.id)
        var seen = Set<Substring>()
        for choice in exercise.choices where choice.position != p {
            let other = roots.entry(at: choice.position)!, senses = WordExercise.senses(choice.french)
            precondition(w.category(choice.position) == w.category(p) && other.lemma.id != entry.lemma.id, p.id)
            precondition(other.root == nil || other.root != entry.root, p.id)
            precondition(choice.french == word(choice.position).heading && abs(choice.position.chapter - p.chapter) <= 5)
            precondition(!senses.isEmpty && senses.isDisjoint(with: known) && senses.isDisjoint(with: seen), p.id)
            precondition(roots.meanings(of: other.lemma).allSatisfy { WordExercise.senses($0).isDisjoint(with: known) }, p.id)
            precondition(exercise.kind == .meaning || !around.contains(choice.arabic), p.id)
            seen.formUnion(senses)
            if word(p).french.hasPrefix("et ") {
                linked += 1
                if choice.french.lowercased().hasPrefix("et ") { alike += 1 }
            }
        }
    }
    precondition(made > 200 && places.allSatisfy { $0 > made / 8 } && linked > 20 && alike * 2 > linked, "\(made) \(places) \(alike)/\(linked)")

    // L’exercice dépend du nombre de réponses déjà données. En série libre, il change d’une carte à l’autre.
    precondition(w.varied && w.answers(clothing) == 0)
    w.grade(clothing, .again)
    w.grade(clothing, .good)
    precondition(w.answers(clothing) == 2)
    w.undo()
    precondition(w.answers(clothing) == 1)
    w.varied = false
    precondition(!Learning(defaults: defaults, directory: dir).varied)
    var free = WordRound([all[0], all[1], all[3]], free: true)
    var turns = [free.turn]
    for grade in [Grade.good, .again, .good] { free.answer(grade, learning: w); turns.append(free.turn) }
    precondition(turns == [1, 2, 3, 3] && free.retrying && free.current == all[1])
    free.answer(.good, learning: w)
    precondition(free.turn == 0)
    print("OK — exercices : sens parmi quatre, mot manquant, réponses sans ambiguïté et alternance.")
}

do {
    // Le rappel : un par jour, une semaine d’avance, et seulement ce qu’il reste à faire.
    let name = "Lafzya-Rappel-\(UUID().uuidString)"
    let db = UserDefaults(suiteName: name)!
    defer { db.removePersistentDomain(forName: name) }
    let cal = Calendar.current
    let today = cal.startOfDay(for: Date())
    func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(bySettingHour: hour, minute: minute, second: 0, of: cal.date(byAdding: .day, value: day, to: today)!)!
    }
    precondition(Reminder.usual([]) == 1200 && Reminder.usual([at(0, 6), at(-1, 6)]) == 1200)
    precondition(Reminder.usual([at(-1, 19, 20), at(-2, 19, 40), at(-3, 8)]) == 19 * 60 + 15)
    // Minuit n’est pas une frontière : la moyenne simple donnerait midi.
    precondition(Reminder.usual([at(-1, 23, 50), at(-2, 0, 10), at(-3, 0, 5)]) == 0)
    precondition(Reminder.usual([at(-1, 23, 58), at(-2, 23, 55), at(-3, 23, 59)]) == 0)
    // Les anciennes habitudes s’effacent après trente séances.
    precondition(Reminder.usual((40..<90).map { at(-$0, 7) } + (1...30).map { at(-$0, 21) }) == 21 * 60)

    // Sans programme ni mot : la page en cours, sept fois au plus.
    let r = try Reader(corpus: corpus, defaults: db)
    r.open(67, at: Position(chapter: 67, verse: 12, index: 0))
    let morning = at(0, 10)
    var plan = r.reminders(at: 1200, now: morning)
    precondition(plan.map(\.date) == (0..<7).map { at($0, 20) } && plan.allSatisfy { $0.goal == .reading && $0.title == "Votre lecture" })
    precondition(plan[0].text == "Vous en étiez à \(corpus.chapters[66].name), verset 12.", plan[0].text)
    precondition(r.reminders(at: 1200, now: at(0, 20)).map(\.date) == (1..<7).map { at($0, 20) })
    precondition(r.reminders(at: 5, now: at(0, 0)).first?.date == at(0, 0, 5))
    let names = plan.map { Reminder.name($0.date) }
    precondition(Set(names).count == 7 && Set(names).isSubset(of: Reminder.names(from: morning)))
    // La page ouverte par une autre voix n’est pas la sienne.
    r.beginVisit()
    r.open(2, at: Position(chapter: 2, verse: 255, index: 0))
    precondition(r.reminders(at: 1200, now: morning)[0].text == plan[0].text)
    r.returnHome()
    r.learning.markDay(morning)
    precondition(r.reminders(at: 1200, now: morning).map(\.date) == (1..<7).map { at($0, 20) })

    // Un mot compte dès que son échéance passe, même si rien n’est ouvert entre-temps.
    let words = [Position(chapter: 78, verse: 10, index: 2), Position(chapter: 78, verse: 11, index: 1)]
    var texts = Set<String>()
    for (word, grade) in zip(words, [Grade.good, .hard]) {
        r.learning.grade(word, grade, now: morning)
        let dates = words.compactMap { r.learning.nextDate($0) }
        for item in r.reminders(at: 1200, now: morning) {
            let count = dates.filter { $0 <= item.date }.count
            precondition(item.goal == (count == 0 ? .reading : .words), "\(item)")
            if count > 0 { precondition(item.text == (count == 1 ? "1 mot à revoir." : "2 mots à revoir.") && item.title == "Vos mots du jour") }
            texts.insert(item.text)
        }
    }
    precondition(texts.count == 3, "\(texts)")

    // Avec un programme : la séance que l’app proposerait en l’ouvrant ce jour-là, sans rien enregistrer.
    var course = Curriculum()
    course.scope = .chapters; course.chapters = [87]; course.reversed = false; course.unit = .verses; course.amount = 3
    course.weekdays = Set(1...7).subtracting([cal.component(.weekday, from: at(2, 0))])
    course.period = .weeks
    let known = Set((1...20).map { Study.key(78, $0) } + (1...11).map { Study.key(93, $0) } + [87001])
    r.study.replaceKnown(known)
    r.course.configure(course, corpus: corpus, known: known, weak: [], now: morning)
    let stored = db.data(forKey: "course.v1"), ala = corpus.chapters[86].name, naba = corpus.chapters[77].name
    plan = r.reminders(at: 1200, now: morning)
    precondition(db.data(forKey: "course.v1") == stored)
    precondition(plan[0].goal == .session && plan[0].text.hasPrefix("Apprendre \(ala) 2–4") && plan[0].title == "Votre séance du jour", plan[0].text)
    for day in 0..<7 {
        let copy = try Reader(corpus: corpus, defaults: db)
        copy.course.refresh(known: known, weak: [], now: at(day, 20))
        let real = copy.course.today!, item = plan.first { cal.isDate($0.date, inSameDayAs: real.date) }
        db.set(stored, forKey: "course.v1")
        precondition(r.course.expected(on: at(day, 20), known: known, weak: []) == real)
        let due = r.learning.due(by: at(day, 20)).count
        if day == 2 {
            precondition(real.total == 0 && (due > 0 ? item?.goal == .words : item == nil))
            continue
        }
        precondition(item?.goal == .session && item!.text.contains("réviser") == !real.revision.isEmpty)
        precondition(item!.text.contains("revoir") == (due > 0) && item!.text.hasSuffix(".") && !item!.text.contains("  "))
    }
    // Trois tâches se lisent d’une traite.
    let revised = r.course.today!.revision
    precondition(CourseDay.passages(revised) == [78001...(78000 + revised.count)] && revised.count > 1)
    precondition(plan[0].text == "Apprendre \(ala) 2–4 et réviser \(naba) 1–\(revised.count).", plan[0].text)
    // Le dernier jour du cycle, une semaine sans réviser laisse tout à revoir.
    precondition(plan.last!.text == "Apprendre \(ala) 2–4, réviser \(known.count) versets et revoir 2 mots.", plan.last!.text)
    // Un seul passage est nommé, plusieurs sont comptés. Sans mot à revoir, un jour de repos n’envoie rien.
    let other = "Lafzya-Rappel-\(UUID().uuidString)", calm = UserDefaults(suiteName: other)!
    defer { calm.removePersistentDomain(forName: other) }
    let s = try Reader(corpus: corpus, defaults: calm)
    let short = Set([78040, 87001, 93001, 93002])
    s.study.replaceKnown(short)
    course.interval = 1; course.period = .days
    s.course.configure(course, corpus: corpus, known: short, weak: [], now: morning)
    plan = s.reminders(at: 1200, now: morning)
    precondition(plan.map(\.date) == [0, 1, 3, 4, 5, 6].map { at($0, 20) }, "\(plan)")
    precondition(plan.allSatisfy { $0.text == "Apprendre \(ala) 2–4 et réviser 4 versets." }, plan[0].text)
    // La séance avancée se réduit, puis disparaît une fois terminée. Un jour de repos ne rappelle pas la lecture.
    let lesson = r.course.today!.lesson
    r.course.credit(lesson[0])
    precondition(r.reminders(at: 1200, now: morning)[0].text.hasPrefix("Apprendre \(ala) 3–4"))
    r.course.credit(lesson[1])
    precondition(r.reminders(at: 1200, now: morning)[0].text.hasPrefix("Apprendre \(ala) 4 ") || revised.isEmpty)
    for key in r.course.today!.lesson + r.course.today!.revision { r.course.credit(key) }
    precondition(r.reminders(at: 1200, now: morning).allSatisfy { !cal.isDate($0.date, inSameDayAs: morning) })
    print("OK — rappel : une semaine au plus, heure habituelle, séance, mots, jours de repos et séance terminée.")
}

do {
    // La sauvegarde : tout revient à l’identique, et un fichier douteux ne change rien.
    let ids = ["A", "B", "C"].map { "Lafzya-Copie-\($0)-\(UUID().uuidString)" }
    let dbs = ids.map { UserDefaults(suiteName: $0)! }
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("lafzya-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer {
        for (db, id) in zip(dbs, ids) { db.removePersistentDomain(forName: id) }
        try? FileManager.default.removeItem(at: temp)
    }
    let (a, b, c) = (dbs[0], dbs[1], dbs[2])
    func fill(_ db: UserDefaults, _ chapter: Int, night: Bool) throws -> Reader {
        let r = try Reader(corpus: corpus, defaults: db)
        r.open(chapter, at: Position(chapter: chapter, verse: 2, index: 0))
        r.toggleBookmark(); r.toggleSaved()
        r.night = night; r.tajwid = !night; r.size = night ? 41.5 : 27; r.setEdition(night ? .madani1405 : .madani1421)
        r.translateWhileReciting = !night
        r.study.setKnown(corpus.chapters[chapter - 1], true)
        r.study.checks = night; r.study.groupSize = night ? 9 : 3; r.study.feedback = .silent
        r.learning.limit = night ? 12 : 7; r.learning.varied = night; r.learning.mode = .manual
        for i in 0..<(night ? 3 : 2) { r.learning.grade(Position(chapter: 78, verse: 10 + i, index: 1), .good) }
        var plan = Curriculum()
        plan.scope = .chapters; plan.chapters = [chapter]
        r.course.configure(plan, corpus: corpus, known: r.study.memorized, weak: [])
        r.beginMarker(at: Position(chapter: chapter, verse: 1, index: 0), through: Position(chapter: chapter, verse: 1, index: 1))
        r.saveMarker()
        r.study.begin(at: r.position)
        for i in 0..<r.reading.verse(1).words.count {
            r.study.follow(Position(chapter: chapter, verse: 1, index: i), spanStart: nil, in: r.reading)
        }
        r.study.finishSession()
        return r
    }
    let first = try fill(a, 112, night: true), second = try fill(b, 95, night: false)
    a.set("ali-hudhaifi", forKey: "reciter")
    a.set(Data(), forKey: "quiz.config")
    b.set(true, forKey: "passage.recited")
    for db in dbs { db.set(true, forKey: "welcomeCompleted"); db.set(600, forKey: "reminder.minute") }
    // Une lecture impossible ferait échouer la comparaison, jamais la réussir.
    func values(_ db: UserDefaults) -> [String: Backup.Value]? { (try? Backup(of: db, app: "1.0"))?.values }
    func contents(_ url: URL) -> [String: Backup.Value]? { (try? Backup(reading: Data(contentsOf: url)))?.values }
    let one = try Backup(of: a, app: "1.0"), two = try Backup(of: b, app: "1.0")
    precondition(one.values != two.values && one.values["quiz.config"] == nil && one.values["welcomeCompleted"] == nil)
    precondition(one.known == 4 && one.words == 3 && one.marks == 2)
    precondition(one.summary == "4 versets connus, 3 mots commencés, 2 marque-pages et surlignages.", one.summary)
    precondition((try? Backup(of: c, app: "1.0"))?.summary.hasPrefix("Vos réglages") == true)

    let bytes = try one.encoded(), read = try Backup(reading: bytes)
    precondition(read.values == one.values && read.app == "1.0" && abs(read.date.timeIntervalSince(one.date)) < 1)
    let aside = temp.appendingPathComponent("avant.json")
    try read.replace(b, aside: aside, app: "1.0")
    precondition(values(b) == one.values)
    precondition(b.object(forKey: "passage.recited") == nil && b.integer(forKey: "reminder.minute") == 600 && b.bool(forKey: "welcomeCompleted"))
    let back = try Reader(corpus: corpus, defaults: b)
    precondition(back.position == first.position && back.night && back.size == 41.5 && back.edition == .madani1405 && !back.translateWhileReciting)
    precondition(back.bookmarks == first.bookmarks && back.highlights == first.highlights && back.saved.map(\.id) == first.saved.map(\.id))
    precondition(back.study.memorized == first.study.memorized && !back.study.reviews.logs(for: 112).isEmpty && back.study.totals.completed == 1)
    precondition(back.course.today == first.course.today && back.learning.limit == 12 && back.learning.mode == .manual && back.learning.studiedToday == 3)
    // L’ancien contenu, mis de côté, revient de la même façon.
    let undo = try Backup(reading: Data(contentsOf: aside))
    precondition(undo.values == two.values)
    try undo.replace(b, aside: aside, app: "1.0")
    precondition(values(b) == two.values && contents(aside) == one.values)
    precondition((try? Reader(corpus: corpus, defaults: b))?.position == second.position)

    // Sur l’iPhone, les deux journaux sont des fichiers.
    let folders = ["un", "deux"].map { temp.appendingPathComponent($0, isDirectory: true) }
    for f in folders { try FileManager.default.createDirectory(at: f, withIntermediateDirectories: true) }
    let journal = a.data(forKey: Journal.words.rawValue)!
    try journal.write(to: Journal.words.file(in: folders[0]))
    try b.data(forKey: Journal.verses.rawValue)!.write(to: Journal.verses.file(in: folders[1]))
    a.removeObject(forKey: Journal.words.rawValue)
    a.removeObject(forKey: Journal.verses.rawValue)
    let filed = try Backup(of: a, folder: folders[0], app: "1.0")
    precondition(filed.words == 3 && filed.values[Journal.verses.rawValue] == nil)
    try filed.replace(b, folder: folders[1], aside: aside, app: "1.0")
    precondition((try? Data(contentsOf: Journal.words.file(in: folders[1]))) == journal && b.object(forKey: Journal.words.rawValue) == nil)
    precondition(!FileManager.default.fileExists(atPath: Journal.verses.file(in: folders[1]).path))
    precondition(contents(aside)?[Journal.verses.rawValue] == two.values[Journal.verses.rawValue] && two.values[Journal.verses.rawValue] != nil)

    // Un fichier étranger, coupé, plus récent ou modifié est refusé.
    func refusal(_ data: Data) -> Backup.Failure? {
        do { _ = try Backup(reading: data); return nil } catch { return error as? Backup.Failure }
    }
    let text = String(decoding: bytes, as: UTF8.self)
    precondition(refusal(Data()) == .foreign && refusal(Data("{}".utf8)) == .foreign && refusal(Data(text.replacingOccurrences(of: "de Lafzya", with: "d’ailleurs").utf8)) == .foreign && refusal(bytes.prefix(bytes.count - 9)) == .foreign)
    precondition(text.contains("\"version\":1") && refusal(Data(text.replacingOccurrences(of: "\"version\":1", with: "\"version\":2").utf8)) == .newer)
    precondition(refusal(Data(text.replacingOccurrences(of: "41.5", with: "31.5").utf8)) == .damaged)
    // Une valeur bien signée mais illisible, ou d’une autre forme, est refusée aussi.
    func forged(_ key: String, _ value: Backup.Value) throws -> Data {
        var values = one.values
        values[key] = value
        var root = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
        root["values"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(values))
        root["sum"] = Backup.sum(values)
        return try JSONSerialization.data(withJSONObject: root)
    }
    let sound = try forged("night", .flag(false))
    precondition(refusal(sound) == nil)
    for key in Backup.shapes.keys.sorted() where Backup.shapes[key] == .block {
        let broken = try forged(key, .block(Data("[3".utf8)))
        precondition(refusal(broken) == .damaged, key)
    }
    let shape = try forged("night", .count(1)), stranger = try forged("inconnu", .flag(true))
    precondition(refusal(shape) == .damaged && refusal(stranger) == .damaged)
    // Un bloc que l’app ne sait plus lire n’entre pas dans la sauvegarde.
    c.set(Data("[3".utf8), forKey: "bookmarks")
    c.set(true, forKey: "night")
    let partial = try Backup(of: c, app: "1.0"), kept = try partial.encoded()
    precondition(partial.values["bookmarks"] == nil && partial.values["night"] == .flag(true) && refusal(kept) == nil)

    // Si l’écriture échoue, avant ou pendant la reprise, rien n’a changé.
    let state = partial.values
    func failed(_ work: () throws -> Void) -> Bool { do { try work(); return false } catch { return error as? Backup.Failure == .unsaved } }
    precondition(failed { try one.replace(c, aside: temp.appendingPathComponent("absent/avant.json"), app: "1.0") })
    precondition(values(c) == state)
    precondition(failed { try one.replace(c, folder: temp.appendingPathComponent("absent"), aside: aside, app: "1.0") })
    precondition(values(c) == state)
    // Le second journal ne passe pas : le premier n’a pas bougé et aucun brouillon ne reste.
    let blocked = Journal.verses.file(in: folders[1]).appendingPathExtension("reprise")
    try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
    let previous = try Data(contentsOf: Journal.words.file(in: folders[1]))
    precondition(one.values[Journal.verses.rawValue] != nil && failed { try two.replace(b, folder: folders[1], aside: aside, app: "1.0") })
    precondition((try? Data(contentsOf: Journal.words.file(in: folders[1]))) == previous && previous != two.values[Journal.words.rawValue]?.object as? Data)
    let left = try FileManager.default.contentsOfDirectory(atPath: folders[1].path).sorted()
    precondition(left == ["learning.json", "revisions.json.reprise"], "\(left)")
    // Le second journal ne peut pas prendre sa place : le premier, déjà remplacé, revient.
    try FileManager.default.removeItem(at: blocked)
    let lost = Journal.verses.file(in: folders[1])
    try FileManager.default.createSymbolicLink(at: lost, withDestinationURL: temp.appendingPathComponent("nulle-part"))
    precondition(failed { try two.replace(b, folder: folders[1], aside: aside, app: "1.0") })
    precondition((try? Data(contentsOf: Journal.words.file(in: folders[1]))) == previous)
    let after = try FileManager.default.contentsOfDirectory(atPath: folders[1].path).sorted()
    precondition(after == ["learning.json", "revisions.json"], "\(after)")
    try FileManager.default.removeItem(at: lost)
    try two.replace(b, folder: folders[1], aside: aside, app: "1.0")
    let clean = try FileManager.default.contentsOfDirectory(atPath: folders[1].path).sorted()
    precondition(clean == ["learning.json", "revisions.json"] && contents(aside)?[Journal.words.rawValue] == .block(previous), "\(clean)")

    // Aucun réglage enregistré par l’app ne doit manquer à la sauvegarde.
    let device: Set<String> = ["welcomeCompleted", "reminder.on", "reminder.minute"]
    let folder = URL(fileURLWithPath: "Lafzya", isDirectory: true)
    let sources = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
    precondition(sources.count > 20)
    var used = Set<String>()
    for file in sources {
        let code = try String(contentsOf: file, encoding: .utf8)
        for match in code.matches(of: #/(?:efaults\.[^\n]*?forKey: ?|AppStorage\()"([A-Za-z0-9.]+)"/#) { used.insert(String(match.1)) }
    }
    precondition(used.count > 30 && used.subtracting(device).subtracting(Backup.shapes.keys).isEmpty, "\(used.subtracting(Backup.shapes.keys))")
    print("OK — sauvegarde : contenu identique, retour en arrière, fichiers refusés, échec d’écriture et réglages au complet.")
}

// Les versets semblables : ce qui change, l’extrait montré et l’endroit où les deux textes se séparent.
do {
    let nuh11 = Position(chapter: 71, verse: 11, index: 0)
    var books = [Int: Reading]()
    for n in 1...114 { books[n] = try corpus.read(n) }
    let hud = try corpus.similar(to: nuh11, books: &books)[0].fork!
    precondition(hud.at.id == "71:12:1" && hud.other.id == "11:52:11" && hud.from.id == "71:11:1")
    precondition(hud.prefix.map(\.arabic) == books[71]!.verse(11).words.map(\.arabic))
    func bare(_ text: String) -> String { LocalSearch.fold(text).filter { !"\u{6E5}\u{6E6}".contains($0) } }
    var forked = 0, shared = 0
    for key in corpus.echoes.keys {
        let parts = key.split(separator: ":").map { Int($0)! }
        let p = Position(chapter: parts[0], verse: parts[1], index: 0)
        let list = try corpus.similar(to: p, books: &books)
        precondition(list.map(\.other.position.key) == corpus.echoes(of: p).map { $0.chapter * 1000 + $0.verse })
        for item in list {
            for part in [item.own, item.other] {
                let count = part.verse.words.count
                precondition(part.range.count == min(count, SimilarVerse.limit) && part.range.upperBound <= count, key)
                precondition(part.verse.id == part.position.verse && part.changed.allSatisfy { $0 < count })
            }
            // Un extrait contient toujours des mots communs des deux côtés.
            precondition(item.own.range.contains { !item.own.changed.contains($0) } && item.other.range.contains { !item.other.changed.contains($0) }, key)
            guard let fork = item.fork else { continue }
            forked += 1
            shared += fork.prefix.count
            let here = books[fork.at.chapter]!, there = books[fork.other.chapter]!
            precondition(bare(fork.answer.arabic) != bare(fork.alternative.arabic), key)
            precondition(here.verse(fork.at.verse).words[fork.at.index].arabic == fork.answer.arabic)
            precondition(there.verse(fork.other.verse).words[fork.other.index].arabic == fork.alternative.arabic)
            precondition((3...8).contains(fork.prefix.count) && fork.from.verse > 0 && here.distance(fork.at) - here.distance(fork.from) == fork.prefix.count)
            // La question porte sur le verset ouvert, ou sur le premier mot du suivant.
            precondition(fork.at.chapter == p.chapter && (fork.at.verse == p.verse || fork.at.verse == p.verse + 1 && fork.at.index == 0), key)
            for (n, word) in fork.prefix.enumerated() {
                let q = there.position(at: there.distance(fork.other) - fork.prefix.count + n)
                let twin = there.verse(q.verse).words[q.index].arabic
                precondition(bare(word.arabic) == bare(twin), key)
            }
        }
    }
    // La plus longue partie commune passe avant les autres, et presque chaque paire donne une question.
    precondition(forked == 17_673 && shared == 68_839, "\(forked) \(shared)")
    // Un long verset se resserre autour de l’endroit où les textes se séparent.
    precondition(SimilarVerse.window(24, after: 3) == 0..<24 && SimilarVerse.window(60, after: 4) == 0..<24)
    precondition(SimilarVerse.window(60, after: 30) == 14..<38 && SimilarVerse.window(60, after: 60) == 36..<60)
    let opening = try corpus.similar(to: Position(chapter: 71, verse: 0, index: 0), books: &books)
    precondition(opening.isEmpty)

    // Chaque confusion que la récitation peut noter donne une question juste.
    let id = "Lafzya-Suites-\(UUID().uuidString)", db = UserDefaults(suiteName: id)!
    defer { db.removePersistentDomain(forName: id) }
    let r = try Reader(corpus: corpus, defaults: db)
    var pairs = [ForkMatch](), spots = 0
    for row in corpus.mushaf.pages {
        for p in row.map(\.position) where p.verse > 0 && r.learning.forked(p) {
            spots += 1
            pairs += r.learning.alternatives(p).map { ForkMatch(expected: p, heard: $0) }
        }
    }
    let made = try corpus.continuations(pairs, books: &books)
    precondition(spots == 5041 && pairs.count == 18_042 && made.allSatisfy { $0.prefix.count >= 4 })
    // Restent sans question 44 suites d’un même verset et 8 mots qui s’écrivent avec les mêmes lettres, comme وَإِن et وَأَنَّ.
    precondition(pairs.filter { $0.expected.key == $0.heard.key }.count == 44 && made.count == pairs.count - 52, "\(made.count)")

    // Le défi ne propose que des passages où une autre suite existe, après les mots donnés.
    var config = QuizConfig()
    config.count = 40
    precondition(config.questions(.similar, reader: r).isEmpty)
    r.study.setKnown(corpus.chapters[111], true)
    precondition(!config.questions(.random, reader: r).isEmpty && config.questions(.similar, reader: r).isEmpty)
    for n in [2, 7, 26, 55, 71] { r.study.setKnown(corpus.chapters[n - 1], true) }
    let asked = config.questions(.similar, reader: r)
    precondition(asked.count == 40 && asked.allSatisfy { q in
        q.expected.contains(where: r.learning.forked) && q.words.allSatisfy { r.study.memorized.contains($0.key) }
    })
    print("OK — versets semblables, extraits, suites à départager, confusions et défi.")
}
