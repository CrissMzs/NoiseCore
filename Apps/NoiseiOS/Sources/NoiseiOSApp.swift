import SwiftUI
import Combine
import UIKit
import UniformTypeIdentifiers
import NoiseCore

@main
@MainActor
struct NoiseiOSApp:App{
    @StateObject private var model=MobileModel()
    @AppStorage("ios.theme") private var theme="Oscuro"
    @Environment(\.scenePhase) private var phase
    var body:some Scene{
        WindowGroup{
            MobileRoot(model:model)
                .preferredColorScheme(theme=="Claro" ? .light:theme=="Sistema" ? nil:.dark)
                .task{await model.startup()}
                .onChange(of:phase){_,new in
                    if new == .background{model.transferScene(false);model.player.persist();model.saveListening()}
                    if new == .active{model.transferScene(true);model.refresh();model.syncStats()}
                }
        }
    }
}
struct NoiseLogo:View{
    var body:some View{HStack(spacing:3){ForEach([8,15,25,15,8].indices,id:\.self){i in Capsule().frame(width:3,height:CGFloat([8,15,25,15,8][i]))}}.accessibilityHidden(true)}
}
struct MobileSurface{
    var theme:String
    var dark:Bool
    private func hex(_ n:UInt32)->Color{Color(red:Double((n>>16)&255)/255,green:Double((n>>8)&255)/255,blue:Double(n&255)/255)}
    var background:Color{theme=="Monocromático" ? hex(0x202020):theme=="OLED" ? .black:dark ? hex(0x171520):hex(0xfaf9fd)}
    var panel:Color{theme=="Monocromático" ? hex(0x303030):theme=="OLED" ? .black:dark ? hex(0x211e2c):.white}
    var raised:Color{theme=="Monocromático" ? hex(0x303030):theme=="OLED" ? hex(0x101010):dark ? hex(0x252132):.white}
    var soft:Color{theme=="Monocromático" ? hex(0x292929):theme=="OLED" ? hex(0x151515):dark ? hex(0x282435):hex(0xf0edf7)}
    var line:Color{theme=="Monocromático" ? hex(0x414141):theme=="OLED" ? hex(0x292929):dark ? hex(0x353041):hex(0xe9e5f0)}
    var muted:Color{theme=="Monocromático" ? hex(0xb4b4b4):dark ? hex(0xb6b0c2):hex(0x696576)}
    var accent:Color{theme=="Monocromático" ? .white:dark ? hex(0xb5a3ff):hex(0x7761cc)}
    var accentSoft:Color{theme=="Monocromático" ? hex(0x414141):theme=="OLED" ? hex(0x251c3b):dark ? hex(0x3b315c):hex(0xece7ff)}
}
private enum MobileRoute:Hashable{case favorites,downloads,playlist(String),album(String),artist(String),genre(String),recent,playlists,songs,bookmarks,settings,experience(MobileExperience),storeCollection(StoreItem)}
private enum MobileSearchFilter:String,CaseIterable{case all="Todo",songs="Canciones",artists="Artistas",albums="Álbumes",playlists="Playlists",genres="Géneros"}
@MainActor
struct MobileRoot:View{
    @ObservedObject var model:MobileModel
    @Environment(\.colorScheme) private var scheme
    @AppStorage("ios.theme") private var theme="Oscuro"
    @State private var tab=0
    @State private var search=""
    @State private var searchFilter=MobileSearchFilter.all
    @State private var searchLimit=40
    @State private var searchHistory:[String]=[]
    @State private var globalSearch=false
    @State private var globalRows:[StoreItem]=[]
    @State private var globalLoading=false
    @State private var globalError:String?
    @State private var heroIndex=0
    @State private var featureCurrent:Track?
    @State private var homePicks:HomePicks?
    @State private var homeAdded:[Track]=[]
    @State private var flowBusy=false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showPlayer=false
    @State private var showSettings=false
    @State private var showShare=false
    @State private var showImport=false
    @State private var showTransfers=false
    @State private var showCloudImport=false
    @State private var annual:AnnualWrapped?
    @State private var monthly=false
    @State private var newPlaylist=false
    @State private var name=""
    @State private var path:[MobileRoute]=[]
    private var colors:MobileSurface{MobileSurface(theme:theme,dark:scheme == .dark)}
    var body:some View{
        NavigationStack(path:$path){
            ScrollView{
                VStack(alignment:.leading,spacing:16){
                    topHeader
                    switch tab{
                    case 0:home
                    case 1:searchPage
                    default:libraryPage
                    }
                }.padding(.horizontal,18).padding(.top,12).padding(.bottom,24)
                    .frame(maxWidth:900).frame(maxWidth:.infinity)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(colors.background.ignoresSafeArea())
            .toolbar(.hidden,for:.navigationBar)
            .navigationDestination(for:MobileRoute.self){route in
                if case .experience(let experience)=route{MobileExperiencePage(model:model,experience:experience).background(colors.background).toolbar(.visible,for:.navigationBar)}
                else if case .storeCollection(let item)=route{MobileStoreCollection(model:model,item:item).toolbar(.visible,for:.navigationBar)}
                else{ScrollView{destination(route).padding(18)}.background(colors.background).toolbar(.visible,for:.navigationBar)}
            }
        }
        .safeAreaInset(edge:.bottom,spacing:0){
                VStack(spacing:0){
                    MobileMiniPlayer(model:model,player:model.player,surface:colors,expand:{showPlayer=true},transfers:{showTransfers=true})
                    Divider()
                    HStack(spacing:5){
                        tabButton(0,"Inicio","house")
                        tabButton(1,"Buscar","magnifyingglass")
                        tabButton(2,"Biblioteca","books.vertical")
                        if featureCurrent==nil,model.member != nil{MobileTransferButton(model:model,importer:model.importer){showTransfers=true}}
                    }.padding(.horizontal,10).padding(.vertical,5).frame(height:66).background(colors.panel)
                }.background(colors.background)
        }
        .tint(colors.accent)
        .onReceive(model.player.$track.removeDuplicates()){featureCurrent=$0}
        .task(id:model.member?.id ?? "guest"){
            searchHistory=UserDefaults.standard.stringArray(forKey:historyKey) ?? []
            if model.member != nil && model.online && !model.offline{try? await model.refreshSocial()}
        }
        .task(id:globalKey){await runGlobalSearch()}
        .task(id:homeRefreshKey){await refreshHomeHighlights()}
        .sheet(isPresented:$showSettings){MobileSettings(model:model)}
        .sheet(isPresented:$showShare){NavigationStack{MobileSharePage(model:model)}}
        .sheet(isPresented:$showTransfers){MobileTransferDashboard(model:model,importer:model.importer)}
        .sheet(isPresented:$showCloudImport){NavigationStack{MobileImportPage(importer:model.importer,telegram:model.telegramLink).toolbar{ToolbarItem(placement:.confirmationAction){Button("Listo"){showCloudImport=false}}}}}
        .fullScreenCover(item:$annual){summary in AnnualStoryDeck(summary:summary,artwork:{id in MobileArt(model:model,track:model.rows([id]).first)},close:{annual=nil},capsule:{model.edit(.init(.createCapsule,target:UUID().uuidString.lowercased(),text:summary.recap.capsuleName,trackIDs:summary.recap.capsule.map(\.trackID)));annual=nil;tab=2})}
        .fullScreenCover(isPresented:$monthly){MobileMonthlyStories(model:model,summary:WrappedSummary(rows:model.listening.rows))}
        .fullScreenCover(isPresented:$showPlayer){MobileNowPlaying(model:model,player:model.player,surface:colors,close:{showPlayer=false},openAlbum:{key in showPlayer=false;path.append(.album(key))},openArtist:{key in showPlayer=false;path.append(.artist(key))})}
        .fileImporter(isPresented:$showImport,allowedContentTypes:[.audio],allowsMultipleSelection:true){result in
            switch result{case .success(let urls):Task{await model.importFiles(urls)};case .failure(let error):model.notice=error.localizedDescription}
        }
        .alert("Nueva playlist",isPresented:$newPlaylist){TextField("Nombre",text:$name);Button("Crear"){model.createPlaylist(name);name=""};Button("Cancelar",role:.cancel){}}
        .alert("Nøise",isPresented:Binding(get:{model.notice != nil},set:{if !$0{model.notice=nil}})){Button("Aceptar"){model.notice=nil}}message:{Text(model.notice ?? "")}
    }
    private var topHeader:some View{
        HStack(spacing:10){
            if tab==0{
                VStack(alignment:.leading,spacing:4){
                    HStack(spacing:8){NoiseLogo().foregroundStyle(colors.accent);Text("Nøise").font(.system(size:27,weight:.heavy)).tracking(0.5)}
                    Text(MomentPeriod.at().greeting).font(.system(size:12)).foregroundStyle(colors.muted).padding(.leading,37)
                }
            }else{
                VStack(alignment:.leading,spacing:4){
                    Text(tab==1 ? "Buscar":"Biblioteca").font(.system(size:33,weight:.heavy)).tracking(-1.1)
                    if tab==2{Text("Tu espacio musical").font(.system(size:14)).foregroundStyle(colors.muted)}
                }
            }
            Spacer(minLength:6)
            if model.member != nil{
                Button{showShare=true}label:{Image(systemName:"person.2.wave.2").font(.system(size:19)).frame(width:38,height:38).background(colors.soft,in:Circle())}
            }
            if model.member != nil,featureCurrent==nil{
                Button{showShare=true}label:{Image(systemName:"antenna.radiowaves.left.and.right").font(.system(size:20)).frame(width:32,height:35)}.accessibilityLabel("Transmitir")
            }
            Menu{
                Button("Ajustes",systemImage:"gearshape"){showSettings=true}
                ForEach([MobileExperience.friends,.wrapped,.dna,.store,.sessions,.flow,.dj,.moments,.connections,.universe]){experience in
                    Button(experience.title,systemImage:experience.icon){path.append(.experience(experience))}
                }
                Button("Importar música",systemImage:"plus"){if model.member==nil{showImport=true}else{showCloudImport=true}}
            }label:{
                Group{
                    if let avatar=model.social?.profile.avatar,let data=PersonalCover.bytes(avatar),let ui=UIImage(data:data){Image(uiImage:ui).resizable().scaledToFill()}
                    else{Image(systemName:"person.crop.circle.fill").resizable().scaledToFit().foregroundStyle(colors.muted)}
                }.frame(width:33,height:33).clipShape(Circle())
            }.accessibilityLabel("Perfil y ajustes")
        }.buttonStyle(.plain).padding(.bottom,4)
    }
    private func tabButton(_ value:Int,_ title:String,_ symbol:String)->some View{
        Button{withAnimation(reduceMotion || model.lowPower ? nil:.easeInOut(duration:0.19)){if tab != value{tab=value};path=[]}}label:{
            VStack(spacing:5){Image(systemName:symbol).font(.system(size:22,weight:.medium));Text(title).font(.system(size:11,weight:.semibold))}
                .frame(maxWidth:.infinity).frame(height:53).background(tab==value ? colors.accentSoft:.clear,in:RoundedRectangle(cornerRadius:14)).foregroundStyle(tab==value ? colors.accent:colors.muted)
        }.buttonStyle(.plain).accessibilityAddTraits(tab==value ? .isSelected:[])
    }
    private var homeRefreshKey:String{
        [String(tab),model.member?.id ?? "guest",String(model.catalog.count),String(model.downloaded.count),String(model.online),String(model.offline),String(model.lowPower)].joined(separator:"|")
    }
    private func refreshHomeHighlights()async{
        homePicks=nil;homeAdded=[]
        guard tab==0 else{return}
        let key=homeRefreshKey
        while !Task.isCancelled{
            let rows=model.visible,stats=model.listening.rows,scope=model.member?.id ?? "guest"
            let result=await Task.detached(priority:.utility){
                (HomePicks(ids:rows.map(\.id),rows:stats,scope:scope),Array(rows.sorted{($0.createdAt ?? "")>($1.createdAt ?? "")}.prefix(10)))
            }.value
            guard !Task.isCancelled,key==homeRefreshKey else{return}
            homePicks=result.0;homeAdded=result.1
            do{try await Task.sleep(for:.seconds(model.lowPower ? 180:60))}catch{return}
        }
    }
    private var home:some View{
        VStack(alignment:.leading,spacing:16){
            if model.offline || !model.online{Label("Modo local · Tu música descargada",systemImage:"wifi.slash").font(.caption).foregroundStyle(colors.muted)}
            HStack(spacing:7){
                shortcut("Favoritos","heart",.favorites)
                shortcut("Descargas","arrow.down.to.line",.downloads)
                shortcut("Recientes","clock",.recent)
                shortcut("Playlists","list.bullet",.playlists)
            }
            annualEntry
            if model.visible.isEmpty && featureCurrent==nil{
                VStack(alignment:.leading,spacing:11){
                    Image(systemName:"music.note").font(.system(size:32)).foregroundStyle(colors.accent)
                    Text("Tu música, tu mundo.").font(.title.bold())
                    Text(model.offline ? "No hay canciones disponibles sin conexión.":"Tu biblioteca comienza con una canción.").font(.subheadline).foregroundStyle(colors.muted)
                    Button(model.member==nil ? "Iniciar sesión":"Explorar tienda"){if model.member==nil{showSettings=true}else{path.append(.experience(.store))}}.buttonStyle(.borderedProminent)
                    if model.member==nil{Button("Importar archivos"){showImport=true}.buttonStyle(.bordered)}
                }.padding(20).frame(maxWidth:.infinity,alignment:.leading).background(colors.soft,in:RoundedRectangle(cornerRadius:23))
            }else{
                heroCarousel
                NavigationLink(value:MobileRoute.experience(.moments)){
                    HStack(spacing:12){
                        Image(systemName:"music.note").font(.title2).frame(width:45,height:45).background(colors.accentSoft,in:RoundedRectangle(cornerRadius:14))
                        VStack(alignment:.leading,spacing:5){Text("Nøise Moments").font(.headline);Text("Tu música para esta hora").font(.caption).foregroundStyle(colors.muted)}
                        Spacer();Image(systemName:"play.fill").foregroundStyle(colors.accent)
                    }.padding(15).background(colors.soft,in:RoundedRectangle(cornerRadius:24)).overlay(RoundedRectangle(cornerRadius:24).strokeBorder(colors.line))
                }.buttonStyle(.plain)
                discovery
            }
            let visibleIDs=Set(model.visible.map(\.id))
            let recentRows=model.rows(model.recent).filter{visibleIDs.contains($0.id)}
            if !recentRows.isEmpty{homeRail("Recientes",rows:Array(recentRows.prefix(10)),route:.recent)}
            if !model.visible.isEmpty{homeRail("Añadido recientemente",rows:homeAdded.isEmpty ? Array(model.visible.prefix(10)):homeAdded,route:.songs)}
            if !model.playlists.isEmpty{
                VStack(spacing:12){
                    sectionHeader("Tus playlists",route:.playlists)
                    LazyVGrid(columns:[GridItem(.flexible(),spacing:9),GridItem(.flexible(),spacing:9)],spacing:9){
                        ForEach(model.playlists.prefix(4)){p in
                            NavigationLink(value:MobileRoute.playlist(p.id)){
                                ZStack(alignment:.bottomLeading){
                                    MobileArt(model:model,playlist:p).frame(maxWidth:.infinity).frame(height:109).clipped()
                                    LinearGradient(colors:[.clear,.black.opacity(0.84)],startPoint:.top,endPoint:.bottom)
                                    VStack(alignment:.leading,spacing:4){Text(p.name).font(.system(size:17,weight:.bold)).lineLimit(1);Text("\(p.trackIDs.count) canciones").font(.caption2).lineLimit(1)}.padding(12).foregroundStyle(.white)
                                }.frame(height:109).clipShape(RoundedRectangle(cornerRadius:15))
                            }.buttonStyle(.plain)
                        }
                    }
                }.padding(12).background(colors.soft,in:RoundedRectangle(cornerRadius:24)).overlay(RoundedRectangle(cornerRadius:24).strokeBorder(colors.line))
            }
            if model.busy{ProgressView("Sincronizando biblioteca…").font(.caption)}
        }
    }
    @ViewBuilder private var annualEntry:some View{
        TimelineView(.periodic(from:Date(),by:60)){clock in
            let preview=model.annualPreview && model.annualPreviewOwner
            if AnnualWindow.visible(clock.date,preview:preview){
                let window=AnnualWindow(now:clock.date,forcePreview:preview)
                Button{annual=AnnualWrapped(rows:model.listening.rows,now:clock.date,preview:preview)}label:{
                    HStack{VStack(alignment:.leading,spacing:8){Text("NØISE / WRAPPED ANUAL").font(.caption.bold());Text("Un año. Tu universo.").font(.title.bold());Text(window.preview ? "Vista previa":"Tu historia en música").font(.caption)};Spacer();Text(String(window.year)).font(.title.bold())}.padding(20).foregroundStyle(.white).background(LinearGradient(colors:[.indigo,.purple,.black],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:20))
                }.buttonStyle(.plain)
            }
        }
    }
    private func shortcut(_ title:String,_ symbol:String,_ route:MobileRoute)->some View{
        NavigationLink(value:route){
            VStack(spacing:8){Image(systemName:symbol).font(.system(size:23,weight:.medium)).foregroundStyle(colors.accent);Text(title).font(.system(size:11,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.75)}
                .frame(maxWidth:.infinity).frame(height:72).background(colors.soft,in:RoundedRectangle(cornerRadius:19)).overlay(RoundedRectangle(cornerRadius:19).strokeBorder(colors.line))
        }.buttonStyle(.plain)
    }
    private var heroCarousel:some View{
        let rows=model.visible
        let picks=homePicks
        let lookup=Dictionary(rows.map{($0.id,$0)},uniquingKeysWith:{a,_ in a})
        var choices:[(String,Track?)]=[("Escuchando ahora",featureCurrent ?? rows.first),("Destacada",picks?.feature.flatMap{lookup[$0]} ?? rows.first),("Recomendación",picks?.recommend.flatMap{lookup[$0]} ?? rows.last)]
        if let forgotten=picks?.forgotten.flatMap({lookup[$0]}){choices.append(("Canciones olvidadas",forgotten))}
        let recap=WrappedSummary(rows:[]).available
        return VStack(spacing:7){
            TabView(selection:$heroIndex){
                if recap{
                    Button{monthly=true}label:{
                        ZStack(alignment:.bottomLeading){
                            LinearGradient(colors:[.purple,.indigo,.black],startPoint:.topLeading,endPoint:.bottomTrailing)
                            VStack(alignment:.leading,spacing:8){Text("NØISE WRAPPED").font(.caption.bold());Text("Tu mes en música").font(.system(size:29,weight:.heavy));Text("Descubre tu resumen mensual").font(.subheadline);Image(systemName:"play.circle.fill").font(.largeTitle)}.padding(20)
                        }.foregroundStyle(.white).clipShape(RoundedRectangle(cornerRadius:25))
                    }.buttonStyle(.plain).tag(0)
                }
                ForEach(choices.indices,id:\.self){i in heroCard(choices[i].0,track:choices[i].1).tag(i+(recap ? 1:0))}
            }.tabViewStyle(.page(indexDisplayMode:.never)).frame(height:225)
            HStack(spacing:6){ForEach(0..<(choices.count+(recap ? 1:0)),id:\.self){i in
                Button{withAnimation(reduceMotion || model.lowPower ? nil:.easeInOut(duration:0.2)){heroIndex=i}}label:{Capsule().fill(heroIndex==i ? colors.accent:colors.line).frame(width:heroIndex==i ? 19:8,height:8)}.buttonStyle(.plain)
            }}
        }
    }
    private func heroCard(_ title:String,track:Track?)->some View{
        HStack(spacing:12){
            VStack(alignment:.leading,spacing:8){
                Spacer(minLength:0)
                Text(title.uppercased()).font(.system(size:11,weight:.heavy)).tracking(1).foregroundStyle(colors.accent)
                Text(track?.title ?? "Tu música").font(.system(size:25,weight:.heavy)).tracking(-0.7).lineLimit(1)
                Text(track?.artistLabel ?? "Nøise").font(.system(size:14)).foregroundStyle(colors.muted).lineLimit(1)
                Spacer(minLength:4)
                HStack(spacing:9){
                    Button{if let track{model.play(track,in:[track])}}label:{Image(systemName:"play.fill").font(.system(size:19,weight:.semibold)).frame(width:45,height:45).foregroundStyle(colors.background).background(colors.accent,in:Circle())}.disabled(track==nil)
                    NoiseLogo().foregroundStyle(colors.accent.opacity(0.46))
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
            MobileArt(model:model,track:track).frame(width:128,height:128).rotationEffect(.degrees(5)).shadow(color:.black.opacity(0.32),radius:12,x:0,y:8)
        }.padding(18).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
            .background(LinearGradient(colors:[colors.accentSoft,colors.soft],startPoint:.topTrailing,endPoint:.bottomLeading),in:RoundedRectangle(cornerRadius:25))
            .overlay(RoundedRectangle(cornerRadius:25).strokeBorder(colors.line))
    }
    private var discovery:some View{
        HStack(spacing:10){
            Button{
                guard !flowBusy else{return};flowBusy=true
                Task{let tracks=await model.flow();if let first=tracks.first{model.play(first,in:tracks)};flowBusy=false}
            }label:{
                HStack(spacing:8){VStack(alignment:.leading,spacing:5){Text("HECHO PARA TI").font(.system(size:9,weight:.heavy)).foregroundStyle(colors.accent);Text("Nøise Flow").font(.headline);Text("Música sin fin").font(.caption2).foregroundStyle(colors.muted)};Spacer(minLength:0);if flowBusy{ProgressView()}else{Image(systemName:"play.circle.fill").font(.system(size:29)).foregroundStyle(colors.accent)}}
                    .padding(12).frame(maxWidth:.infinity,minHeight:105).background(colors.soft,in:RoundedRectangle(cornerRadius:20)).overlay(RoundedRectangle(cornerRadius:20).strokeBorder(colors.line))
            }.buttonStyle(.plain)
            NavigationLink(value:MobileRoute.experience(.dj)){
                VStack(spacing:6){Image(systemName:"waveform").font(.title2).foregroundStyle(colors.accent);Text("Nøise DJ").font(.subheadline.bold());Text("Elige con IA").font(.caption2).foregroundStyle(colors.muted)}
                    .frame(width:104,height:105).background(colors.soft,in:RoundedRectangle(cornerRadius:20)).overlay(RoundedRectangle(cornerRadius:20).strokeBorder(colors.line))
            }.buttonStyle(.plain)
        }
    }
    private func sectionHeader(_ title:String,route:MobileRoute?=nil)->some View{
        HStack{Text(title).font(.system(size:21,weight:.heavy)).tracking(-0.5);Spacer();if let route{NavigationLink(value:route){Text("Ver todo").font(.system(size:12,weight:.semibold)).foregroundStyle(colors.accent)}}}
    }
    private func homeRail(_ title:String,rows:[Track],route:MobileRoute)->some View{
        VStack(alignment:.leading,spacing:10){
            sectionHeader(title,route:route)
            ScrollView(.horizontal,showsIndicators:false){
                LazyHStack(alignment:.top,spacing:10){ForEach(rows){track in trackCard(track,title:track.title,subtitle:track.artistLabel){model.play(track,in:[track])}}}
            }
        }.padding(12).background(colors.soft,in:RoundedRectangle(cornerRadius:24)).overlay(RoundedRectangle(cornerRadius:24).strokeBorder(colors.line))
    }
    private func trackCard(_ track:Track,title:String,subtitle:String,action:@escaping ()->Void)->some View{
        Button(action:action){VStack(alignment:.leading,spacing:5){
            MobileArt(model:model,track:track).frame(width:104,height:104).clipShape(RoundedRectangle(cornerRadius:13))
            Text(title).font(.system(size:13,weight:.semibold)).lineLimit(1)
            Text(subtitle).font(.system(size:11)).foregroundStyle(colors.muted).lineLimit(1)
        }.frame(width:104,alignment:.leading)}.buttonStyle(.plain)
    }
    private var historyKey:String{"ios.search.history."+(model.member?.id ?? "guest")}
    private func rememberSearch(){
        let term=String(search.trimmingCharacters(in:.whitespacesAndNewlines).prefix(150))
        guard !term.isEmpty else{return}
        searchHistory.removeAll{$0.folded==term.folded};searchHistory.insert(term,at:0);searchHistory=Array(searchHistory.prefix(5))
        UserDefaults.standard.set(searchHistory,forKey:historyKey)
    }
    private var globalKey:String{[String(tab),String(globalSearch),search,searchFilter.rawValue,model.member?.id ?? "",String(model.online),String(model.offline),model.storeProvider.rawValue].joined(separator:"|")}
    private func runGlobalSearch()async{
        globalRows=[];globalError=nil;globalLoading=false
        let term=search.trimmingCharacters(in:.whitespacesAndNewlines)
        guard tab==1,globalSearch,model.member != nil,model.online,!model.offline,!term.isEmpty else{return}
        globalLoading=true
        let key=globalKey
        do{
            try await Task.sleep(for:.milliseconds(350))
            let kinds:[StoreKind]=searchFilter == .artists ? [.artist]:searchFilter == .albums ? [.album]:searchFilter == .playlists ? [.playlist]:searchFilter == .songs ? [.track]:[.track,.artist,.album,.playlist]
            for kind in kinds{
                let page=try await model.searchIntegratedStore(term,kind:kind)
                guard !Task.isCancelled,key==globalKey else{return}
                globalRows += page.items
            }
        }catch{if !Task.isCancelled,key==globalKey{globalError=error.localizedDescription}}
        if !Task.isCancelled,key==globalKey{globalLoading=false}
    }
    private var searchPage:some View{
        VStack(alignment:.leading,spacing:14){
            HStack(spacing:9){
                Image(systemName:"magnifyingglass").foregroundStyle(colors.muted)
                TextField(globalSearch ? "Búsqueda global":"Buscar música",text:$search).autocorrectionDisabled().textInputAutocapitalization(.never).submitLabel(.search).onSubmit{rememberSearch()}
                if model.member != nil && model.online && !model.offline{
                    Button{globalSearch.toggle();if searchFilter == .genres{searchFilter = .all}}label:{
                        HStack(spacing:5){if globalSearch{Image(systemName:"globe").font(.caption)};ZStack(alignment:globalSearch ? .trailing:.leading){Capsule().fill(globalSearch ? colors.accentSoft:colors.line).frame(width:42,height:26);Circle().fill(globalSearch ? colors.accent:.white).frame(width:22,height:22).overlay(Image(systemName:"heart.fill").font(.system(size:11)).foregroundStyle(globalSearch ? colors.panel:.black)).padding(2)}}
                    }.buttonStyle(.plain).accessibilityLabel("Búsqueda global").accessibilityAddTraits(globalSearch ? .isSelected:[])
                }
                if !search.isEmpty{Button{search="";searchLimit=40}label:{Image(systemName:"xmark").font(.system(size:12,weight:.semibold)).frame(width:29,height:29).background(colors.line,in:Circle())}.buttonStyle(.plain)}
            }.padding(.horizontal,15).frame(minHeight:50).background(colors.soft,in:Capsule()).overlay(Capsule().strokeBorder(colors.line))
            ScrollView(.horizontal,showsIndicators:false){
                HStack(spacing:8){ForEach(MobileSearchFilter.allCases.filter{!globalSearch || $0 != .genres},id:\.self){filter in
                    Button{searchFilter=filter;searchLimit=40}label:{Text(filter.rawValue).font(.system(size:12,weight:.medium)).padding(.horizontal,13).padding(.vertical,9).foregroundStyle(searchFilter==filter ? colors.accent:colors.muted).background(searchFilter==filter ? colors.accentSoft:.clear,in:RoundedRectangle(cornerRadius:14)).overlay(RoundedRectangle(cornerRadius:14).strokeBorder(colors.line))}.buttonStyle(.plain)
                }}
            }
            if search.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && searchFilter == .all{searchOverview}
            else if globalSearch,model.online,!model.offline{globalResults}
            else{localResults}
        }.onChange(of:search){_,_ in searchLimit=40}
    }
    private var genreGroups:[(String,[Track])]{
        let pairs=model.visible.flatMap{track in (track.genres ?? []).filter{!$0.isEmpty}.map{($0,track)}}
        return Dictionary(grouping:pairs,by:{$0.0}).map{($0.key,$0.value.map{$0.1})}.sorted{a,b in a.1.count==b.1.count ? a.0<b.0:a.1.count>b.1.count}
    }
    private var searchOverview:some View{
        VStack(alignment:.leading,spacing:21){
            if !searchHistory.isEmpty{
                VStack(alignment:.leading,spacing:9){
                    HStack{sectionHeader("Recientes");Button("Borrar"){searchHistory=[];UserDefaults.standard.removeObject(forKey:historyKey)}.font(.caption).foregroundStyle(colors.accent)}
                    ForEach(searchHistory,id:\.self){term in Button{search=term}label:{HStack{Image(systemName:"clock").foregroundStyle(colors.muted);Text(term).lineLimit(1);Spacer();Image(systemName:"arrow.up.left").foregroundStyle(colors.muted)}.padding(.vertical,6)}.buttonStyle(.plain)}
                }
            }
            let previous=model.rows(model.recent)
            if !previous.isEmpty{
                VStack(alignment:.leading,spacing:12){
                    sectionHeader("Escuchado recientemente")
                    ScrollView(.horizontal,showsIndicators:false){LazyHStack(spacing:14){ForEach(previous.prefix(10)){song in
                        Button{model.play(song,in:[song])}label:{HStack(spacing:9){MobileArt(model:model,track:song).frame(width:42,height:42);VStack(alignment:.leading,spacing:4){Text(song.title).font(.system(size:13,weight:.semibold)).lineLimit(1);Text(song.artistLabel).font(.system(size:11)).foregroundStyle(colors.muted).lineLimit(1)};Spacer(minLength:0)}.frame(width:145,alignment:.leading)}.buttonStyle(.plain)
                    }}}
                }
            }
            sectionHeader("Explorar categorías")
            if genreGroups.isEmpty{Text("Los géneros estarán disponibles al sincronizar tu biblioteca.").font(.caption).foregroundStyle(colors.muted)}
            else{ScrollView(.horizontal,showsIndicators:false){LazyHStack(spacing:8){ForEach(Array(genreGroups.prefix(18).enumerated()),id:\.offset){i,group in
                NavigationLink(value:MobileRoute.genre(group.0)){Text(group.0).font(.system(size:14,weight:.bold)).lineLimit(2).frame(width:83,height:73,alignment:.leading).padding(.horizontal,10).background(LinearGradient(colors:[Color(hue:Double(i%8)/8,saturation:0.40,brightness:0.50),colors.soft],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:12)).foregroundStyle(.white)}.buttonStyle(.plain)
            }}}}
        }
    }
    private var localResults:some View{
        let rows=model.visible.filter{$0.matches(search)}
        let albums=Dictionary(grouping:rows,by:{$0.albumKey}).values.compactMap{$0.first}.sorted{$0.albumLabel.localizedStandardCompare($1.albumLabel) == .orderedAscending}
        let artists=Dictionary(grouping:rows,by:{$0.artist.folded}).values.compactMap{$0.first}.sorted{$0.artist.localizedStandardCompare($1.artist) == .orderedAscending}
        let playlists=model.playlists.filter{search.isEmpty || $0.name.folded.contains(search.folded)}
        return VStack(alignment:.leading,spacing:20){
            if searchFilter == .all,!search.isEmpty,let featured=artists.first(where:{$0.artist.folded.contains(search.folded)}){
                sectionHeader("Destacado")
                NavigationLink(value:MobileRoute.artist(featured.artist.folded)){
                    HStack(spacing:12){MobileArt(model:model,track:featured).frame(width:72,height:72).clipShape(Circle());VStack(alignment:.leading){Text(featured.artist).font(.headline).lineLimit(1);Text("Artista").font(.caption).foregroundStyle(colors.muted)};Spacer();Image(systemName:"chevron.right").foregroundStyle(colors.muted)}.padding(14).background(colors.soft,in:RoundedRectangle(cornerRadius:16))
                }.buttonStyle(.plain)
            }
            if (searchFilter == .all || searchFilter == .songs),!rows.isEmpty{
                sectionHeader("Canciones")
                songList(Array(rows.prefix(searchLimit)),onPlay:{rememberSearch()})
            }
            if (searchFilter == .all || searchFilter == .albums),!albums.isEmpty{
                sectionHeader("Álbumes");ScrollView(.horizontal,showsIndicators:false){LazyHStack{ForEach(albums.prefix(searchLimit)){song in trackCard(song,title:song.albumLabel,subtitle:song.albumArtist ?? song.artist){rememberSearch();path.append(.album(song.albumKey))}}}}
            }
            if (searchFilter == .all || searchFilter == .artists),!artists.isEmpty{
                sectionHeader("Artistas");ScrollView(.horizontal,showsIndicators:false){LazyHStack{ForEach(artists.prefix(searchLimit)){song in trackCard(song,title:song.artist,subtitle:"Artista"){rememberSearch();path.append(.artist(song.artist.folded))}}}}
            }
            if searchFilter == .all || searchFilter == .genres{
                let groups=genreGroups.filter{search.isEmpty || $0.0.folded.contains(search.folded)}
                if !groups.isEmpty{sectionHeader("Géneros");ForEach(Array(groups.prefix(searchLimit).enumerated()),id:\.offset){_,group in NavigationLink(value:MobileRoute.genre(group.0)){libraryRow(group.0,symbol:"music.note",detail:"\(group.1.count) canciones")}.buttonStyle(.plain)}}
            }
            if (searchFilter == .all || searchFilter == .playlists),!playlists.isEmpty{sectionHeader("Playlists");ForEach(playlists.prefix(searchLimit)){playlistRow($0)}}
            if rows.isEmpty && playlists.isEmpty{ContentUnavailableView("Sin resultados",systemImage:"magnifyingglass",description:Text("Prueba con otro nombre."))}
            if max(rows.count,playlists.count)>searchLimit{Button("Mostrar más"){searchLimit+=40}.buttonStyle(.bordered).frame(maxWidth:.infinity)}
        }
    }
    private var globalResults:some View{
        let matches=model.storeMatchIndex
        return VStack(alignment:.leading,spacing:12){
            if globalLoading{ProgressView("Buscando en el catálogo…")}
            if let globalError{Text(globalError).font(.caption).foregroundStyle(colors.muted)}
            ForEach(globalRows,id:\.self){row in
                HStack(spacing:10){
                    AsyncImage(url:row.cover){image in image.resizable().scaledToFill()}placeholder:{Image(systemName:"music.note").frame(maxWidth:.infinity,maxHeight:.infinity).background(colors.soft)}.frame(width:45,height:45).clipShape(RoundedRectangle(cornerRadius:8))
                    VStack(alignment:.leading,spacing:4){Text(row.title).font(.subheadline.weight(.semibold)).lineLimit(1);Text(row.artist.isEmpty ? row.kind.label:row.artist).font(.caption).foregroundStyle(colors.muted).lineLimit(1)}
                    Spacer()
                    if row.kind != .track{NavigationLink(value:MobileRoute.storeCollection(row)){Image(systemName:"chevron.right").frame(width:35,height:44)}}
                    else if let track=matches.match(row),model.playable(track){
                        Button{rememberSearch();model.play(track,in:[track])}label:{Image(systemName:"play.circle").font(.title2)}
                        if model.member != nil,model.localURL(track)==nil{Button{model.enqueue([track])}label:{Image(systemName:"icloud.and.arrow.down")}}
                    }
                    else{Image(systemName:"minus.circle").foregroundStyle(colors.muted).accessibilityLabel("No disponible en la biblioteca")}
                }
            }
            if !globalLoading && globalRows.isEmpty && globalError==nil{ContentUnavailableView("Sin resultados",systemImage:"magnifyingglass")}
        }
    }
    private var libraryPage:some View{
        VStack(alignment:.leading,spacing:13){
            if model.member==nil{Button{showImport=true}label:{libraryRow("Almacenamiento",symbol:"folder",detail:"Importar archivos locales")}.buttonStyle(.plain)}
            NavigationLink(value:MobileRoute.experience(.sessions)){
                HStack(spacing:12){
                    VStack(alignment:.leading,spacing:6){Text("TU HISTORIA").font(.system(size:10,weight:.heavy)).tracking(1).foregroundStyle(colors.accent);Text("Nøise Sessions").font(.system(size:23,weight:.heavy));Text(model.sessions.visible().first.map{"\($0.entries.count) canciones"} ?? "Tu sesión de hoy a las 20:00").font(.caption).foregroundStyle(colors.muted)}
                    Spacer();Image(systemName:"waveform").font(.system(size:40,weight:.light)).foregroundStyle(colors.accent);Image(systemName:"chevron.right").font(.caption).foregroundStyle(colors.muted)
                }.padding(18).frame(maxWidth:.infinity,minHeight:116,alignment:.leading).background(LinearGradient(colors:[colors.soft,colors.panel],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:23)).overlay(RoundedRectangle(cornerRadius:23).strokeBorder(colors.line))
            }.buttonStyle(.plain)
            NavigationLink(value:MobileRoute.favorites){
                HStack(spacing:12){
                    VStack(alignment:.leading,spacing:8){Image(systemName:"heart.fill").font(.title2).foregroundStyle(colors.accent);Text("Favoritos").font(.system(size:25,weight:.heavy));Text("\(model.favorites.count) canciones · Tu selección personal").font(.caption).foregroundStyle(colors.muted)}
                    Spacer(minLength:0)
                    let preview=Array(model.favorites.prefix(4))
                    LazyVGrid(columns:[GridItem(.fixed(42),spacing:3),GridItem(.fixed(42),spacing:3)],spacing:3){ForEach(0..<4,id:\.self){index in MobileArt(model:model,track:preview.indices.contains(index) ? preview[index]:nil).frame(width:42,height:42).clipShape(RoundedRectangle(cornerRadius:8))}}.frame(width:88).rotationEffect(.degrees(-7))
                    Image(systemName:"chevron.right").font(.caption).foregroundStyle(colors.muted)
                }.padding(18).frame(maxWidth:.infinity,minHeight:155,alignment:.leading).background(LinearGradient(colors:[colors.accentSoft,colors.soft],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:23)).overlay(RoundedRectangle(cornerRadius:23).strokeBorder(colors.line))
            }.buttonStyle(.plain)
            HStack(spacing:9){
                NavigationLink(value:MobileRoute.downloads){libraryRow("Descargadas",symbol:"arrow.down.to.line",detail:"\(model.localTracks.count) canciones")}
                NavigationLink(value:MobileRoute.bookmarks){libraryRow("Marcadores",symbol:"bookmark",detail:"\(model.library.bookmarks.count) guardados")}
            }.buttonStyle(.plain)
            HStack(spacing:5){Text("Tus playlists").font(.system(size:21,weight:.heavy));Text("\(model.playlists.filter(\.pinned).count)/4 fijadas").font(.caption2).foregroundStyle(colors.muted);Spacer();Button{newPlaylist=true}label:{Image(systemName:"plus").font(.system(size:19,weight:.medium)).frame(width:34,height:34).background(colors.soft,in:Circle())}.buttonStyle(.plain)}
            if model.playlists.isEmpty{ContentUnavailableView("Tu primera playlist",systemImage:"music.note.list",description:Text("Organiza tu música favorita."))}
            else{ForEach(model.playlists){playlistRow($0)}}
        }
    }
    private func playlistRow(_ p:Playlist)->some View{
        HStack(spacing:8){
            NavigationLink(value:MobileRoute.playlist(p.id)){
                HStack(spacing:10){MobileArt(model:model,playlist:p).frame(width:49,height:49);VStack(alignment:.leading,spacing:4){Text(p.name).font(.system(size:14,weight:.semibold)).lineLimit(1);Text("\(p.trackIDs.count) canciones"+(model.automaticDownloads.rules.contains("playlist:"+p.id) ? " · Auto descarga":"")).font(.system(size:11)).foregroundStyle(colors.muted).lineLimit(1)};Spacer(minLength:0)}
            }.buttonStyle(.plain)
            if p.pinned{Image(systemName:"pin.fill").font(.caption).foregroundStyle(colors.accent)}
            Menu{
                Button(p.pinned ? "Desfijar playlist":"Fijar playlist"){model.edit(.init(.pin,target:p.id,flag:!p.pinned))}
                Button(p.isPublic ? "Hacer privada":"Hacer pública"){model.edit(.init(.visibility,target:p.id,flag:!p.isPublic))}
            }label:{Image(systemName:"ellipsis").frame(width:30,height:42)}
        }.padding(.horizontal,10).padding(.vertical,7).frame(minHeight:66).background(colors.soft,in:RoundedRectangle(cornerRadius:13))
    }
    private func libraryRow(_ name:String,symbol:String,detail:String)->some View{
        HStack(spacing:8){Image(systemName:symbol).font(.system(size:17)).foregroundStyle(colors.accent).frame(width:34,height:34).background(colors.accentSoft,in:RoundedRectangle(cornerRadius:11));VStack(alignment:.leading,spacing:4){Text(name).font(.system(size:13,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.8);Text(detail).font(.system(size:11)).foregroundStyle(colors.muted).lineLimit(1)};Spacer(minLength:0)}
            .padding(9).frame(maxWidth:.infinity,alignment:.leading).background(colors.soft,in:RoundedRectangle(cornerRadius:13)).overlay(RoundedRectangle(cornerRadius:13).strokeBorder(colors.line))
    }
    @ViewBuilder private func destination(_ route:MobileRoute)->some View{
        switch route{
        case .favorites:
            VStack(alignment:.leading,spacing:14){
                if model.member != nil{Toggle("Descarga automática",isOn:Binding(get:{model.automaticDownloads.rules.contains("favorites")},set:{model.setAutomaticRule("favorites",enabled:$0)}))}
                collection("Favoritas",rows:model.favorites)
            }
        case .downloads:
            VStack(alignment:.leading,spacing:13){
                Text("Descargadas").font(.largeTitle.bold())
                MobileDownloadJobs(model:model)
                Divider()
                sectionHeader("Guardadas en este dispositivo")
                MobileDownloadedMosaic(model:model)
                songList(model.localTracks)
            }
        case .playlist(let id):
            if let p=model.playlists.first(where:{$0.id==id}){
                VStack(alignment:.leading,spacing:14){
                    MobileArt(model:model,playlist:p).frame(maxWidth:220,maxHeight:220).frame(maxWidth:.infinity)
                    collection(p.name,rows:model.rows(p.trackIDs),playlist:p)
                    MobileMixEditor(model:model,playlist:p)
                    if model.member != nil{Toggle("Descargar automáticamente en este iPhone",isOn:Binding(get:{model.automaticDownloads.rules.contains("playlist:"+p.id)},set:{model.setAutomatic(p.id,enabled:$0)}))}
                    Menu("Administrar playlist"){
                        Button(p.pinned ? "Desfijar":"Fijar"){model.edit(.init(.pin,target:p.id,flag:!p.pinned))}
                        Button(p.isPublic ? "Hacer privada":"Hacer pública"){model.edit(.init(.visibility,target:p.id,flag:!p.isPublic))}
                        Button(p.mix.enabled ? "Desactivar mezclas":"Activar mezclas"){model.edit(.init(.mixEnabled,target:p.id,flag:!p.mix.enabled))}
                    }
                }
            }
        case .album(let key):
            let rows=model.catalog.filter{$0.albumKey==key}
            VStack(alignment:.leading,spacing:14){
                if model.member != nil{Toggle("Descarga automática",isOn:Binding(get:{model.automaticDownloads.rules.contains("album:"+key)},set:{model.setAutomaticRule("album:"+key,enabled:$0)}))}
                collection(rows.first?.albumLabel ?? "Álbum",rows:rows)
            }
        case .artist(let key):
            let rows=model.catalog.filter{$0.artist.folded==key || ($0.artists ?? []).contains(where:{$0.folded==key})}
            let artist=rows.flatMap{[$0.artist]+($0.artists ?? [])}.first(where:{$0.folded==key}) ?? key
            VStack(alignment:.leading,spacing:17){
                Text(artist).font(.largeTitle.bold())
                HStack{
                    Button{if let first=rows.first(where:{model.playable($0)}){model.play(first,in:rows)}}label:{Label("Reproducir",systemImage:"play.fill")}.buttonStyle(.borderedProminent)
                    if model.member != nil{Button{model.enqueue(rows)}label:{Image(systemName:"icloud.and.arrow.down")}.buttonStyle(.bordered)}
                }
                MobileIntegratedArtist(model:model,artist:artist,tracks:rows,openAlbum:{path.append(.album($0))},openRemote:{path.append(.storeCollection($0))})
                sectionHeader("Canciones")
                songList(rows)
            }
        case .genre(let genre):collection(genre,rows:model.visible.filter{($0.genres ?? []).contains(genre)})
        case .recent:collection("Recientes",rows:model.rows(model.recent))
        case .songs:collection("Añadido recientemente",rows:model.visible.sorted{($0.createdAt ?? "")>($1.createdAt ?? "")})
        case .playlists:VStack(alignment:.leading,spacing:12){sectionHeader("Tus playlists");ForEach(model.playlists){playlistRow($0)}}
        case .bookmarks:
            VStack(alignment:.leading,spacing:14){
                Text("Marcadores musicales").font(.largeTitle.bold())
                if model.library.bookmarks.isEmpty{ContentUnavailableView("Sin marcadores",systemImage:"bookmark")}
                ForEach(model.library.bookmarks){mark in
                    if let track=model.rows([mark.track]).first{
                        Button{model.playBookmark(mark)}label:{HStack{MobileArt(model:model,track:track).frame(width:46,height:46);VStack(alignment:.leading){Text(mark.label.isEmpty ? track.title:mark.label).lineLimit(1);Text(track.artistLabel).font(.caption).foregroundStyle(colors.muted)};Spacer();Text(mobileTime(mark.time)).font(.caption.monospacedDigit())}}.buttonStyle(.plain)
                    }
                }
            }
        case .storeCollection(let item):MobileStoreCollection(model:model,item:item)
        case .settings:MobileSettings(model:model)
        case .experience(let experience):MobileExperiencePage(model:model,experience:experience)
        }
    }
    private func collection(_ title:String,rows:[Track],playlist:Playlist?=nil)->some View{
        VStack(alignment:.leading,spacing:14){
            Text(title).font(.largeTitle.bold())
            HStack{
                Button{if let first=rows.first(where:{model.playable($0)}){model.play(first,in:rows,playlist:playlist)}}label:{Label("Reproducir",systemImage:"play.fill")}.buttonStyle(.borderedProminent)
                if model.member != nil{Button{model.enqueue(rows,playlist:playlist)}label:{Image(systemName:"arrow.down.circle")}.buttonStyle(.bordered)}
            }
            songList(rows,playlist:playlist)
        }
    }
    private func songList(_ rows:[Track],playlist:Playlist?=nil,onPlay:@escaping ()->Void = {})->some View{
        LazyVStack(spacing:12){
            ForEach(rows){song in
                HStack(spacing:11){
                    Button{onPlay();model.play(song,in:rows,playlist:playlist)}label:{
                        HStack(spacing:11){MobileArt(model:model,track:song).frame(width:46,height:46)
                            VStack(alignment:.leading,spacing:3){Text(song.title).font(.system(size:14,weight:.semibold)).lineLimit(1);Text(song.artistLabel).font(.system(size:12)).foregroundStyle(colors.muted).lineLimit(1)};Spacer(minLength:0)}
                    }.buttonStyle(.plain)
                    if model.localURL(song) != nil{Image(systemName:"arrow.down.circle.fill").font(.caption).foregroundStyle(.secondary)}
                    Menu{
                        Button(model.library.favorites.contains(song.id) ? "Quitar favorita":"Agregar a favoritas"){model.favorite(song)}
                        if !model.queueReadOnly,model.playable(song){Button("Reproducir a continuación"){model.player.insertNext(song)}}
                        if model.member != nil,model.localURL(song)==nil{Button("Descargar"){model.enqueue([song])}}
                        else if model.member != nil,!song.isLocal{Button("Eliminar descarga",role:.destructive){model.removeDownloaded(song)}}
                        Menu("Agregar a playlist"){ForEach(model.playlists){p in Button(p.name){model.edit(.init(.addTrack,target:p.id,text:song.id))}}}
                        NavigationLink("Ver álbum",value:MobileRoute.album(song.albumKey))
                        NavigationLink("Ver artista",value:MobileRoute.artist(song.artist.folded))
                    }label:{Image(systemName:"ellipsis").frame(width:34,height:42)}
                }
            }
        }
    }
}
@MainActor
struct MobileArt:View{
    @ObservedObject var model:MobileModel
    var track:Track?=nil
    var playlist:Playlist?=nil
    @State private var image:UIImage?
    @State private var loaded:String?
    private var key:String{
        let account=model.member?.id ?? "guest"
        let identifier=playlist?.id ?? track?.id ?? ""
        let cover=playlist?.cover ?? track?.coverKey ?? ""
        let songs=playlist?.trackIDs.joined(separator:",") ?? ""
        return [account,identifier,cover,songs].joined(separator:"|")
    }
    var body:some View{
        ZStack{
            RoundedRectangle(cornerRadius:9).fill(.secondary.opacity(0.18))
            if let image,loaded==key{GeometryReader{g in Image(uiImage:image).resizable().scaledToFill().frame(width:g.size.width,height:g.size.height).clipped()}}
            else{NoiseLogo().foregroundStyle(.secondary)}
        }.aspectRatio(1,contentMode:.fit).clipShape(RoundedRectangle(cornerRadius:9))
            .task(id:key+"|"+String(model.online)+"|"+String(model.offline)){
                let current=key
                let result:UIImage?
                if let playlist{result=await model.playlistArt(playlist)}else if let track{result=await model.artwork(track)}else{result=nil}
                guard !Task.isCancelled,current==key else{return}
                if let result{image=result;loaded=current}
            }
    }
}
private func mobileTime(_ seconds:Double)->String{
    let t=Int(max(0,min(9_999_999,seconds.isFinite ? seconds:0)))
    return String(format:"%d:%02d",t/60,t%60)
}

@MainActor
private struct MobileMiniPlayer:View{
    @ObservedObject var model:MobileModel
    let player:MobilePlayer
    var surface:MobileSurface
    var expand:()->Void
    var transfers:()->Void
    @State private var showConnect=false
    @State private var track:Track?
    @State private var playing=false
    @State private var loading=false
    @State private var progress=0.0
    var body:some View{
        Group{
            if let track{
                VStack(spacing:0){
                    HStack(spacing:7){
                        Button{player.toggle()}label:{MobileArt(model:model,track:track).frame(width:44,height:44)}
                            .buttonStyle(.plain).accessibilityLabel("Reproducir o pausar")
                            .simultaneousGesture(DragGesture(minimumDistance:20).onEnded{gesture in
                                if abs(gesture.translation.width)>abs(gesture.translation.height){if gesture.translation.width<0{player.next()}else{player.previous()}}
                                else if gesture.translation.height < -20{expand()}
                            })
                        Button(action:expand){
                            VStack(alignment:.leading,spacing:4){
                                Text(track.title).font(.system(size:13,weight:.semibold)).lineLimit(1)
                                Text(model.activePlaybackDevice != nil && !model.ownsDevice ? "Escuchando en "+(model.deviceSnapshot?.session?.label ?? "otro dispositivo"):track.artistLabel).font(.system(size:11)).foregroundStyle(surface.muted).lineLimit(1)
                            }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Button{player.toggle()}label:{Group{if loading{ProgressView().controlSize(.small).tint(surface.accent)}else{Image(systemName:playing ? "pause.fill":"play.fill").font(.system(size:19,weight:.semibold))}}.frame(width:33,height:40)}
                        Button{player.next()}label:{Image(systemName:"forward.end.fill").font(.system(size:17,weight:.semibold)).frame(width:29,height:40)}
                        if model.member != nil{Button{showConnect=true}label:{Image(systemName:"antenna.radiowaves.left.and.right").font(.system(size:17)).frame(width:28,height:40)}.accessibilityLabel("Transmitir");MobileTransferButton(model:model,importer:model.importer,action:transfers)}
                    }.padding(.horizontal,10).padding(.vertical,8)
                    GeometryReader{g in ZStack(alignment:.leading){Rectangle().fill(surface.line);Rectangle().fill(surface.accent).frame(width:g.size.width*CGFloat(progress))}}.frame(height:2)
                }.frame(height:64).background(surface.raised,in:RoundedRectangle(cornerRadius:15)).clipShape(RoundedRectangle(cornerRadius:15))
                    .overlay(RoundedRectangle(cornerRadius:15).strokeBorder(surface.line))
                    .padding(.horizontal,10).padding(.bottom,4)
                    .buttonStyle(.plain)
            }
        }
        .sheet(isPresented:$showConnect){NavigationStack{MobileConnectPage(model:model)}}
        .onReceive(player.$track.removeDuplicates()){track=$0}
        .onReceive(player.$playing.removeDuplicates()){playing=$0}
        .onReceive(player.$loading.removeDuplicates()){loading=$0}
        .onReceive(player.$position.throttle(for:.milliseconds(250),scheduler:RunLoop.main,latest:true)){value in progress=min(1,max(0,value/max(1,player.duration)))}
    }
}

@MainActor
private struct MobileNowPlaying:View{
    @ObservedObject var model:MobileModel
    @ObservedObject var player:MobilePlayer
    var surface:MobileSurface
    var close:()->Void
    var openAlbum:(String)->Void
    var openArtist:(String)->Void
    @State private var lyricsOpen=false
    @State private var seeking=false
    @State private var draft=0.0
    @State private var experience:MobileExperience?
    @State private var carMode=false
    @State private var showQueue=false
    @State private var showConnect=false
    @State private var showShare=false
    @State private var showTransfers=false
    @State private var shareLyrics=false
    @State private var bookmarkEditor=false
    @State private var bookmarkLabel=""
    @State private var coverImage:UIImage?
    @Namespace private var artworkTransition
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    private var animations:Bool{!reduceMotion && !model.lowPower}
    private var animateWaves:Bool{lyricsOpen && model.wavesEnabled && animations && phase == .active && !carMode && !showQueue && !showShare && !showTransfers && experience==nil && !shareLyrics}
    private var ink:Color{lyricsOpen ? .white:.primary}
    private var muted:Color{lyricsOpen ? .white.opacity(0.70):surface.muted}
    private var buttonFill:Color{lyricsOpen ? .white.opacity(0.13):surface.soft}
    private var accent:Color{lyricsOpen ? .white:surface.accent}
    private var playerLayout:some View{
        GeometryReader{geo in
            let compact=geo.size.height<700
            let veryCompact=geo.size.height<500
            let side:CGFloat=geo.size.width<=370 ? 18:27
            let landscape=geo.size.width>geo.size.height
            Group{
                if landscape{
                    HStack(spacing:20){
                        artworkSpace(thumb:false,available:min(geo.size.width*0.42,geo.size.height-20))
                            .frame(maxWidth:.infinity,maxHeight:.infinity)
                        VStack(spacing:veryCompact ? 6:10){header;metadata;timeline;transport(compact:true);tools(compact:true);quality}
                            .frame(maxWidth:.infinity)
                    }.padding(.horizontal,side).padding(.vertical,8)
                }else{
                    VStack(spacing:compact ? 9:13){
                        Capsule().fill(muted.opacity(0.55)).frame(width:37,height:4).padding(.top,3)
                            .frame(maxWidth:.infinity).contentShape(Rectangle()).gesture(collapseGesture)
                        header
                        GeometryReader{artGeo in
                            artworkSpace(thumb:lyricsOpen,available:max(0,min(artGeo.size.width,artGeo.size.height,410)))
                                .frame(maxWidth:.infinity,maxHeight:.infinity)
                        }.frame(maxHeight:.infinity)
                        metadata
                        timeline
                        transport(compact:compact)
                        tools(compact:compact)
                        quality
                    }.padding(.horizontal,side).padding(.bottom,compact ? 8:15).frame(maxWidth:480)
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
        }
    }
    private var playerBackground:some View{
            ZStack{
                surface.background
                if lyricsOpen{
                    Color.black
                    if let coverImage,!model.lowPower{
                        Image(uiImage:coverImage).resizable().scaledToFill().blur(radius:32).scaleEffect(1.12)
                    }else if model.lowPower{surface.accentSoft.opacity(0.48)}
                    LinearGradient(stops:[.init(color:.black.opacity(0.20),location:0),.init(color:.black.opacity(0.30),location:0.25),.init(color:.black.opacity(0.82),location:0.72),.init(color:.black,location:1)],startPoint:.top,endPoint:.bottom)
                }else{
                    RadialGradient(colors:[surface.accentSoft,surface.background],center:.top,startRadius:10,endRadius:540)
                }
            }.clipped().ignoresSafeArea()
        }
    private var artworkKey:String{[player.track?.id ?? "",model.member?.id ?? "",String(lyricsOpen),String(model.lowPower)].joined(separator:"|")}
    var body:some View{
        playerLayout.background{playerBackground}
        .foregroundStyle(ink).tint(accent).buttonStyle(.plain)
        .task(id:artworkKey){
            coverImage=nil
            if lyricsOpen,!model.lowPower,let track=player.track{let image=await model.artwork(track);if !Task.isCancelled{coverImage=image}}
        }
        .sheet(item:$experience){experience in NavigationStack{MobileExperiencePage(model:model,experience:experience)}}
        .sheet(isPresented:$showQueue){NavigationStack{MobileQueuePage(model:model)}}
        .sheet(isPresented:$showConnect){NavigationStack{MobileConnectPage(model:model)}}
        .sheet(isPresented:$showShare){NavigationStack{MobileSharePage(model:model)}}
        .sheet(isPresented:$showTransfers){MobileTransferDashboard(model:model,importer:model.importer)}
        .sheet(isPresented:$shareLyrics){MobileLyricsShare(model:model)}
        .fullScreenCover(isPresented:$carMode){MobileCarView(model:model,player:player)}
        .alert("Guardar marcador",isPresented:$bookmarkEditor){TextField("Nombre (opcional)",text:$bookmarkLabel);Button("Guardar"){model.addBookmark(label:bookmarkLabel);bookmarkLabel=""};Button("Cancelar",role:.cancel){}}
        .onAppear{model.setLyricsPresentation(lyricsOpen);player.useVisualMeter(animateWaves)}
        .onChange(of:lyricsOpen){_,value in model.setLyricsPresentation(value)}
        .onChange(of:carMode){_,value in if !value{model.setLyricsPresentation(lyricsOpen);player.useVisualMeter(animateWaves)}}
        .onDisappear{model.setLyricsPresentation(false);player.useVisualMeter(false)}
        .onChange(of:animateWaves){_,value in player.useVisualMeter(value)}
        .onChange(of:player.track?.id){_,_ in seeking=false;draft=0}
    }
    private var collapseGesture:some Gesture{
        DragGesture(minimumDistance:25).onEnded{value in if value.translation.height>65 && abs(value.translation.height)>abs(value.translation.width){close()}}
    }
    private var header:some View{
        HStack(spacing:8){
            Button(action:close){Image(systemName:"chevron.down").font(.system(size:17,weight:.semibold)).frame(width:40,height:40).background(buttonFill,in:Circle())}
                .accessibilityLabel("Minimizar reproductor")
            Spacer(minLength:0)
            VStack(spacing:3){
                Text("Reproduciendo ahora").font(.system(size:13,weight:.bold)).tracking(0.4).lineLimit(1)
                if let playlist=player.originPlaylist.flatMap({id in model.playlists.first{$0.id==id}}){Text(playlist.name).font(.system(size:11)).foregroundStyle(muted).lineLimit(1)}
            }
            Spacer(minLength:0)
            Menu{
                if let song=player.track{
                    Button("Ver álbum",systemImage:"square.stack"){openAlbum(song.albumKey)}
                    Button("Ver artista",systemImage:"person"){openArtist(song.artist.folded)}
                    Button("Marcador musical",systemImage:"bookmark"){bookmarkEditor=true}
                    Button("Nøise Data",systemImage:"sparkles"){experience = .data}
                    Button("Nøise Connections",systemImage:"globe"){experience = .connections}
                    if model.member != nil,model.localURL(song)==nil{Button("Descargar canción",systemImage:"arrow.down.to.line"){model.enqueue([song])}}
                }
                if model.member != nil{Button("Procesos",systemImage:"icloud"){showTransfers=true}}
                Button("Modo carro",systemImage:"car"){carMode=true}
            }label:{Image(systemName:"ellipsis").font(.system(size:19,weight:.semibold)).frame(width:40,height:40).background(buttonFill,in:Circle())}
                .accessibilityLabel("Opciones")
        }.contentShape(Rectangle()).gesture(collapseGesture)
    }
    @ViewBuilder private func artworkSpace(thumb:Bool,available:CGFloat)->some View{
        if lyricsOpen{
            VStack(spacing:12){
                HStack(spacing:11){
                    MobileArt(model:model,track:player.track).frame(width:49,height:49).matchedGeometryEffect(id:"cover",in:artworkTransition)
                    Button{if let track=player.track{openAlbum(track.albumKey)}}label:{VStack(alignment:.leading,spacing:3){Text("Álbum:").font(.system(size:12)).foregroundStyle(muted);Text(player.track?.albumLabel ?? "Nøise").font(.system(size:13,weight:.semibold)).lineLimit(1)}.frame(maxWidth:.infinity,alignment:.leading)}
                    Button{shareLyrics=true}label:{Image(systemName:"square.and.arrow.up").font(.system(size:19)).frame(width:49,height:49).background(buttonFill,in:Circle())}.disabled(model.lyricsDisplay.isEmpty).accessibilityLabel("Compartir letra")
                }
                MobileLyrics(model:model,player:player,immersive:true).frame(maxHeight:.infinity)
            }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
        }else{
            ZStack(alignment:.bottomLeading){
                MobileAnimatedArt(model:model,track:player.track)
                    .frame(width:available,height:available).clipShape(RoundedRectangle(cornerRadius:25))
                    .matchedGeometryEffect(id:"cover",in:artworkTransition)
                Button{bookmarkEditor=true}label:{Image(systemName:"bookmark").font(.system(size:16,weight:.medium)).foregroundStyle(.white).frame(width:38,height:38).background(.black.opacity(0.48),in:Circle())}.padding(12)
                    .disabled(player.track==nil)
                if model.audioPrefs.equalizer.enabled{Text("Nøise EQ").font(.caption2.bold()).padding(7).foregroundStyle(.white).background(.black.opacity(0.55),in:Capsule()).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.bottomTrailing).padding(12)}
            }
            .frame(width:available,height:available)
            .scaleEffect(animations && !player.playing ? 0.94:1)
            .animation(animations ? .easeInOut(duration:0.32):nil,value:player.playing)
            .shadow(color:surface.accent.opacity(model.lowPower ? 0:0.16),radius:18,y:8)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:25).onEnded{value in
                if abs(value.translation.width)>abs(value.translation.height){if value.translation.width<0{player.next()}else{player.previous()}}
                else if value.translation.height>65{close()}else if value.translation.height < -55{toggleLyrics()}
            })
        }
    }
    private var metadata:some View{
        HStack(spacing:10){
            VStack(alignment:.leading,spacing:4){
                Button{if let song=player.track{openAlbum(song.albumKey)}}label:{Text(player.track?.title ?? "Tu música te espera").font(.system(size:24,weight:.heavy)).tracking(-0.5).lineLimit(1).minimumScaleFactor(0.78)}
                Button{if let song=player.track{openArtist(song.artist.folded)}}label:{Text(player.track?.artistLabel ?? "Nøise").font(.system(size:15)).foregroundStyle(muted).lineLimit(1)}
            }.frame(maxWidth:.infinity,alignment:.leading)
            if let song=player.track{
                Button{model.favorite(song)}label:{Image(systemName:model.library.favorites.contains(song.id) ? "heart.fill":"heart").font(.system(size:20,weight:.medium)).foregroundStyle(model.library.favorites.contains(song.id) ? accent:ink).frame(width:44,height:44).background(buttonFill,in:Circle())}.accessibilityLabel("Favorito")
            }
        }.background{
            if animateWaves{
                LyricRibbons(active:player.playing,color:.white.opacity(0.58),amplitude:{player.visualAmplitude})
                    .frame(height:84).opacity(0.38).mask(LinearGradient(colors:[.clear,.black,.black,.clear],startPoint:.leading,endPoint:.trailing)).allowsHitTesting(false)
            }
        }
    }
    private var timeline:some View{
        let end=max(0.001,player.duration),current=seeking ? draft:player.position
        return VStack(spacing:1){
            MobileProgressSlider(value:Binding(get:{min(end,max(0,current))},set:{draft=$0;if !seeking{player.seek($0)}}),duration:end,tint:accent,onEditing:{editing in
                if editing{draft=player.position;seeking=true}else if seeking{player.seek(draft);seeking=false}
            }).id(player.track?.id)
            HStack{Text(mobileTime(current));Spacer();Text(mobileTime(player.duration))}.font(.system(size:11,weight:.medium).monospacedDigit()).foregroundStyle(muted)
        }
    }
    private func transport(compact:Bool)->some View{
        let size:CGFloat=compact ? 57:68
        return HStack(spacing:0){
            Button{player.shuffle.toggle()}label:{Image(systemName:"shuffle").font(.system(size:21,weight:.medium)).foregroundStyle(player.shuffle ? accent:muted).frame(maxWidth:.infinity).frame(height:44)}
            Button{player.previous()}label:{Image(systemName:"backward.end.fill").font(.system(size:26,weight:.semibold)).frame(maxWidth:.infinity).frame(height:48)}
            Button{player.toggle()}label:{
                ZStack{
                    Circle().fill(accent)
                    if player.loading{ProgressView().tint(lyricsOpen ? .black:surface.background)}
                    else{Image(systemName:player.playing ? "pause.fill":"play.fill").font(.system(size:27,weight:.semibold)).foregroundStyle(lyricsOpen ? .black:surface.background)}
                }.frame(width:size,height:size)
            }.accessibilityLabel(player.playing ? "Pausar":"Reproducir")
            Button{player.next()}label:{Image(systemName:"forward.end.fill").font(.system(size:26,weight:.semibold)).frame(maxWidth:.infinity).frame(height:48)}
            Button{player.cycleRepeat()}label:{Image(systemName:player.repeatMode == .one ? "repeat.1":"repeat").font(.system(size:21,weight:.medium)).foregroundStyle(player.repeatMode == .off ? muted:accent).frame(maxWidth:.infinity).frame(height:44)}
        }.frame(maxWidth:.infinity).disabled(player.track==nil)
    }
    private func tool(_ icon:String,title:String,active:Bool=false,height:CGFloat,action:@escaping ()->Void)->some View{
        Button(action:action){Image(systemName:icon).font(.system(size:20,weight:.medium)).frame(maxWidth:.infinity).frame(height:height).foregroundStyle(active ? accent:ink).background(active ? surface.accentSoft:buttonFill,in:RoundedRectangle(cornerRadius:18)).overlay(RoundedRectangle(cornerRadius:18).strokeBorder(active ? accent:Color.clear))}
            .accessibilityLabel(title)
    }
    private func tools(compact:Bool)->some View{
        let h:CGFloat=compact ? 42:47
        return HStack(spacing:10){
            tool("list.bullet",title:"Cola de reproducción",height:h){showQueue=true}
            tool("quote.bubble",title:lyricsOpen ? "Ocultar letras":"Mostrar letras",active:lyricsOpen,height:h){toggleLyrics()}
            if model.member != nil{
                tool("antenna.radiowaves.left.and.right",title:"Transmitir",active:model.activePlaybackDevice != nil && !model.ownsDevice,height:h){showConnect=true}
                Button{if model.activePlaybackDevice != nil && !model.ownsDevice{showConnect=true}else{showShare=true}}label:{VStack(spacing:2){Text("Nøise Share").font(.system(size:11,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.75);Image(systemName:"person.2.wave.2").font(.system(size:15))}.frame(maxWidth:.infinity).frame(height:h).background(buttonFill,in:RoundedRectangle(cornerRadius:18))}
            }else{
                tool("arrow.down.to.line",title:"Descarga",height:h){if let song=player.track{model.enqueue([song])}}.disabled(player.track==nil || model.member==nil)
            }
        }
    }
    private var quality:some View{
        Text(player.error ?? ("Nøise · "+(player.track?.quality ?? "Audio"))).font(.system(size:12)).foregroundStyle(player.error==nil ? muted:.red).lineLimit(1).frame(maxWidth:.infinity)
    }
    private func toggleLyrics(){withAnimation(animations ? .easeInOut(duration:0.34):nil){lyricsOpen.toggle()}}
}

private struct MobileProgressSlider:View{
    @Binding var value:Double
    var duration:Double
    var tint:Color
    var onEditing:(Bool)->Void
    @State private var dragging=false
    var body:some View{
        GeometryReader{g in
            let usable=max(1,g.size.width-12),p=CGFloat(min(1,max(0,value/max(0.001,duration))))
            ZStack(alignment:.leading){
                Capsule().fill(tint.opacity(0.24)).frame(height:4).padding(.horizontal,6)
                Capsule().fill(tint.opacity(0.9)).frame(width:usable*p,height:4).padding(.leading,6)
                Circle().fill(tint).frame(width:12,height:12).offset(x:usable*p)
            }.frame(maxWidth:.infinity,maxHeight:.infinity).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:0,coordinateSpace:.local).onChanged{d in
                    if !dragging{dragging=true;onEditing(true)}
                    value=duration*Double(min(1,max(0,(d.location.x-6)/usable)))
                }.onEnded{d in
                    guard dragging else{return}
                    value=duration*Double(min(1,max(0,(d.location.x-6)/usable)))
                    onEditing(false);dragging=false
                })
        }.frame(height:25)
            .accessibilityElement(children:.ignore).accessibilityLabel("Posición de reproducción").accessibilityValue(mobileTime(value))
            .accessibilityAdjustableAction{direction in
                switch direction{case .increment:value=min(duration,value+5);case .decrement:value=max(0,value-5);@unknown default:break}
            }
    }
}

@MainActor
private struct MobileLyricsShare:View{
    @ObservedObject var model:MobileModel
    @Environment(\.dismiss) private var dismiss
    @State private var selected=Set<Int>()
    var body:some View{
        NavigationStack{
            List(model.lyricsDisplay){line in
                Button{if selected.contains(line.id){selected.remove(line.id)}else if selected.count<3{selected.insert(line.id)}}label:{
                    HStack{Text(line.text);Spacer();Image(systemName:selected.contains(line.id) ? "checkmark.circle.fill":"circle")}
                }.buttonStyle(.plain)
            }.navigationTitle("Compartir letra")
                .onReceive(model.player.$track.removeDuplicates()){_ in selected=[]}
                .safeAreaInset(edge:.bottom){
                    if !selected.isEmpty{
                        ShareLink(item:model.lyricsDisplay.filter{selected.contains($0.id)}.map(\.text).joined(separator:"\n")+"\n"+(model.player.track?.title ?? "")){
                            Label("Compartir \(selected.count) de 3 renglones",systemImage:"square.and.arrow.up").frame(maxWidth:.infinity).padding()
                        }.buttonStyle(.borderedProminent).padding()
                    }
                }
                .toolbar{ToolbarItem(placement:.confirmationAction){Button("Cerrar"){dismiss()}}}
        }
    }
}
@MainActor
struct MobileQueuePage:View{
    @ObservedObject var model:MobileModel
    @Environment(\.dismiss) private var dismiss
    @State private var revision=0
    var readOnly=false
    var body:some View{
        let _=revision
        let canEdit = !readOnly && !model.queueReadOnly
        let rows=model.visibleQueue(),current=model.visibleQueueIndex
        List{
            if !canEdit{Text("Cola compartida · solo lectura").font(.caption).foregroundStyle(.secondary)}
            if rows.isEmpty{Text(model.queueReadOnly ? "Esperando la cola del anfitrión o dispositivo…":"Tu cola está vacía").foregroundStyle(.secondary)}
            ForEach(rows.filter{$0.id>=current}){row in
                HStack(spacing:10){
                    MobileArt(model:model,track:row.track).frame(width:45,height:45)
                    VStack(alignment:.leading,spacing:3){
                        Text(row.track.title).lineLimit(1)
                        Text(row.track.artistLabel).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    if row.id==current{Image(systemName:"waveform").foregroundStyle(.tint)}
                    else if canEdit{Button{model.player.removeUpcoming(row.id)}label:{Image(systemName:"xmark")}.buttonStyle(.borderless).accessibilityLabel("Quitar de la cola")}
                }.contentShape(Rectangle()).onTapGesture{if canEdit{model.player.jump(row.id)}}
            }
        }.navigationTitle("Cola de reproducción")
            .toolbar{ToolbarItem(placement:.confirmationAction){Button("Listo"){dismiss()}}}
            .onReceive(model.player.$queue.removeDuplicates()){_ in revision+=1}
            .onReceive(model.player.$index.removeDuplicates()){_ in revision+=1}
    }
}
@MainActor
struct MobileLyrics:View{
    @ObservedObject var model:MobileModel
    @ObservedObject var player:MobilePlayer
    var immersive=false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body:some View{
        VStack(alignment:.leading){
            if let doc=model.lyrics{
                if !immersive{HStack{Text("Letras").font(.headline);Spacer();Button{model.saveLyrics()}label:{Image(systemName:model.lyricsSaved ? "checkmark.circle.fill":"arrow.down.circle")}}}
                if doc.instrumental{ContentUnavailableView("Instrumental",systemImage:"music.note")}
                else if doc.lines.isEmpty{ScrollView{Text(doc.plain).font(.title2.bold()).frame(maxWidth:.infinity,alignment:.leading)}}
                else{
                    let lines=model.lyricsDisplay
                    let index=LyricPresentation.active(lines,position:player.position)
                    let primary=index.flatMap{lines.indices.contains($0) ? lines[$0]:nil}
                    let active=primary?.id
                    let voices=model.voiceTimeline.active(at:player.position,excluding:primary)
                    ScrollViewReader{proxy in
                        ScrollView{LazyVStack(alignment:.leading,spacing:20){
                            ForEach(lines){line in
                                VStack(alignment:.leading,spacing:8){
                                    Button{player.seek(line.time)}label:{
                                        lyricText(line,active:line.id==active,size:immersive ? (line.id==active ? 34:25):26)
                                    }.buttonStyle(.plain)
                                    if line.id==active{
                                        ForEach(voices){voice in lyricText(voice,active:true,size:voice.role == .background ? 16:20)}
                                    }
                                }.id(line.id)
                            }
                        }.padding(.vertical,28)}.scrollIndicators(.hidden)
                            .mask(immersive ? AnyView(LinearGradient(stops:[.init(color:.clear,location:0),.init(color:.black,location:0.08),.init(color:.black,location:0.88),.init(color:.clear,location:1)],startPoint:.top,endPoint:.bottom)):AnyView(Rectangle()))
                        .onChange(of:active){_,value in if let value{withAnimation(reduceMotion || model.lowPower ? nil:.easeInOut(duration:0.35)){proxy.scrollTo(value,anchor:.center)}}}
                        .onAppear{if let active{proxy.scrollTo(active,anchor:.center)}}
                    }
                }
            }else if model.lyricsLoading{ProgressView("Buscando letra…").frame(maxWidth:.infinity,maxHeight:.infinity)}
            else{ContentUnavailableView("Sin letra disponible",systemImage:"quote.bubble")}
            if immersive,let doc=model.lyrics,doc.hasText{
                HStack{Button{model.saveLyrics()}label:{Label(model.lyricsSaved ? "Guardada":"Letras",systemImage:model.lyricsSaved ? "checkmark.circle.fill":"arrow.down.to.line").font(.system(size:11,weight:.semibold)).padding(7).background(.white.opacity(0.14),in:Capsule())};Spacer();Text(doc.source?.label ?? "").font(.system(size:10)).foregroundStyle(.white.opacity(0.6))}
            }
        }
    }
    private func lyricText(_ line:LyricLine,active:Bool,size:CGFloat)->some View{
        Group{
            if model.lyricPrefs.wordSync,active,let words=line.words,!words.isEmpty{
                words.reduce(Text("")){text,word in text+Text(word.text).foregroundColor(.primary.opacity(0.35+0.65*word.progress(at:player.position)))}
            }else{Text(line.words?.map(\.text).joined() ?? (line.text.isEmpty ? "♪":line.text)).foregroundStyle(immersive ? Color.white.opacity(active ? 1:0.40):active ? Color.primary:Color.secondary)}
        }.font(.system(size:size,weight:active ? .heavy:.semibold)).frame(maxWidth:.infinity,alignment:line.vocalRight==true ? .trailing:.leading).multilineTextAlignment(line.vocalRight==true ? .trailing:.leading)
    }

}
@MainActor
struct MobileSettings:View{
    @ObservedObject var model:MobileModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("ios.theme") private var theme="Oscuro"
    @State private var supabase=""
    @State private var key=""
    @State private var worker=""
    @State private var owner=""
    @State private var email=""
    @State private var password=""
    @State private var signing=false
    @State private var importConfig=false
    @State private var validating=false
    @State private var didPopulate=false
    @State private var accountError:String?
    private enum AccountField:Hashable{case email,password}
    @FocusState private var accountFocus:AccountField?
    private var draft:Deployment{Deployment(supabaseUrl:supabase,supabaseKey:key,workerUrl:worker,ownerId:owner)}
    private var accountBusy:Bool{signing || validating || model.restoringAccount}
    private var hasDeployment:Bool{!supabase.isEmpty && !key.isEmpty && !worker.isEmpty && !owner.isEmpty}
    private var savedDeployment:Bool{model.config.map{$0==draft} ?? false}
    var body:some View{
        NavigationStack{
            Form{
                Section("Cuenta"){
                    if let user=model.member{
                        Text(user.email ?? "Cuenta Nøise");Text(model.syncStatus).foregroundStyle(.secondary)
                        Button("Sincronizar"){model.refresh()}
                        Button("Cerrar sesión",role:.destructive){Task{await model.signOut()}}
                    }else{
                        accountFields
                    }
                }
                Section("Apariencia"){Picker("Tema",selection:$theme){ForEach(["Monocromático","Claro","Oscuro","OLED","Sistema"],id:\.self){Text($0).tag($0)}}}
                Section("Audio y descargas"){
                    Toggle("Modo sin conexión",isOn:$model.offline)
                    Toggle("Reproducción automática",isOn:$model.autoplayEnabled)
                    HStack{Text("Crossfade");Slider(value:$model.crossfade,in:0...12,step:1);Text("\(Int(model.crossfade)) s").monospacedDigit()}
                    Toggle("Portadas animadas",isOn:$model.motionEnabled)
                    Toggle("Ondas de audio",isOn:$model.wavesEnabled)
                    Toggle("Normalización",isOn:$model.audioPrefs.normalization)
                    Toggle("Sin pausas (archivos locales)",isOn:$model.audioPrefs.gapless)
                    NavigationLink("Nøise EQ"){MobileEQSettings(model:model)}
                    Picker("Calidad de descarga",selection:$model.offlinePreferences.downloadQuality){ForEach(AudioQuality.allCases){Text($0.label).tag($0)}}
                    Picker("Calidad de streaming",selection:$model.offlinePreferences.streamQuality){ForEach(AudioQuality.allCases){Text($0.label).tag($0)}}
                    NavigationLink("Cola de descargas"){ScrollView{MobileDownloadJobs(model:model).padding(18)}.navigationTitle("Descargas")}
                }
                if model.member != nil{Section("Administración"){NavigationLink("Solicitudes y usuarios"){MobileAdminPage(model:model)}}}
                Section("Servicios"){
                    Toggle("Tienda integrada",isOn:$model.storeIntegrated)
                    Picker("Proveedor de tienda",selection:$model.storeProvider){ForEach(MobileStoreProvider.allCases){Text($0.rawValue).tag($0)}}
                    if model.member != nil{NavigationLink("Añadir música"){MobileImportPage(importer:model.importer,telegram:model.telegramLink)};NavigationLink("Telegram"){MobileTelegramFilesInfo(service:model.telegramLink)}}
                    NavigationLink("Nøise Share y dispositivos"){MobileSharePage(model:model)};NavigationLink("Inteligencia artificial"){MobileAISettings(model:model)};NavigationLink("Spotify"){MobileSpotifySettings(model:model)}}
                Section("Letras"){
                    Toggle("Lyrics Sync",isOn:Binding(get:{model.lyricPrefs.wordSync},set:{var prefs=model.lyricPrefs;prefs.wordSync=$0;model.lyricPrefs=prefs}))
                    Toggle("Lyrics Kanji",isOn:Binding(get:{model.lyricPrefs.preferKanji},set:{var prefs=model.lyricPrefs;prefs.preferKanji=$0;model.lyricPrefs=prefs}))
                    Picker("Proveedor",selection:Binding(get:{model.lyricPrefs.provider},set:{var prefs=model.lyricPrefs;prefs.provider=$0;model.lyricPrefs=prefs})){ForEach(LyricProvider.allCases){Text($0.label).tag($0)}}
                }
                if model.annualPreviewOwner && AnnualWindow.previewAllowed(){Section("Pruebas"){Toggle("Mostrar Wrapped anual",isOn:$model.annualPreview)}}
                Section{Text("NøiseCore iOS · 0.5.1").foregroundStyle(.secondary)}
            }.navigationTitle("Ajustes").toolbar{ToolbarItem(placement:.confirmationAction){Button("Listo"){dismiss()}}}
            .onAppear{
                if !didPopulate{didPopulate=true;if let c=model.config{populate(c)}}
            }
            .onChange(of:model.config){previous,current in
                if let current,previous.map({$0==draft}) ?? !hasDeployment{populate(current)}
            }
            .fileImporter(isPresented:$importConfig,allowedContentTypes:[.json]){result in
                do{
                    let url=try result.get();let accessed=url.startAccessingSecurityScopedResource()
                    defer{if accessed{url.stopAccessingSecurityScopedResource()}}
                    populate(try Deployment.importJSON(Data(contentsOf:url)));accountError=nil
                }catch{accountError=error.localizedDescription}
            }
            .alert("Nøise",isPresented:Binding(get:{model.notice != nil},set:{if !$0{model.notice=nil}})){Button("Aceptar"){model.notice=nil}}message:{Text(model.notice ?? "")}
        }
        .preferredColorScheme(theme=="Claro" ? .light:theme=="Sistema" ? nil:.dark)
    }
    @ViewBuilder private var accountFields:some View{
        Group{
            TextField("URL Supabase",text:$supabase).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField("Clave publishable o anon",text:$key).textInputAutocapitalization(.never).autocorrectionDisabled()
            TextField("URL Worker R2",text:$worker).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            TextField("UUID propietario",text:$owner).textInputAutocapitalization(.never).autocorrectionDisabled()
            HStack(spacing:12){
                Button("Importar JSON"){accountFocus=nil;accountError=nil;importConfig=true}.buttonStyle(.borderless)
                Spacer()
                Button(action:validateConfiguration){
                    if validating{ProgressView().tint(.white)}else{Text("Validar")}
                }.buttonStyle(.borderedProminent).tint(.green)
                    .disabled(!hasDeployment || validating)
                    .accessibilityLabel(validating ? "Validando configuración":"Validar configuración")
            }
            if savedDeployment{Label("Configuración guardada",systemImage:"checkmark.circle.fill").foregroundStyle(.green).font(.footnote)}
            else if hasDeployment{Text("Valida para guardar la configuración.").font(.footnote).foregroundStyle(.secondary)}
            TextField("Correo",text:$email)
                .keyboardType(.emailAddress).textContentType(.username)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .focused($accountFocus,equals:.email).submitLabel(.next)
                .onSubmit{accountFocus = .password}.submitScope()
            SecureField("Contraseña",text:$password)
                .textContentType(.password).textInputAutocapitalization(.never).autocorrectionDisabled()
                .focused($accountFocus,equals:.password).submitLabel(.go)
                .onSubmit(signIn).submitScope()
            Button(signing ? "Iniciando…":"Iniciar sesión",action:signIn)
                .disabled(!hasDeployment || email.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || password.isEmpty)
        }.disabled(accountBusy)
        if model.restoringAccount{ProgressView("Restaurando configuración…")}
        if let accountError{Text(accountError).foregroundStyle(.red).font(.footnote)}
    }
    private func validateConfiguration(){
        guard !accountBusy,hasDeployment else{return}
        let candidate=draft;accountFocus=nil;accountError=nil;validating=true
        Task{
            defer{validating=false}
            do{populate(try await model.validateDeployment(candidate))}
            catch{accountError=error.localizedDescription}
        }
    }
    private func signIn(){
        let address=email.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !accountBusy,hasDeployment,!address.isEmpty,!password.isEmpty else{return}
        let candidate=draft,secret=password
        accountFocus=nil;accountError=nil;signing=true
        Task{
            defer{signing=false}
            do{try await model.signIn(candidate,email:address,password:secret);password="";dismiss()}
            catch{accountError=error.localizedDescription}
        }
    }
    private func populate(_ c:Deployment){supabase=c.supabaseUrl;key=c.supabaseKey;worker=c.workerUrl;owner=c.ownerId}
}
