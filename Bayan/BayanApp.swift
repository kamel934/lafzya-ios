import SwiftUI
import AVFAudio

@main
struct LafzyaApp: App {
    @State private var reader: Reader?
    @State private var failed = false

    var body: some Scene {
        WindowGroup {
            Group {
                if let reader {
                    ReaderView(reader: reader)
                        .preferredColorScheme(reader.night ? .dark : .light)
                } else if failed {
                    ContentUnavailableView("Lecture indisponible", systemImage: "book.closed",
                        description: Text("Vérifiez que le dossier Corpus et la police Hafs figurent dans les ressources de l’application."))
                } else {
                    ZStack {
                        Palette.mulberry.ignoresSafeArea()
                        Image("LafzyaLight").accessibilityLabel("Lafzya")
                    }.task {
                        do {
                            guard let url = Bundle.main.resourceURL,
                                  UIFont(name: Typeface.hafs, size: 32) != nil
                            else { throw CocoaError(.fileNoSuchFile) }
                            reader = try Reader(corpus: Corpus(directory: url.appendingPathComponent("Corpus")))
                        } catch { failed = true }
                    }
                }
            }
            .environment(\.locale, Locale(identifier: "fr_FR"))
            .environment(\.layoutDirection, .leftToRight)
        }
    }
}

struct Welcome: View {
    @Bindable var reader: Reader
    let finish: (Bool) -> Void
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step = 0
    @State private var permission = AVAudioApplication.shared.recordPermission
    @State private var requesting = false
    private var allowed: Bool { permission == .granted }
    private var denied: Bool { permission == .denied }

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                LafzyaSignature(light: false)
                Spacer()
                Button("Passer") { finish(false) }.frame(minHeight: 44)
            }
            ScrollView {
                VStack(spacing: 20) {
                    ZStack {
                        Circle().fill(Palette.sunrise).frame(width: 132, height: 132)
                        Image(systemName: step == 0 ? "book.pages" : step == 1 ? "hand.tap" : allowed ? "checkmark" : "mic.fill")
                            .font(.system(size: 50, weight: .medium))
                    }.padding(.top, step == 0 ? 8 : 36).accessibilityHidden(true)
                    Text(step == 0 ? "Bienvenue sur Lafzya" : step == 1 ? "Lis à ton rythme" : allowed ? "Le micro est prêt" : "Récite où tu veux")
                        .font(.system(.largeTitle, design: .serif).bold())
                        .multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
                    if step == 0 {
                        Text("Lis le Coran en arabe, découvre le sens de chaque mot et révise de mémoire.")
                            .multilineTextAlignment(.center)
                        VStack(alignment:.leading,spacing:16) {
                            Text("Ton Moushaf").font(.headline)
                            Picker("Édition",selection:Binding(get:{ reader.edition },set:{ reader.setEdition($0) })) {
                                ForEach(Edition.allCases,id:\.self) { Text("\($0.rawValue)H").tag($0) }
                            }.pickerStyle(.segmented)
                            Toggle("Tajwid en couleurs",isOn:$reader.tajwid)
                                .tint(Palette(night:false).berry)
                            ArabicLabel(word:reader.word,size:38,palette:Palette(night:false),tajwid:reader.tajwid)
                                .frame(height:60).frame(maxWidth:.infinity)
                        }.padding(18).background(Palette.apricot.opacity(0.13),in:RoundedRectangle(cornerRadius:22))
                        Text("Tu pourras modifier ces choix dans Réglages.").font(.footnote)
                    } else if step == 1 {
                        tip("hand.tap", "Maintiens un mot pour lire le verset en français et ouvrir le tafsir.")
                        tip("mic.fill", "Maintiens le bouton en bas à droite pour écouter, réciter ou passer un test.")
                        tip("book", "Glisse la page vers la droite pour avancer. Ramène-la pour rester ici.")
                        tip("arrow.up.left.and.arrow.down.right", "Touche la page pour passer en plein écran ou retrouver les commandes.")
                        tip("eye.slash", "Masque le texte pour réviser. Dévoile un mot ou un verset si tu hésites.")
                    } else {
                        Text("Lafzya utilise le micro pour retrouver ton passage et surligner les mots pendant ta récitation. L’audio reste sur cet iPhone.")
                            .multilineTextAlignment(.center)
                        if denied {
                            tip("gearshape", "L’accès au micro est désactivé. Tu peux l’autoriser dans les réglages de l’iPhone ou continuer à lire.")
                        } else {
                            tip("mic", allowed ? "Lance un essai et récite quelques mots. Touche le carré pour arrêter." : "Autoriser le micro ne lance pas l’écoute. Tu choisis quand commencer.")
                        }
                    }
                }
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity)
                .id(step)
            }
            .scrollBounceBehavior(.basedOnSize)
            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { i in
                    Capsule().fill(i == step ? Palette.mulberry : Palette.guava.opacity(0.35))
                        .frame(width: i == step ? 22 : 7, height: 7)
                }
            }.accessibilityLabel("Étape \(step + 1) sur 3")
            Button {
                if step < 2 { step += 1 }
                else if allowed { finish(true) }
                else if denied {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                } else {
                    requesting = true
                    Task {
                        _ = await AVAudioApplication.requestRecordPermission()
                        permission = AVAudioApplication.shared.recordPermission
                        requesting = false
                    }
                }
            } label: {
                Text(step < 2 ? "Continuer" : allowed ? "Essayer la récitation" : denied ? "Ouvrir les réglages" : "Autoriser le micro")
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 54)
                    .foregroundStyle(.white).background(Palette.mulberry, in: Capsule())
            }.disabled(requesting)
            Button(step == 2 ? "Lire sans démarrer le micro" : step == 1 ? "Retour" : "Aller à la lecture") {
                if step == 1 { step = 0 } else { finish(false) }
            }.frame(minHeight: 44)
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .background(Color.white.ignoresSafeArea())
        .foregroundStyle(Palette.mulberry).tint(Palette.mulberry)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: step)
        .onChange(of: phase) { _, next in
            if next == .active { permission = AVAudioApplication.shared.recordPermission }
        }
    }

    private func tip(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).frame(width: 24).foregroundStyle(Palette(night: false).berry)
                .accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
