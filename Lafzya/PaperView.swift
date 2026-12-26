import SwiftUI

// Le Moushaf papier : montrer un mot imprimé ouvre sa fiche, avec les mêmes pièces que le lecteur.
// L’image prend la place de la page. La fiche et la barre gardent la leur, donc rien ne bouge.
struct PaperView: View {
    let reader: Reader
    // Vrai pour continuer sur cette page dans l’app, faux pour retrouver sa propre lecture.
    let close: (Bool) -> Void
    @State private var camera = PaperCamera()
    @State private var found = 0
    @State private var learned: Bool?
    @State private var done = false
    @Environment(\.openURL) private var openURL
    private var ink: BarInk { Palette(night:reader.night).bar }

    var body: some View {
        GeometryReader { area in
            let margin = ReaderLayout.margin(bottom:area.safeAreaInsets.bottom)
            let screen = area.size.height + area.safeAreaInsets.top + area.safeAreaInsets.bottom
            let size = CGSize(width:area.size.width,height:max(0,screen - WordSheet.height - ReaderLayout.dock - margin + 26))
            ZStack(alignment:.top) {
                PaperPicture(reader:reader,camera:camera,marked:found > 0,size:size)
                sheet.padding(.bottom,margin)
                    .background {
                        UnevenRoundedRectangle(topLeadingRadius:26,topTrailingRadius:26,style:.continuous)
                            .fill(ink.sheet).shadow(color:.black.opacity(0.3),radius:22,y:-4)
                    }
                    .frame(height:screen,alignment:.bottom)
            }.ignoresSafeArea()
        }
        .background(ink.sheet.ignoresSafeArea())
        .buttonStyle(ReaderControlStyle())
        .foregroundStyle(ink.text)
        .statusBarHidden()
        .sensoryFeedback(.selection,trigger:found)
        .task {
            reader.beginVisit()
            camera.choose = { p in
                learned = nil
                reader.select(p,focusWord:true)
                reader.learning.encounter([p])
                found += 1
            }
            await camera.start(reader.corpus)
        }
        .task(id:learned) {
            guard learned != nil else { return }
            try? await Task.sleep(for:.seconds(4))
            if !Task.isCancelled { learned = nil }
        }
        .onDisappear {
            camera.stop()
            if !done { reader.returnHome() }
        }
    }

    private func finish(_ open:Bool) {
        done = true
        // Un mot montré pendant la fermeture ne doit plus déplacer la lecture.
        camera.choose = { _ in }
        if open {
            if reader.study.masked { reader.toggleMask() }
            reader.endVisit()
        } else { reader.returnHome() }
        close(open)
    }

    private var sheet: some View {
        VStack(spacing:0) {
            if found > 0 {
                WordSheet(reader:reader,ink:ink) { learned = $0 }
                line.frame(height:ReaderLayout.line)
            } else { guide.frame(height:WordSheet.height + ReaderLayout.line) }
            row.frame(height:ReaderLayout.row)
        }
    }

    // MARK: Avant le premier mot

    private var advice: (title:String,detail:String) {
        switch camera.status {
        case .denied: return ("Autorisez l’appareil photo","Lafzya regarde la page pour retrouver le mot montré. L’image reste sur l’iPhone.")
        case .unavailable: return ("Appareil photo indisponible","Fermez les autres apps qui l’utilisent, puis rouvrez cet écran.")
        case .starting, .ready:
            if camera.lost { return ("Page non reconnue","Lafzya connaît les Moushafs de Médine de 604 pages. Montrez la page entière, bien éclairée.") }
            return ("Montrez un mot du doigt","Posez le doigt juste sous le mot, l’iPhone à plat au-dessus de la page. Vous pouvez aussi toucher le mot à l’écran.")
        }
    }

    private var guide: some View {
        let advice = advice
        return VStack(spacing:10) {
            Text(advice.title).font(.system(size:23,weight:.bold)).tracking(-0.2).accessibilityAddTraits(.isHeader)
            Text(advice.detail).font(.system(size:16,weight:.medium)).lineSpacing(4).foregroundStyle(ink.soft)
            if camera.status == .denied {
                BarKey(ink:ink,title:"Ouvrir les réglages") {
                    if let url = URL(string:UIApplication.openSettingsURLString) { openURL(url) }
                }.padding(.top,6)
            }
        }
        .multilineTextAlignment(.center).minimumScaleFactor(0.8)
        .padding(.horizontal,34).frame(maxWidth:.infinity,maxHeight:.infinity)
    }

    // MARK: Le mot montré

    @ViewBuilder private var line: some View {
        if let learned {
            BarMessage(ink:ink,title:learned ? "Ajouté à votre vocabulaire" : "Retiré de votre vocabulaire",
                       detail:learned ? "Dans le paquet « Choisis par vous »" : "Vous pouvez le remettre quand vous voulez") { EmptyView() }
        } else {
            VerseTranslation(reader:reader,tracking:false,focusedWord:reader.position,openPage:nil,enlarge:"",openWord:nil,wordOpen:true)
                .id(reader.position.key)
        }
    }

    private var row: some View {
        HStack(spacing:10) {
            VStack(alignment:.leading,spacing:1) {
                Text(found > 0 ? reader.reading.chapter.name : "Moushaf papier").font(.system(size:15.5,weight:.bold))
                Text(verbatim:place).font(.system(size:12.5,weight:.medium)).monospacedDigit().foregroundStyle(ink.soft)
            }
            .lineLimit(1).minimumScaleFactor(0.75)
            .frame(maxWidth:.infinity,alignment:.leading)
            .accessibilityElement(children:.combine)
            if found > 0 { BarKey(ink:ink,title:"Ouvrir la page",hint:"Continuer dans l’app") { finish(true) } }
            Button { finish(false) } label: {
                Image(systemName:"xmark").font(.system(size:19,weight:.bold)).foregroundStyle(Palette.mulberry)
                    .frame(width:50,height:50).background(Palette.sunrise,in:Circle())
            }
            .accessibilityLabel("Fermer")
            .accessibilityHint("Revenir à votre lecture")
        }.padding(.leading,24).padding(.trailing,14)
    }

    private var place: String {
        if found > 0 { return "Page \(reader.page), Juz \(reader.section.juz), Hizb \(reader.section.hizb)" }
        if let page = camera.page { return "Page \(page) reconnue" }
        return camera.status == .ready ? "Recherche de la page" : "Médine, 604 pages"
    }
}

// À part : l’analyse change le surlignage plusieurs fois par seconde, sans redessiner la fiche.
private struct PaperPicture: View {
    let reader: Reader
    let camera: PaperCamera
    let marked: Bool
    let size: CGSize

    var body: some View {
        let frame = PaperFrame(size:size)
        PaperImage(camera:camera,outline:marked ? camera.outline(of:reader.position).map(frame.onScreen) : [])
            .frame(width:size.width,height:size.height)
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace:.local) { camera.touch(frame.onImage($0)) }
            .onChange(of:size,initial:true) { _,_ in camera.fit(frame) }
    }
}
