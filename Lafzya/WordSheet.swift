import SwiftUI
import UIKit

// La fiche du mot choisi, posée sur la barre : le mot entre ses voisins, sa racine, puis ses passages.
// Elle suit le mot sélectionné. La page reste visible au-dessus et ne bouge pas.
struct WordSheet: View {
    static let height: CGFloat = 228
    let reader: Reader
    let ink: BarInk
    // Vrai quand le mot vient d’être ajouté au vocabulaire, faux quand il vient d’en être retiré.
    let announce: (Bool) -> Void
    // Un niveau ouvert depuis un mot ne vaut que pour lui : un autre mot revient toujours à sa fiche.
    @State private var opened: (word: Position, level: Level)?
    @Environment(\.accessibilityReduceMotion) private var reduced

    private enum Level: Equatable {
        case word, root
        case passages(Roots.Lemma, fromRoot: Bool)
    }

    private var word: Position { reader.position }
    private var level: Level {
        guard let opened, opened.word == word else { return .word }
        return opened.level
    }

    var body: some View {
        let entry = reader.roots?.entry(at:word)
        ZStack(alignment:.top) {
            switch level {
            case .word: card(entry)
            case .root:
                if let entry, let root = entry.root { family(root,here:entry.lemma) }
            case .passages(let lemma, let fromRoot):
                PassageList(reader:reader,ink:ink,lemma:lemma,
                            title:fromRoot ? lemma.form : Roots.Form(reader.word.arabic,mask:entry?.mask ?? 0),
                            origin:fromRoot ? "Revenir aux mots de cette racine" : "Revenir à la fiche du mot",
                            back:{ go(fromRoot ? .root : .word) },choose:show)
            }
        }
        .frame(maxWidth:.infinity,alignment:.top)
        .frame(height:level == .word ? Self.height : 358,alignment:.top)
        .overlay(alignment:.bottom) { ink.rule.frame(height:1).padding(.horizontal,20) }
        .animation(reduced ? nil : .easeOut(duration:0.2),value:level)
        .onChange(of:word) { _,_ in opened = nil }
        #if DEBUG && targetEnvironment(simulator)
        .task {
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-Racine") { go(.root) }
            else if args.contains("-Passages"), let entry { go(.passages(entry.lemma,fromRoot:false)) }
        }
        #endif
    }

    private func go(_ next:Level) { opened = (word,next) }

    // Un passage devient le mot de la page et de la fiche.
    private func show(_ p:Position) {
        opened = nil
        reader.select(p,focusWord:true)
    }

    // MARK: Le mot

    private func card(_ entry:Roots.Entry?) -> some View {
        VStack(spacing:0) {
            WordStrip(reader:reader,ink:ink,mask:entry?.mask ?? 0).frame(height:92)
            sense.frame(height:44)
            origin(entry).frame(height:44).padding(.top,-5)
            HStack(spacing:8) {
                if let entry { places(entry.lemma) }
                learn
            }.padding(.horizontal,20).padding(.top,-1)
        }
    }

    private var sense: some View {
        let title = reader.word.heading
        let long = title.count > 27
        return Text(title).font(.system(size:long ? 18 : 23,weight:.bold)).tracking(-0.2)
            .lineLimit(long ? 2 : 1).minimumScaleFactor(0.7).multilineTextAlignment(.center)
            .padding(.horizontal,24)
            // Sur deux lignes, le sens descend un peu : les signes sous le mot arabe ne le touchent pas.
            .offset(y:long ? 4 : 0)
            .contentTransition(.opacity)
            .animation(reduced ? nil : .easeOut(duration:0.2),value:title)
    }

    @ViewBuilder private func origin(_ entry:Roots.Entry?) -> some View {
        let kind = (entry?.lemma.kind ?? reader.learning.category(word.numbered))?.label ?? ""
        if let root = entry?.root {
            if root.words > 1 {
                Button { go(.root) } label: { origin(kind,root,more:true) }
                    .accessibilityLabel("\(kind), racine \(root.letters)")
                    .accessibilityHint("Voir les \(root.words) mots de cette racine")
            } else {
                origin(kind,root,more:false).accessibilityElement(children:.combine)
            }
        } else {
            Text(kind).font(.system(size:15,weight:.medium)).foregroundStyle(ink.soft)
        }
    }

    private func origin(_ kind:String,_ root:Roots.Root,more:Bool) -> some View {
        HStack(spacing:7) {
            Text(kind + ", racine").font(.system(size:15,weight:.medium)).foregroundStyle(ink.soft)
            Text(root.letters).font(.custom(Typeface.hafs,fixedSize:26)).foregroundStyle(Color(uiColor:ink.root))
            if more {
                Image(systemName:"chevron.right").font(.system(size:12,weight:.bold)).foregroundStyle(ink.soft)
            }
        }
        .lineLimit(1).padding(.horizontal,14).frame(height:44)
    }

    @ViewBuilder private func places(_ lemma:Roots.Lemma) -> some View {
        let title = lemma.frequency + " dans le Coran"
        if lemma.uses > 1 {
            Button { go(.passages(lemma,fromRoot:false)) } label: {
                HStack(spacing:6) {
                    Text(title).minimumScaleFactor(0.8)
                    Image(systemName:"chevron.right").font(.system(size:12,weight:.bold))
                }
                .font(.system(size:14.5,weight:.semibold)).monospacedDigit().lineLimit(1)
                .padding(.horizontal,13).frame(maxWidth:.infinity).frame(height:44)
                .background(ink.key,in:Capsule())
            }
            .accessibilityLabel(title)
            .accessibilityHint("Voir ses passages")
        } else {
            Text(title).font(.system(size:14.5,weight:.medium)).lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(ink.soft).frame(maxWidth:.infinity).frame(height:44)
        }
    }

    private var learn: some View {
        let target = word.numbered
        let on = reader.learning.isStudied(target)
        return Button {
            reader.learning.setStudied(!on,for:target)
            announce(!on)
        } label: {
            HStack(spacing:6) {
                Image(systemName:on ? "checkmark" : "plus").font(.system(size:14,weight:.bold)).frame(width:17)
                    .contentTransition(.opacity)
                Text("À apprendre").fixedSize()
            }
            .font(.system(size:14.5,weight:.semibold)).lineLimit(1)
            .foregroundStyle(on ? ink.litText : ink.text)
            .padding(.horizontal,17).frame(height:44)
            .background(on ? ink.lit : ink.key,in:Capsule())
            .animation(reduced ? nil : .easeOut(duration:0.15),value:on)
        }
        .disabled(!reader.learning.hasTranslation(target))
        .accessibilityLabel("À apprendre")
        .accessibilityAddTraits(on ? .isSelected : [])
        .sensoryFeedback(.selection,trigger:on)
    }

    // MARK: Sa racine

    private func family(_ root:Roots.Root,here:Roots.Lemma) -> some View {
        let list = reader.roots?.family(of:root) ?? []
        return VStack(spacing:0) {
            SheetHeader(title:"\(list.count) mots de cette racine",back:"Revenir à la fiche du mot",
                        close:{ go(.word) }) {
                Text(root.letters).font(.custom(Typeface.hafs,fixedSize:31)).foregroundStyle(Color(uiColor:ink.root))
            }
            ScrollView {
                LazyVStack(spacing:0) {
                    ForEach(list) { lemma in relative(lemma,here:lemma.id == here.id) }
                }.padding(.bottom,16)
            }
        }
    }

    private func relative(_ lemma:Roots.Lemma,here:Bool) -> some View {
        let kind = lemma.kind?.label ?? ""
        let title = lemma.meaning.prefix(1).uppercased() + lemma.meaning.dropFirst()
        let count = lemma.uses == 1 ? "une seule fois" : lemma.frequency
        return Button { go(.passages(lemma,fromRoot:true)) } label: {
            HStack(spacing:14) {
                VStack(alignment:.leading,spacing:1) {
                    Text(title).font(.system(size:16.5,weight:.semibold)).multilineTextAlignment(.leading)
                    Text("\(kind), \(count)").font(.system(size:13.5,weight:.medium)).foregroundStyle(ink.soft)
                }.frame(maxWidth:.infinity,alignment:.leading)
                ArabicWord(form:lemma.form,size:30,ink:ink).frame(height:42)
            }
            .modifier(SheetRow(ink:ink,here:here,space:6))
        }
        .accessibilityLabel("\(lemma.form.text), \(title), \(kind), \(count)")
        .accessibilityHint("Voir ses passages")
        .accessibilityAddTraits(here ? .isSelected : [])
    }
}

private extension Roots.Lemma {
    // Des chiffres groupés à la française, comme dans le reste de l’application.
    var frequency: String {
        uses == 1 ? "Une seule fois" : uses.formatted(.number.locale(Locale(identifier:"fr_FR"))) + "\u{00A0}fois"
    }
}

// Tous les passages d’un mot, dans l’ordre du Coran. Chaque ligne est lue quand elle s’affiche.
private struct PassageList: View {
    let reader: Reader
    let ink: BarInk
    let lemma: Roots.Lemma
    let title: Roots.Form
    let origin: String
    let back: () -> Void
    let choose: (Position) -> Void
    @State private var uses: [Roots.Use] = []

    var body: some View {
        VStack(spacing:0) {
            SheetHeader(title:lemma.frequency + " dans le Coran",back:origin,close:back) {
                ArabicWord(form:title,size:31,ink:ink).frame(height:50)
            }
            ScrollView {
                LazyVStack(spacing:0) {
                    ForEach(uses) { use in row(use) }
                }.padding(.bottom,16)
            }
        }.onAppear { uses = reader.roots?.uses(of:lemma) ?? [] }
    }

    private func row(_ use:Roots.Use) -> some View {
        let passage = reader.roots?.passage(use,in:reader.corpus)
        let here = use.position == reader.position.numbered
        return Button { choose(use.position) } label: {
            HStack(alignment:.top,spacing:14) {
                VStack(alignment:.leading,spacing:3) {
                    Text(passage?.french ?? "").font(.system(size:16,weight:.medium)).lineSpacing(3)
                        .multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true)
                    Text(reader.place(use.position)).font(.system(size:13.5,weight:.medium)).foregroundStyle(ink.soft)
                }.frame(maxWidth:.infinity,alignment:.leading)
                if let passage { ArabicWord(form:passage.form,size:26,ink:ink).frame(height:44) }
            }
            .modifier(SheetRow(ink:ink,here:here,space:10))
        }
        .accessibilityHint("Aller à ce mot")
        .accessibilityAddTraits(here ? .isSelected : [])
    }
}

private struct SheetHeader<Trailing:View>: View {
    let title: String
    let back: String
    let close: () -> Void
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing:0) {
            Button(action:close) {
                Image(systemName:"chevron.left").font(.system(size:18,weight:.bold)).frame(width:44,height:48)
            }.accessibilityLabel(back)
            Text(title).font(.system(size:19,weight:.bold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth:.infinity,alignment:.leading)
                .accessibilityAddTraits(.isHeader)
            trailing()
        }
        .padding(.leading,6).padding(.trailing,22).padding(.top,4).frame(height:56)
    }
}

private struct SheetRow: ViewModifier {
    let ink: BarInk
    let here: Bool
    let space: CGFloat
    func body(content:Content) -> some View {
        content
            .padding(.horizontal,22).padding(.vertical,space)
            .background(here ? ink.lit.opacity(0.55) : Color.clear)
            .overlay(alignment:.top) { ink.rule.frame(height:1).padding(.horizontal,22) }
    }
}

// Le mot en grand entre ses voisins, de droite à gauche comme dans le verset.
// Toucher un voisin ou glisser amène un autre mot au centre.
private struct WordStrip: View {
    let reader: Reader
    let ink: BarInk
    let mask: Int
    @GestureState(resetTransaction:Transaction(animation:.easeOut(duration:0.3))) private var drag = CGFloat.zero

    var body: some View {
        WordRow(reader:reader,ink:ink,mask:mask)
            .offset(x:drag)
            .mask {
                // Les bords s’effacent. En hauteur, les signes d’un mot peuvent dépasser la bande.
                GeometryReader { area in
                    let side = 74 / max(1,area.size.width), clear = 14 / max(1,area.size.width)
                    LinearGradient(stops:[.init(color:.clear,location:clear),.init(color:.black,location:side),
                                          .init(color:.black,location:1 - side),.init(color:.clear,location:1 - clear)],
                                   startPoint:.leading,endPoint:.trailing)
                }.padding(.vertical,-14)
            }
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance:8).updating($drag) { value,offset,_ in
                offset = value.translation.width
            }.onEnded { value in
                // Tirer le mot vers la droite fait venir celui de gauche, donc le suivant.
                let next = value.translation.width > 0
                guard abs(value.translation.width) > 26, next ? reader.hasNextWord : reader.hasPreviousWord else { return }
                reader.step(next ? 1 : -1,focusWord:true)
            })
    }
}

// Les mots de la bande, à part : le doigt qui glisse les déplace sans les mesurer de nouveau.
private struct WordRow: View {
    let reader: Reader
    let ink: BarInk
    let mask: Int
    @Environment(\.accessibilityReduceMotion) private var reduced
    private let size: CGFloat = 54

    private struct Item: Identifiable {
        let id: Position
        let form: Roots.Form
        var x: CGFloat = 0
        var scale: CGFloat = 0.5
    }

    // Quatre voisins de chaque côté remplissent les écrans les plus larges. Le mot d’un autre verset
    // attend hors de vue : la fiche montre toujours un seul verset à la fois.
    private func items(in width:CGFloat) -> [Item] {
        let book = reader.reading, middle = book.distance(reader.position)
        let font = Typeface.font(size)
        func item(_ offset:Int,_ mask:Int = 0) -> (Item,CGFloat) {
            let p = book.position(at:offset)
            let form = Roots.Form(book.verse(p.verse).words[p.index].arabic,mask:mask)
            return (Item(id:p,form:form),(form.text as NSString).size(withAttributes:[.font:font]).width)
        }
        var (center,room) = item(middle,mask)
        center.scale = min(1,max(120,width - 148) / max(1,room))
        room *= center.scale
        var list = [center]
        for side in [1,-1] {
            var edge = room / 2, verse = center.id.verse
            for step in 1...4 {
                let offset = middle + side * step
                guard offset >= 0, offset < book.wordCount else { break }
                var (next,full) = item(offset)
                full *= next.scale
                edge += next.id.verse == verse ? 26 : 236
                next.x = -CGFloat(side) * (edge + full / 2)
                edge += full
                verse = next.id.verse
                list.append(next)
            }
        }
        return list
    }

    var body: some View {
        GeometryReader { area in
            ZStack {
                ForEach(items(in:area.size.width)) { item in
                    let main = item.id == reader.position
                    ArabicWord(form:item.form,size:size,ink:ink,quiet:!main)
                        // Un mot de deux lettres reste facile à toucher.
                        .contentShape(Rectangle().inset(by:-24))
                        .onTapGesture { if !main { reader.select(item.id,focusWord:true) } }
                        .scaleEffect(item.scale)
                        .offset(x:item.x,y:8)
                        .accessibilityHidden(!main)
                }
            }
            .frame(width:area.size.width,height:area.size.height)
            .animation(reduced ? nil : .easeOut(duration:0.3),value:reader.position)
        }
    }
}

// Un mot arabe avec les lettres de sa racine en couleur. Une marge laisse passer les signes
// qui dépassent de la ligne, sans compter dans la mise en page.
struct ArabicWord: View {
    let form: Roots.Form
    let size: CGFloat
    let ink: BarInk
    var quiet = false

    var body: some View {
        let margin = size * 0.16
        ArabicLabel(form:form,size:size,margin:margin,color:UIColor(quiet ? ink.soft : ink.text),
                    root:quiet ? nil : ink.root)
            .fixedSize().padding(-margin)
    }
}
