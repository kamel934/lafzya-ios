import Foundation
import Observation

enum QuizSource: String, CaseIterable {
    case warm = "Échauffement", weak = "Points faibles", similar = "Versets semblables", random = "Défi aléatoire"
    case goal = "Mon programme", chapters = "Sourates", juz = "Juz", hizb = "Hizb", pages = "Pages", passage = "Versets"
    var symbol: String {
        switch self {
        case .warm: return "sun.max.fill"
        case .weak: return "target"
        case .similar: return "arrow.triangle.branch"
        case .random: return "shuffle"
        case .goal: return "calendar"
        case .chapters: return "books.vertical"
        case .pages: return "book.pages"
        default: return "text.alignright"
        }
    }
}

struct Question: Equatable, Identifiable {
    let words: [Position]
    let cue: Int
    var id: String { words[0].id }
    var start: Position { words[0] }
    var expected: [Position] { Array(words.dropFirst(cue)) }
    var drill: Drill {
        var d = Drill(first:start,last:words.last!,exam:true)
        d.cue = cue
        return d
    }
}

enum QuizDuration: String, CaseIterable, Codable {
    case rounds = "Questions", time = "Temps", unlimited = "Libre"
}

struct QuizConfig: Codable {
    var duration = QuizDuration.rounds
    var minutes = 5
    var wholeVerse = true
    var temporary = false
    var count = 10, lines = 2
    var chapters: Set<Int> = []
    var first = 1, last = 1, chapter = 1
    var selection = QuizSource.chapters.rawValue

    var lineTitle:String { lines == 1 ? "1 ligne" : "\(lines) lignes" }
    var durationTitle:String {
        switch duration {
        case .rounds: return count == 1 ? "1 question" : "\(count) questions"
        case .time: return "\(minutes) min"
        case .unlimited: return "Durée libre"
        }
    }

    func questions(_ source: QuizSource, reader: Reader) -> [Question] {
        let known = reader.study.memorized
        let weak = Set(reader.study.unresolved.map { $0.position.key })
        let goal = Set(reader.course.keys)
        var groups = [[WordRegion]](), block = [WordRegion]()
        for (page,row) in reader.corpus.mushaf.pages.enumerated() {
            for w in row {
                let p = w.position
                let eligible: Bool
                switch source {
                case .warm: eligible = known.contains(p.key) && !weak.contains(p.key)
                case .weak: eligible = weak.contains(p.key)
                case .random, .similar: eligible = known.contains(p.key)
                case .goal: eligible = goal.contains(p.key)
                case .chapters: eligible = chapters.contains(p.chapter)
                case .pages: eligible = (first...last).contains(page+1)
                case .juz: eligible = (first...last).contains(reader.corpus.partitions.numbers(at:p).juz)
                case .hizb: eligible = (first...last).contains(reader.corpus.partitions.numbers(at:p).hizb)
                case .passage: eligible = chapter == p.chapter && (first...last).contains(p.verse)
                }
                if !eligible || p.verse == 0 || block.last.map({ $0.position.chapter != p.chapter }) == true {
                    if !block.isEmpty { groups.append(block); block = [] }
                }
                if eligible && p.verse > 0 { block.append(w) }
            }
        }
        if !block.isEmpty { groups.append(block) }
        var starts = [(Int,Int)]()
        for (g,group) in groups.enumerated() where group.count >= 2 {
            for i in 0..<(group.count-1) where i == 0 || group[i].position.index == 0 || group[i-1].row != group[i].row {
                starts.append((g,i))
            }
        }
        var result = [Question]()
        for (g,i) in starts.shuffled() {
            let group = groups[g]
            var end = i+1, rows = 1
            while end < group.count {
                if group[end].row != group[end-1].row { rows += 1 }
                if rows > lines && end > i+1 { break }
                end += 1
            }
            if wholeVerse {
                while end < group.count && group[end].position.key == group[end-1].position.key { end += 1 }
            }
            let words = group[i..<end].map(\.position)
            let cue = min(3,max(1,words.count/4))
            let question = Question(words:words,cue:cue)
            // Ce défi passe toujours par un endroit où les mêmes mots mènent ailleurs à une autre suite.
            if source == .similar && !question.expected.contains(where:reader.learning.forked) { continue }
            result.append(question)
            if result.count == (duration == .rounds ? count : 30) { break }
        }
        return result
    }
}

struct QuizResult: Identifiable {
    let question: Question
    let missed: Set<Position>
    let errors: [ReviewItem]
    let passed: Bool
    var id: String { question.id }
    var success: Bool { !passed && errors.isEmpty && missed.isEmpty }
}

@Observable final class QuizSession {
    var questions = [Question]()
    var results = [QuizResult]()
    var spoken = Set<Position>()
    var errors = [ReviewItem]()
    var running = false
    var temporary = false
    var elapsed = 0
    var current: Question? { results.count < questions.count ? questions[results.count] : nil }
    func prepare(_ list: [Question]) {
        questions = list
        results = []
        spoken = []
        errors = []
        elapsed = 0
        running = !list.isEmpty
    }
    func finishRound(passed: Bool) {
        guard let q = current else { return }
        results.append(QuizResult(question:q, missed:Set(q.expected).subtracting(spoken), errors:errors, passed:passed))
        spoken = []
        errors = []
    }
}
