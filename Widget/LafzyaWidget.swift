import SwiftUI
import WidgetKit

struct ReadingSnapshot: TimelineEntry {
    let date: Date
    let completed: Int
    let due: Int
    let streak: Int
    let page: Int
    let shared: Bool
}

struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> ReadingSnapshot {
        ReadingSnapshot(date: Date(), completed: 8, due: 3, streak: 5, page: 571, shared: true)
    }
    func getSnapshot(in context: Context, completion: @escaping (ReadingSnapshot) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : snapshot())
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<ReadingSnapshot>) -> Void) {
        let now = Date()
        let midnight = Calendar.current.startOfDay(for: now.addingTimeInterval(86400 + 3600))
        completion(Timeline(entries: [snapshot()], policy: .after(min(now.addingTimeInterval(1800),midnight))))
    }
    private func snapshot() -> ReadingSnapshot {
        let group = "group.fr.lafzya.lecture"
        let now = Date()
        let hasGroup = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) != nil
        let db = hasGroup ? UserDefaults(suiteName: group) : nil
        let published = db?.object(forKey:"published") as? Date
        let sameDay = published.map { Calendar.current.isDateInToday($0) } ?? false
        let recent = published.map { Calendar.current.isDateInYesterday($0) || Calendar.current.isDateInToday($0) } ?? false
        return ReadingSnapshot(date: now, completed: sameDay ? db?.integer(forKey:"verses") ?? 0 : 0,
                               due: db?.integer(forKey:"due") ?? 0, streak: recent ? db?.integer(forKey:"streak") ?? 0 : 0,
                               page: db?.integer(forKey:"page") ?? 1, shared: published != nil)
    }
}

struct ReadingWidgetView: View {
    let entry: ReadingSnapshot
    @Environment(\.widgetFamily) var family
    var body: some View {
        let apricot = Color(red: 1,green: 0.75,blue: 0.45)
        VStack(alignment:.leading,spacing: 5) {
            HStack {
                Text("Lafzya").font(.system(.headline,design:.serif))
                Spacer()
                if entry.shared { Label("\(entry.streak) j",systemImage:"flame.fill").font(.caption.bold()) }
            }.foregroundStyle(apricot)
            Spacer(minLength: 0)
            if entry.shared {
                HStack(alignment:.bottom) {
                    VStack(alignment:.leading,spacing: 1) {
                        Text("\(entry.completed)").font(.system(size: 27,weight:.bold,design:.rounded))
                        Text(entry.completed == 1 ? "verset récité" : "versets récités").font(.caption)
                    }
                    if family == .systemMedium {
                        Spacer()
                        Link("Page \(entry.page)",destination:URL(string:"lafzya://lecture")!)
                            .font(.subheadline.bold()).padding(8).background(.white.opacity(0.1),in:Capsule())
                    }
                }
            } else {
                Text("Ouvrir ma révision").font(.headline)
            }
            Spacer(minLength:0)
            Label(entry.shared ? "À revoir · \(entry.due)" : "Réviser",systemImage:"book")
                .font(.caption.bold()).foregroundStyle(apricot)
        }
        .lineLimit(1).minimumScaleFactor(0.75).foregroundStyle(.white)
        .containerBackground(for:.widget) {
            LinearGradient(colors:[Color(red:0.31,green:0.09,blue:0.2),Color(red:0.16,green:0.06,blue:0.14)],
                           startPoint:.topLeading,endPoint:.bottomTrailing)
        }
        .widgetURL(URL(string:"lafzya://reviser"))
    }
}

@main struct LafzyaWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind:"LafzyaToday",provider:SnapshotProvider()) { entry in ReadingWidgetView(entry:entry) }
            .configurationDisplayName("Aujourd’hui")
            .description("Versets récités, série en cours et révisions.")
            .supportedFamilies([.systemSmall,.systemMedium])
    }
}
