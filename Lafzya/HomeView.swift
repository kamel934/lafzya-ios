import SwiftUI

struct HomeView: View {
    let reader: Reader
    private var palette: Palette { Palette(night: reader.night) }

    @State private var tab = 0
    private let names = ["Accueil","Coran","Programme","Vocabulaire"]
    private let symbols = ["house","book","calendar","rectangle.stack"]

    var body: some View {
        VStack(spacing:0) {
            Group {
                switch tab {
                case 1: PassagePicker(reader:reader,startSearching:false).navigationTitle("Coran")
                case 2: CourseView(reader:reader)
                case 3: WordCardsHome(reader:reader)
                default: dashboard
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            Divider()
            HStack(spacing:0) {
                ForEach(names.indices,id:\.self) { i in
                    Button { tab = i } label: {
                        VStack(spacing:6) {
                            Image(systemName:symbols[i]).font(.title3)
                            Text(names[i]).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                        }.frame(maxWidth:.infinity,minHeight:58).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(tab == i ? palette.berry : palette.muted)
                    .accessibilityAddTraits(tab == i ? .isSelected : [])
                }
            }.padding(.horizontal,6).background(palette.card.ignoresSafeArea(edges:.bottom))
        }.background(palette.canvas)
        .onAppear { reader.refreshCourse() }
    }

    private var dashboard: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:17) {
                let place = reader.home ?? reader.position
                Button {
                    reader.returnHome()
                    reader.panel = nil
                } label: {
                    ZStack(alignment:.leading) {
                        Horizon()
                        VStack(alignment:.leading,spacing:9) {
                            Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide))).font(.caption.weight(.medium))
                            Text(Calendar.current.component(.hour,from:Date()) < 18 ? "Bonjour" : "Bonsoir")
                                .font(.system(.largeTitle,design:.serif).bold())
                            Text("\(reader.corpus.chapters[place.chapter-1].name) · \(place.verse == 0 ? "Basmala" : "Verset \(place.verse)") · p. \(reader.homePage)")
                                .font(.subheadline.weight(.medium))
                            Label("Reprendre",systemImage:"book.fill")
                                .font(.subheadline.bold()).padding(.horizontal,16).frame(height:40)
                                .foregroundStyle(Color.white).background(Palette.mulberry,in:Capsule())
                        }.padding(17).foregroundStyle(Palette.mulberry)
                    }.clipShape(RoundedRectangle(cornerRadius:23))
                }
                HStack(spacing:6) {
                    shortcut("Recherche","magnifyingglass",.search)
                    shortcut("Favoris","bookmark",.bookmarks)
                    shortcut("Erreurs","exclamationmark.circle",.history)
                    shortcut("Bilan","chart.bar",.readingLog)
                }
                NavigationLink(value:Panel.readingLog) { summary }
                if reader.course.settings != nil {
                    DayLesson(reader:reader)
                } else {
                    Button { tab = 2 } label: {
                        Label("Créer mon programme",systemImage:"calendar.badge.plus")
                            .font(.headline).frame(maxWidth:.infinity,minHeight:56)
                            .lafzyaCard(palette)
                    }
                }
                Text("Cette semaine").font(.system(.title3,design:.serif).bold())
                NavigationLink(value:Panel.readingLog) {
                    HStack {
                        ForEach(0..<7,id:\.self) { i in
                            let cal = Calendar.current
                            let offset = (cal.component(.weekday,from:Date()) + 5) % 7
                            let date = cal.date(byAdding:.day,value:i-offset,to:Date()) ?? Date()
                            VStack {
                                Text(String(Curriculum.names[Curriculum.weekdaysOrder[i]-1].prefix(1))).font(.caption.bold())
                                Circle().fill(reader.learning.active(date) ? palette.berry : palette.muted.opacity(0.15))
                                    .frame(width:13,height:13)
                            }.frame(maxWidth:.infinity)
                        }
                        Image(systemName:"chevron.right").font(.caption)
                    }.padding(15).lafzyaCard(palette)
                }
                if reader.recent.count > 1 {
                    Text("Lus récemment").font(.system(.title3,design:.serif).bold())
                    ForEach(Array(reader.recent.dropFirst().prefix(3))) { p in
                        Button { reader.open(p.chapter,at:p) } label: {
                            HStack {
                                Text(reader.corpus.chapters[p.chapter-1].name)
                                Spacer()
                                Text("Verset \(p.verse)").foregroundStyle(palette.muted)
                                Image(systemName:"chevron.right").font(.caption)
                            }.frame(minHeight:44)
                        }
                    }
                }
            }.padding(.horizontal,18).padding(.bottom)
        }.buttonStyle(.plain).foregroundStyle(palette.accent)
        .navigationTitle("Accueil")
        .toolbar {
            ToolbarItem(placement:.principal) {
                Image(reader.night ? "LafzyaTypeLight" : "LafzyaType")
                    .resizable().scaledToFit().frame(width:96,height:32)
                    .accessibilityLabel("Lafzya")
            }
            ToolbarItem(placement:.topBarTrailing) {
                NavigationLink(value:Panel.options) {
                    Image(systemName:"gearshape")
                }.accessibilityLabel("Réglages")
            }
        }
    }

    private func shortcut(_ title:String,_ symbol:String,_ panel:Panel) -> some View {
        NavigationLink(value:panel) {
            VStack(spacing:6) {
                Image(systemName:symbol).font(.title3).foregroundStyle(palette.berry)
                    .frame(width:44,height:44).background(Palette.guava.opacity(0.1),in:Circle())
                Text(title).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
            }.frame(maxWidth:.infinity)
        }
    }

    private var summary: some View {
        let totals = reader.study.totals
        let stats = totals.today
        let count = reader.corpus.chapters.reduce(0) { $0 + $1.count }
        let streak = reader.learning.streak()
        return VStack(alignment:.leading,spacing:18) {
            HStack {
                Text("Aujourd’hui").font(.system(.title2,design:.serif).bold())
                Spacer()
                if streak > 0 {
                    Label(streak == 1 ? "1 jour" : "\(streak) jours",systemImage:"flame.fill")
                        .foregroundStyle(Palette.apricot).font(.caption.bold())
                }
                Image(systemName:"chevron.right").font(.caption.bold())
            }
            HStack(spacing:4) {
                figure(ReadingLog.elapsed(reader.readLog.todaySeconds),"Temps actif")
                figure(stats.completed.formatted(),stats.completed == 1 ? "Verset récité" : "Versets récités")
                figure(stats.letters.formatted(),"Lettres lues")
            }
            VStack(spacing:8) {
                HStack {
                    Text("Coran lu").fontWeight(.medium)
                    Spacer()
                    Text("\(totals.unique.count) / \(count) versets").monospacedDigit()
                }.font(.caption)
                ProgressView(value:Double(totals.unique.count),total:Double(count))
                    .tint(Palette.apricot).environment(\.colorScheme,.dark)
            }
        }
        .foregroundStyle(Color.white)
        .padding(19)
        .background {
            LinearGradient(colors:[Palette.mulberry,Color(uiColor:UIColor(rgb:0x65213F))],
                           startPoint:.bottomLeading,endPoint:.topTrailing)
                .overlay(alignment:.topTrailing) {
                    ForEach(0..<10,id:\.self) { i in
                        RoundedRectangle(cornerRadius:14).stroke(Palette.apricot.opacity(0.13),lineWidth:0.65)
                            .frame(width:123,height:123).rotationEffect(.degrees(Double(i)*9))
                            .offset(x:62,y:-51)
                    }
                }.clipShape(RoundedRectangle(cornerRadius:23))
        }
        .accessibilityHint("Afficher ma progression, le calendrier et les statistiques de lecture")
    }

    private func figure(_ number:String,_ title:String) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Text(number).font(.system(size:23,weight:.semibold,design:.rounded))
                .monospacedDigit().foregroundStyle(Palette.apricot)
            Text(title).font(.caption)
        }.lineLimit(1).minimumScaleFactor(0.7)
            .frame(maxWidth:.infinity,alignment:.leading)
            .accessibilityElement(children:.combine)
    }

}

private struct Horizon: View {
    var body: some View {
        GeometryReader { area in
            let w = area.size.width, h = area.size.height
            ZStack(alignment:.bottomTrailing) {
                LinearGradient(colors:[Color(uiColor:UIColor(rgb:0xFFF4E4)),Color(uiColor:UIColor(rgb:0xFFCEAD))],
                    startPoint:.leading,endPoint:.trailing)
                Circle().fill(Color.white.opacity(0.63)).frame(width:76,height:76).offset(x:-16,y:-73)
                ForEach(0..<3,id:\.self) { i in
                    let height = h * [0.61,0.84,0.46][i]
                    VStack(spacing:0) {
                        Image(systemName:"arrowtriangle.up.fill").font(.system(size:12)).scaleEffect(x:0.68,y:1.55)
                        Rectangle().frame(width:7,height:16)
                        Rectangle().frame(width:12,height:4)
                        Rectangle().frame(width:8,height:height-32)
                    }.foregroundStyle(Palette.mulberry.opacity(0.21))
                        .offset(x:-w * [0.31,0.065,0.40][i])
                }
                Path { p in
                    p.move(to:CGPoint(x:w-113,y:h))
                    p.addLine(to:CGPoint(x:w-113,y:h-45))
                    p.addCurve(to:CGPoint(x:w-69,y:h-104),control1:CGPoint(x:w-123,y:h-82),control2:CGPoint(x:w-74,y:h-80))
                    p.addCurve(to:CGPoint(x:w-25,y:h-45),control1:CGPoint(x:w-63,y:h-80),control2:CGPoint(x:w-15,y:h-82))
                    p.addLine(to:CGPoint(x:w-25,y:h))
                }.fill(Palette.mulberry.opacity(0.36))
                ForEach(0..<9,id:\.self) { n in
                    Capsule().fill(Color.white.opacity(0.49)).frame(width:5,height:26)
                        .offset(x:CGFloat(-30-9*n),y:-9)
                }
                Image(systemName:"moon.fill").font(.caption2).foregroundStyle(Palette.mulberry.opacity(0.5))
                    .offset(x:-63,y:-102)
            }
        }
    }
}
