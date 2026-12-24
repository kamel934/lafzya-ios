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
        VStack(spacing: 10) {
            HStack {
                LafzyaSignature(light: false)
                Spacer()
                if step > 0 { Button("Passer") { finish(false) }.frame(minHeight: 44) }
            }
            ScrollView {
                VStack(spacing: 20) {
                    if step != 0 {
                        ZStack {
                            Rosette().stroke(Palette(night:false).berry.opacity(0.35),lineWidth:0.9).frame(width:122,height:122)
                            Circle().fill(Palette.mulberry).frame(width:78,height:78)
                            Image(systemName: step == 1 ? "hand.tap" : allowed ? "checkmark" : "mic.fill")
                                .font(.system(size:30,weight:.medium)).foregroundStyle(Palette.apricot)
                        }.padding(.top, 22).accessibilityHidden(true)
                    }
                    if step == 0 {
                        editionChoices
                    } else {
                        Text(step == 1 ? "Lis à ton rythme" : allowed ? "Le micro est prêt" : "Récite où tu veux")
                            .font(.system(.largeTitle, design: .serif).bold())
                            .multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
                    }
                    if step == 1 {
                        tip("hand.tap", "Maintiens un mot pour lire son sens dans le verset, puis touche le mot orange pour ouvrir sa fiche.")
                        tip("mic.fill", "Touche le micro pour réciter. Maintiens-le pour écouter ou passer un test.")
                        tip("book", "Glisse la page vers la droite pour avancer. Ramène-la pour rester ici.")
                        tip("arrow.up.left.and.arrow.down.right", "Touche la page pour passer en plein écran ou retrouver la barre.")
                        tip("eye.slash", "Touche l’œil pour cacher le texte et réviser. Dévoile un mot ou un verset si tu hésites.")
                    } else if step == 2 {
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
                    .foregroundStyle(.white).background(Palette.mulberry,in:RoundedRectangle(cornerRadius:17,style:.continuous))
            }.disabled(requesting)
            Button(step == 2 ? "Lire sans démarrer le micro" : step == 1 ? "Retour" : "Aller à la lecture") {
                if step == 1 { step = 0 } else { finish(false) }
            }.frame(minHeight: 44)
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .background(Palette(night:false).canvas.ignoresSafeArea())
        .environment(\.colorScheme,.light)
        .foregroundStyle(Palette.mulberry).tint(Palette.mulberry)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: step)
        .onChange(of: phase) { _, next in
            if next == .active { permission = AVAudioApplication.shared.recordPermission }
        }
    }

    private var editionChoices: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Choisis ton Moushaf")
                .font(.system(size:29,weight:.bold,design:.serif))
                .accessibilityAddTraits(.isHeader)
            Text("Compare le même passage dans trois éditions de Médine, en lecture de Hafs.")
                .font(.subheadline).foregroundStyle(Palette(night:false).muted)
                .fixedSize(horizontal:false,vertical:true).padding(.bottom,5)
            ForEach(Edition.allCases,id:\.self) { edition in
                editionRow(edition)
            }
            Toggle(isOn:$reader.tajwid) {
                Label("Tajwid en couleurs",systemImage:"paintpalette.fill").font(.headline)
            }.tint(Palette(night:false).berry).padding(.horizontal,14).frame(minHeight:58)
                .lafzyaCard(Palette(night:false))
            Text("Tu pourras modifier ces choix dans les réglages.")
                .font(.footnote).foregroundStyle(Palette(night:false).muted)
        }
    }

    private func editionRow(_ edition:Edition) -> some View {
        let on = reader.edition == edition
        let color = Palette(night:false).berry
        return Button {
            if !on { reader.setEdition(edition) }
        } label: {
            HStack(spacing:10) {
                VStack(alignment:.leading,spacing:4) {
                    Text("MÉDINE").font(.system(size:10,weight:.semibold)).tracking(1.0).foregroundStyle(Palette(night:false).muted)
                    Text("\(String(edition.rawValue))H").font(.system(size:20,weight:.bold,design:.serif))
                    if edition == .madani1441 {
                        Text("Par défaut").font(.caption2.weight(.semibold)).foregroundStyle(color)
                    }
                }.frame(width:72,alignment:.leading)
                EditionSample(directory:reader.corpus.mushaf.pdf.deletingLastPathComponent(),edition:edition,tajwid:reader.tajwid)
                    .aspectRatio(442/185.0,contentMode:.fit)
                    .clipShape(RoundedRectangle(cornerRadius:9))
                    .accessibilityHidden(true)
                Image(systemName:on ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(on ? color : Palette.mulberry.opacity(0.30))
            }
            .padding(12).frame(maxWidth:.infinity,minHeight:90)
            .lafzyaCard(Palette(night:false),selected:on)
        }.buttonStyle(.plain)
        .accessibilityLabel(edition.title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func tip(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).frame(width: 24).foregroundStyle(Palette(night: false).berry)
                .accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

// Même fenêtre de la page 603 pour les trois éditions. Seuls les PDF sont ouverts,
// sans charger trois fois les cartes de positions du lecteur.
private struct EditionSample: UIViewRepresentable {
    let directory: URL
    let edition: Edition
    let tajwid: Bool

    func makeUIView(context:Context) -> SamplePaper { SamplePaper() }
    func updateUIView(_ view:SamplePaper,context:Context) {
        let separate = edition == .madani1405 && tajwid
        let url = directory.appendingPathComponent(separate ? "Tajwid1405.pdf" : "Moushaf\(edition.rawValue).pdf")
        let page = 603 + (tajwid && !separate ? 604 : 0)
        view.show(url,page)
    }

    final class SamplePaper: UIView {
        private var document: CGPDFDocument?
        private var file: URL?
        private var sheet = 0

        func show(_ url:URL,_ number:Int) {
            guard url != file || number != sheet else { return }
            if url != file { document = CGPDFDocument(url as CFURL); file = url }
            sheet = number
            contentMode = .redraw
            backgroundColor = .white
            setNeedsDisplay()
        }

        override func draw(_ rect:CGRect) {
            guard let page = document?.page(at:sheet), let ctx = UIGraphicsGetCurrentContext() else { return }
            let scale = min(bounds.width/442,bounds.height/185)
            ctx.saveGState()
            ctx.translateBy(x:bounds.midX-225*scale,y:bounds.midY+(740-115)*scale)
            ctx.scaleBy(x:scale,y:-scale)
            ctx.drawPDFPage(page)
            ctx.restoreGState()
        }
    }
}
