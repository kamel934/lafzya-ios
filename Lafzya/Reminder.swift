import Foundation

// Un rappel par jour, écrit d’avance pour une semaine au plus. Chaque passage dans l’app la recommence :
// après sept jours sans l’ouvrir, plus rien ne part.
struct Reminder: Equatable {
    enum Goal: String { case session, words, reading }
    let date: Date
    let goal: Goal
    let text: String
    var title: String {
        switch goal {
        case .session: return "Votre séance du jour"
        case .words: return "Vos mots du jour"
        case .reading: return "Votre lecture"
        }
    }

    static let days = 7
    static let evening = 20 * 60

    // Un seul rappel par date : le nouveau remplace celui qui était prévu ce jour-là.
    static func name(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return "rappel-\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }
    static func names(from now: Date, calendar: Calendar = .current) -> Set<String> {
        Set((0...days).compactMap { calendar.date(byAdding: .day, value: $0, to: now) }.map { name($0, calendar: calendar) })
    }

    // L’heure proposée est celle des dernières récitations, au quart d’heure. De part et d’autre de minuit,
    // 23 h 50 et 0 h 10 sont voisines.
    static func usual(_ sessions: [Date], calendar: Calendar = .current) -> Int {
        let minutes = sessions.sorted().suffix(30).map { date -> Int in
            let c = calendar.dateComponents([.hour, .minute], from: date)
            return (c.hour ?? 0) * 60 + (c.minute ?? 0)
        }
        guard minutes.count >= 3 else { return evening }
        func distance(_ a: Int) -> Int {
            minutes.reduce(0) { sum, b in sum + min(abs(a - b), 1440 - abs(a - b)) }
        }
        let middle = minutes.min { distance($0) < distance($1) } ?? evening
        return (middle + 7) / 15 * 15 % 1440
    }
}

extension Reader {
    func reminders(at minute: Int, now: Date = Date(), calendar: Calendar = .current) -> [Reminder] {
        let today = calendar.startOfDay(for: now)
        return (0..<Reminder.days).compactMap { offset -> Reminder? in
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let date = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day),
                  date > now else { return nil }
            return reminder(at: date, now: now)
        }
    }

    // Ce que l’app proposerait à ce moment si rien n’était fait d’ici là. Sans rien à faire, pas de rappel.
    private func reminder(at date: Date, now: Date) -> Reminder? {
        let day = course.expected(on: date, known: study.memorized, weak: study.weakForReview)
        let done = day?.done ?? []
        let lesson = (day?.lesson ?? []).filter { !done.contains($0) }
        let revision = (day?.revision ?? []).filter { !done.contains($0) }
        let words = learning.due(by: date).count
        let count = "\(words) mot\(words > 1 ? "s" : "")"
        if lesson.isEmpty && revision.isEmpty {
            if words > 0 { return Reminder(date: date, goal: .words, text: "\(count) à revoir.") }
            // Sans programme, le rappel ramène à la page en cours, sauf si la lecture du jour est faite.
            guard course.settings == nil, !(Calendar.current.isDate(date, inSameDayAs: now) && learning.active(now)) else { return nil }
            return Reminder(date: date, goal: .reading, text: "Vous en étiez à \(place(home ?? position)).")
        }
        var tasks = [String]()
        if !lesson.isEmpty { tasks.append("apprendre \(passage(lesson))") }
        if !revision.isEmpty { tasks.append("réviser \(passage(revision))") }
        if words > 0 { tasks.append("revoir \(count)") }
        let last = tasks.removeLast()
        let text = tasks.isEmpty ? last : tasks.joined(separator: ", ") + " et " + last
        return Reminder(date: date, goal: .session, text: text.prefix(1).uppercased() + text.dropFirst() + ".")
    }

    // Un seul passage porte son nom. Plusieurs se comptent en versets.
    private func passage(_ keys: [Int]) -> String {
        let ranges = CourseDay.passages(keys)
        guard ranges.count == 1, let range = ranges.first else { return "\(keys.count) versets" }
        let first = Position.first(range.lowerBound), last = range.upperBound % 1000
        return "\(corpus.chapters[first.chapter - 1].name) \(first.verse)" + (last > first.verse ? "–\(last)" : "")
    }
}
