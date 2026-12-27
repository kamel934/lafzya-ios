import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

// Ce que l’iPhone retient du rappel. Rien ne lui est demandé tant que le réglage n’est pas activé.
@Observable final class ReminderDesk: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ReminderDesk()
    // Le rappel touché attend ici que le Moushaf soit prêt à ouvrir le bon écran.
    var opened: Reminder.Goal?

    @discardableResult static func send(_ reader: Reader, now: Date = Date()) -> [Reminder] {
        let center = UNUserNotificationCenter.current(), defaults = UserDefaults.standard
        guard defaults.bool(forKey: "reminder.on") else {
            center.removeAllPendingNotificationRequests()
            return []
        }
        center.removeAllDeliveredNotifications()
        let plan = reader.reminders(at: defaults.integer(forKey: "reminder.minute"), now: now)
        // Seules les dates sans rappel sont retirées. Les autres sont remplacées sur place.
        let kept = plan.map { Reminder.name($0.date) }
        center.removePendingNotificationRequests(withIdentifiers: Array(Reminder.names(from: now).subtracting(kept)))
        for item in plan {
            let content = UNMutableNotificationContent()
            content.title = item.title
            content.body = item.text
            content.sound = .default
            content.userInfo = ["goal": item.goal.rawValue]
            let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: item.date)
            let trigger = UNCalendarNotificationTrigger(dateMatching: when, repeats: false)
            center.add(UNNotificationRequest(identifier: Reminder.name(item.date), content: content, trigger: trigger))
        }
        return plan
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        let goal = response.notification.request.content.userInfo["goal"] as? String
        DispatchQueue.main.async {
            self.opened = goal.flatMap(Reminder.Goal.init(rawValue:))
            done()
        }
    }
}

struct ReminderView: View {
    let reader: Reader
    @AppStorage("reminder.on") private var on = false
    @AppStorage("reminder.minute") private var minute = Reminder.evening
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @State private var refused = false
    @State private var next: Reminder?
    private var french: Locale { Locale(identifier: "fr_FR") }

    private var time: Binding<Date> {
        Binding {
            Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: Date()) ?? Date()
        } set: { date in
            let c = Calendar.current.dateComponents([.hour, .minute], from: date)
            minute = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        }
    }

    var body: some View {
        Form {
            Section {
                Toggle("Un rappel par jour", isOn: Binding(get: { on }, set: { if $0 { allow() } else { on = false } }))
                if on { DatePicker("Heure", selection: time, displayedComponents: .hourAndMinute) }
            } footer: {
                Text("Il dit ce qu’il reste à apprendre, à réviser et à revoir. Rien ne part quand tout est fait, ni après une semaine sans ouvrir Lafzya.")
            }
            if refused {
                Section {
                    Text("Les notifications de Lafzya sont coupées sur cet iPhone.")
                    Button("Ouvrir les réglages de l’iPhone") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                    }
                }
            } else if on {
                Section("Prochain rappel") {
                    if let next {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(moment(next.date)).font(.footnote).foregroundStyle(.secondary)
                            Text(next.title).font(.subheadline.bold())
                            Text(next.text).font(.subheadline)
                        }.padding(.vertical, 3).accessibilityElement(children: .combine)
                    } else {
                        Text("Rien à rappeler cette semaine.").foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Rappel quotidien")
        .onAppear { next = ReminderDesk.send(reader).first }
        .onChange(of: on) { _, _ in next = ReminderDesk.send(reader).first }
        .onChange(of: minute) { _, _ in next = ReminderDesk.send(reader).first }
        .task(id: phase) {
            // Les notifications ont pu être coupées ou rétablies dans les réglages de l’iPhone.
            #if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("-Rappel") { return }
            #endif
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            // La fenêtre d’iOS relance cette lecture en se fermant : un refus tout juste donné reste expliqué.
            refused = status == .denied && (on || refused)
        }
    }

    // L’heure proposée la première fois est celle des dernières récitations.
    private func allow() {
        if UserDefaults.standard.object(forKey: "reminder.minute") == nil {
            minute = Reminder.usual(reader.study.reviews.sessions)
        }
        Task {
            let center = UNUserNotificationCenter.current()
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            on = granted
            refused = !granted
        }
    }

    private func moment(_ date: Date) -> String {
        let hour = date.formatted(.dateTime.hour().minute().locale(french))
        if Calendar.current.isDateInToday(date) { return "Aujourd’hui à \(hour)" }
        if Calendar.current.isDateInTomorrow(date) { return "Demain à \(hour)" }
        let day = date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(french))
        return "\(day.prefix(1).uppercased())\(day.dropFirst()) à \(hour)"
    }
}

// La même ligne dans les réglages et sous le programme.
struct ReminderRow: View {
    @AppStorage("reminder.on") private var on = false
    @AppStorage("reminder.minute") private var minute = Reminder.evening

    var body: some View {
        HStack {
            Label("Rappel quotidien", systemImage: "bell")
            Spacer()
            Text(on ? String(format: "%02d:%02d", minute / 60, minute % 60) : "Désactivé").foregroundStyle(.secondary)
        }
    }
}

struct BackupFile: FileDocument {
    static let readableContentTypes = [UTType.json]
    let bytes: Data
    init(_ bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws { bytes = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: bytes) }
}

struct BackupView: View {
    let reader: Reader
    @State private var file: BackupFile?
    @State private var saving = false
    @State private var opening = false
    @State private var reading = false
    @State private var asking = false
    @State private var candidate: Backup?
    @State private var prior: Backup?
    @State private var note: String?
    private var app: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }

    var body: some View {
        Form {
            // Chaque fenêtre de fichiers est attachée à son bouton : sur une même vue, une seule s’ouvrirait.
            Section {
                Button { prepare() } label: { Label("Enregistrer une sauvegarde", systemImage: "square.and.arrow.down") }
                    .fileExporter(isPresented: $saving, document: file, contentType: .json, defaultFilename: name) { result in
                        if case .success = result { note = "Sauvegarde enregistrée." }
                        else { note = "L’enregistrement a échoué. Réessayez." }
                    }
            } footer: {
                Text("Un seul fichier, à garder où vous voulez, par exemple dans iCloud Drive. Il contient vos versets connus, vos révisions, vos mots, votre programme, vos marque-pages et vos réglages. Les extraits audio restent sur cet iPhone.")
            }
            Section {
                Button { opening = true } label: { Label("Reprendre une sauvegarde", systemImage: "arrow.counterclockwise") }
                    .disabled(reading)
                    .fileImporter(isPresented: $opening, allowedContentTypes: [.json]) { result in
                        if case .success(let url) = result { open(url) }
                    }
                if reading { ProgressView().accessibilityLabel("Lecture du fichier") }
            } footer: {
                Text("Elle remplace ce que contient Lafzya sur cet iPhone, après confirmation.")
            }
            if let prior {
                Section {
                    Button { ask(prior) } label: { Label("Revenir aux données remplacées", systemImage: "clock.arrow.circlepath") }
                } footer: { Text("Vos données \(moment(prior.date)). \(prior.summary)") }
            }
            if let note { Section { Text(note).font(.subheadline) } }
        }
        .navigationTitle("Sauvegarde")
        .onAppear {
            prior = Backup.aside().flatMap { try? Data(contentsOf: $0) }.flatMap { try? Backup(reading: $0) }
        }
        .alert("Reprendre cette sauvegarde ?", isPresented: $asking, presenting: candidate) { backup in
            Button("Remplacer", role: .destructive) { apply(backup) }
            Button("Annuler", role: .cancel) {}
        } message: { backup in
            Text("Elle date \(moment(backup.date)). \(backup.summary) Elle remplace ce que contient Lafzya sur cet iPhone.")
        }
    }

    private var name: String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        return String(format: "Lafzya %04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    private func moment(_ date: Date) -> String {
        "du " + date.formatted(.dateTime.day().month(.wide).year().hour().minute().locale(Locale(identifier: "fr_FR")))
    }

    // Le temps de lecture et les mots rencontrés s’écrivent par paquets : tout est d’abord enregistré.
    private func settle() {
        reader.readLog.pause()
        reader.learning.flushWords()
    }

    private func prepare() {
        settle()
        do {
            file = BackupFile(try Backup(app: app).encoded())
            saving = true
        } catch { note = error.localizedDescription }
    }

    private func open(_ url: URL) {
        reading = true
        note = nil
        Task {
            let result = await Task.detached { Result { try Backup(reading: Self.bytes(at: url)) } }.value
            reading = false
            switch result {
            case .success(let backup): ask(backup)
            case .failure(let error): note = error.localizedDescription
            }
        }
    }

    // Un fichier resté dans iCloud est rapatrié avant d’être lu.
    private nonisolated static func bytes(at url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var failure: NSError?
        var bytes: Data?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &failure) { bytes = try? Data(contentsOf: $0) }
        guard let bytes else { throw failure ?? Backup.Failure.foreign }
        return bytes
    }

    private func ask(_ backup: Backup) {
        candidate = backup
        asking = true
    }

    private func apply(_ backup: Backup) {
        settle()
        do {
            guard let aside = Backup.aside() else { throw Backup.Failure.unsaved }
            try backup.replace(aside: aside, app: app)
            reader.superseded = true
        } catch { note = error.localizedDescription }
    }
}
