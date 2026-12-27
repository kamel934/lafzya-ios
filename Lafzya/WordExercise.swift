import Foundation

// Un exercice par carte. Un mot nouveau se découvre toujours par sa carte. Ses révisions alternent ensuite :
// choisir son sens parmi quatre, le retrouver dans son verset, puis répondre sans aide.
struct WordExercise: Equatable {
    enum Kind: Int { case card, meaning, gap }

    struct Choice: Equatable, Identifiable {
        let position: Position
        let arabic, french: String
        var id: Position { position }
    }

    let position: Position
    let kind: Kind
    let choices: [Choice]

    // Les mots montrés autour du mot étudié, lui compris.
    static func window(_ count: Int, around i: Int) -> Range<Int> { max(0, i - 5)..<min(count, i + 6) }

    // Les mots français qui portent le sens, réduits à leurs quatre premières lettres : « croyants » rejoint « croyance ».
    static func senses(_ french: String) -> Set<Substring> {
        Set(LocalSearch.fold(french).split(separator: " ").filter { $0.count > 2 && !tools.contains(String($0)) }.map { $0.prefix(4) })
    }
    private static let tools = SearchIndex.small.union([
        "aucun", "aucune", "aura", "aurait", "auront", "aussi", "autre", "autres", "avait", "avaient", "avant", "avoir", "ayant", "cela", "ceci",
        "celle", "celles", "celui", "certes", "ceux", "chez", "comme", "dont", "etaient", "etait", "etant", "ete", "etes", "etre", "eut", "faire",
        "fait", "furent", "fut", "jamais", "lorsque", "mais", "meme", "moi", "plus", "point", "puis", "quand", "quel", "quelle", "quoi", "rien",
        "sans", "sera", "serait", "seront", "soi", "soit", "soient", "sommes", "sous", "suis", "toi", "tous", "tout", "toute", "toutes", "tres",
        "vers", "voici", "voila"])

    // Plus deux sens commencent pareil et ont la même longueur, moins la bonne réponse se devine sans lire l’arabe.
    // Un « et » présent d’un seul côté se voit tout de suite : c’est la lettre و devant le mot.
    private static func gap(_ a: String, _ b: String) -> Int {
        func start(_ text: String) -> Set<String> {
            let first = LocalSearch.fold(text).split(separator: " ").map(String.init).prefix { $0.count < 3 || tools.contains($0) }
            return Set(first.map { articles.contains($0) ? "le" : $0 })
        }
        let left = start(a), right = start(b)
        return left.symmetricDifference(right).count * 8 + (left.contains("et") == right.contains("et") ? 0 : 40) + abs(a.count - b.count)
    }
    private static let articles: Set<String> = ["la", "les", "l", "un", "une", "des", "du", "de", "d"]

    private static func neighbours(of chapter: Int, among count: Int) -> [Int] {
        let near = (0..<count).flatMap { $0 == 0 ? [chapter] : [chapter - $0, chapter + $0] }
        return Array(near.filter { (1...count).contains($0) }.prefix(6))
    }

    // Les mauvaises réponses viennent de la même sourate, puis des sourates voisines. Elles ont la même nature que le bon mot
    // et n’ont jamais le même sens ailleurs dans le Coran : aucune ne doit pouvoir se défendre. Sans cela, la carte simple revient.
    static func make(_ p: Position, turn: Int, corpus: Corpus, learning: Learning, roots: Roots?,
                     using random: inout some RandomNumberGenerator) -> WordExercise {
        let card = WordExercise(position: p, kind: .card, choices: [])
        guard let kind = Kind(rawValue: turn % 3), kind != .card, let roots, let entry = roots.entry(at: p),
              let nature = learning.category(p), !learning.isFunctionWord(p),
              let book = try? corpus.read(p.chapter), book.contains(p) else { return card }
        let words = book.verse(p.verse).words, own = senses(words[p.index].french)
        guard !own.isEmpty else { return card }
        let known = roots.meanings(of: entry.lemma).reduce(into: own) { $0.formUnion(senses($1)) }
        let shown = kind == .gap ? Set(window(words.count, around: p.index).map { Spelling.modern(words[$0].arabic)[0] }) : []

        var taken = known, lemmas: Set<Int> = [entry.lemma.id]
        var choices = [Choice(position: p, arabic: Roots.Form(words[p.index].arabic).text, french: words[p.index].heading)]
        for chapter in neighbours(of: p.chapter, among: corpus.chapters.count) {
            guard let source = chapter == p.chapter ? book : try? corpus.read(chapter) else { continue }
            var pool: [Position] = []
            for verse in source.verses {
                pool += verse.words.indices.map { Position(chapter: chapter, verse: verse.id, index: $0) }
            }
            pool = pool.filter { learning.category($0) == nature }.shuffled(using: &random)
            // Un peu de hasard : une courte sourate ne propose pas toujours les trois mêmes mots.
            var ranked: [(position: Position, word: Word, gap: Int)] = pool.prefix(150).map { q in
                let word = source.verse(q.verse).words[q.index]
                return (q, word, gap(words[p.index].french, word.french) + Int.random(in: 0..<20, using: &random))
            }
            ranked.sort { $0.gap < $1.gap }
            for (q, word, _) in ranked {
                let meaning = senses(word.french)
                guard !meaning.isEmpty, meaning.isDisjoint(with: taken), !shown.contains(Spelling.modern(word.arabic)[0]),
                      let other = roots.entry(at: q), !lemmas.contains(other.lemma.id), other.root == nil || other.root != entry.root,
                      roots.meanings(of: other.lemma).allSatisfy({ senses($0).isDisjoint(with: known) }) else { continue }
                taken.formUnion(meaning)
                lemmas.insert(other.lemma.id)
                choices.append(Choice(position: q, arabic: Roots.Form(word.arabic).text, french: word.heading))
                if choices.count == 4 { return WordExercise(position: p, kind: kind, choices: choices.shuffled(using: &random)) }
            }
        }
        return card
    }
}
