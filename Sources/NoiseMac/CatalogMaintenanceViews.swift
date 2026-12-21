import SwiftUI
import AppKit
import UniformTypeIdentifiers
import NoiseCore

struct AlbumMaintenanceTarget:Identifiable{
    let id:String
    let rows:[Track]
    var order=false
}
struct ArtistMaintenanceTarget:Identifiable{
    var id:String{name}
    let name:String
}

@MainActor
struct AlbumMaintenancePanel:View{
    @ObservedObject var model:AppModel
    let target:AlbumMaintenanceTarget
    @Environment(\.dismiss) private var dismiss
    @State private var tab:Int
    @State private var name:String
    @State private var query:String
    @State private var cover:Data?
    @State private var releases:[AlbumRelease]=[]
    @State private var selected:AlbumRelease?
    @State private var searching=false
    @State private var saving=false
    @State private var completed=0
    @State private var total=0
    @State private var status=""
    @State private var errors:[String]=[]
    init(model:AppModel,target:AlbumMaintenanceTarget){
        self.model=model;self.target=target
        _tab=State(initialValue:target.order ? 1:0)
        let title=target.rows.first?.albumLabel ?? ""
        _name=State(initialValue:title);_query=State(initialValue:title)
    }
    private var oldTitle:String{target.rows.first?.albumLabel ?? ""}
    private var artist:String{target.rows.first.map{$0.albumArtist ?? $0.artist} ?? ""}
    private var modified:[MetadataChange]{selected?.match(target.rows).filter{($0.track.trackNumber ?? 0) != $0.edit.trackNumber || ($0.track.discNumber ?? 1) != $0.edit.discNumber} ?? []}
    var body:some View{
        VStack(alignment:.leading,spacing:15){
            HStack{Text(oldTitle).font(.title2.bold()).lineLimit(2);Spacer();Button("Cerrar"){dismiss()}.disabled(saving).keyboardShortcut(.cancelAction)}
            Text(artist+" · \(target.rows.count) canciones").foregroundStyle(.secondary)
            Picker("Álbum",selection:$tab){Text("Editar álbum").tag(0);Text("Ajustar orden").tag(1)}.pickerStyle(.segmented).labelsHidden().disabled(saving || searching)
                .onChange(of:tab){_,_ in releases=[];selected=nil;status="";errors=[]}
            ScrollView{
                VStack(alignment:.leading,spacing:12){
                    if tab==0{coverEditor}else{orderEditor}
                    if !errors.isEmpty{ForEach(errors.indices,id:\.self){i in Text(errors[i]).font(.caption).foregroundStyle(.secondary)}}
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
            if searching{ProgressView().controlSize(.small)}
            if saving{ProgressView(value:Double(completed),total:Double(max(1,total)));Text("\(completed) / \(total)").font(.caption).monospacedDigit()}
            if !status.isEmpty{Text(status).font(.callout).foregroundStyle(.secondary)}
            HStack{Spacer()
                if tab==0{
                    Button("Guardar"){saveAlbum()}.buttonStyle(.borderedProminent)
                        .disabled(saving || searching || model.isOffline || model.catalogMutation || name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || name.utf16.count>120 || (name==oldTitle && cover==nil))
                }else{
                    Button("Aplicar ajuste"){applyOrder()}.buttonStyle(.borderedProminent)
                        .disabled(modified.isEmpty || saving || searching || model.isOffline || model.catalogMutation)
                }
            }
        }.padding(24).frame(width:660,height:600).interactiveDismissDisabled(saving)
    }
    private var coverEditor:some View{
        VStack(alignment:.leading,spacing:10){
            HStack(alignment:.top,spacing:18){
                Group{if let cover,let image=NSImage(data:cover){Image(nsImage:image).resizable().scaledToFill().frame(width:145,height:145).clipped().clipShape(RoundedRectangle(cornerRadius:12))}else{SongArt(model:model,track:target.rows.first).frame(width:145)}}
                VStack(alignment:.leading,spacing:10){
                    TextField("Nombre del álbum",text:$name).textFieldStyle(.roundedBorder)
                    Button("Seleccionar archivo"){chooseFile()}.disabled(saving)
                    if cover != nil{Button("Conservar portada actual"){cover=nil}.disabled(saving)}
                    Text("La portada seleccionada se aplicará a todas las pistas de este álbum.").font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack{
                TextField("Buscar portadas",text:$query).textFieldStyle(.roundedBorder).onSubmit{lookup()}
                Button("Buscar"){lookup()}.disabled(searching || saving || query.isEmpty)
            }
            ForEach(releases){release in
                HStack{
                    VStack(alignment:.leading){Text(release.title).font(.headline);Text(release.source+" · "+release.artists.joined(separator:", ")).font(.caption).foregroundStyle(.secondary)}
                    Spacer()
                    if let art=release.artwork{Button("Ver portada"){Task{
                        searching=true;defer{searching=false}
                        do{cover=try await model.ownerAlbumArtwork(art);status="Portada seleccionada."}
                        catch{status=error.localizedDescription}
                    }}.disabled(searching || saving)}
                }.padding(8).background(.secondary.opacity(0.055),in:RoundedRectangle(cornerRadius:9))
            }
        }
    }
    private var orderEditor:some View{
        VStack(alignment:.leading,spacing:10){
            Button{lookup()}label:{Label("Buscar ediciones",systemImage:"magnifyingglass")}.disabled(searching || saving)
            ForEach(releases){edition in
                Button{selected=edition}label:{
                    HStack{
                        Image(systemName:selected?.id==edition.id ? "checkmark.circle.fill":"circle").foregroundStyle(model.color)
                        VStack(alignment:.leading){Text(edition.title);Text(edition.source+" · "+edition.date+" · \(edition.match(target.rows).count) coincidencias").font(.caption).foregroundStyle(.secondary)}
                        Spacer()
                    }.padding(9).contentShape(Rectangle())
                }.buttonStyle(.plain).background(.secondary.opacity(0.055),in:RoundedRectangle(cornerRadius:9))
            }
            if let selected{
                Text("\(selected.match(target.rows).count) coincidencias seguras · \(modified.count) cambios").font(.headline)
                ForEach(modified){row in
                    HStack{Text(row.track.title).lineLimit(2);Spacer();Text("\(row.track.discNumber ?? 1):\(row.track.trackNumber ?? 0) → \(row.edit.discNumber):\(row.edit.trackNumber)").monospacedDigit()}
                }
                let missing=max(0,target.rows.count-selected.match(target.rows).count)
                if missing>0{Text("\(missing) pistas ambiguas o no encontradas se conservarán intactas.").font(.caption).foregroundStyle(.secondary)}
            }
        }
    }
    private func lookup(){
        guard !searching,!saving else{return}
        searching=true;status="";releases=[];selected=nil
        Task{defer{searching=false}
            do{releases=try await model.lookupAlbum(target.rows,order:tab==1,coverQuery:tab==0 ? query:nil)
                selected=tab==1 ? releases.first:nil
                if releases.isEmpty{status="No se encontraron coincidencias seguras."}}
            catch{status=error.localizedDescription}
        }
    }
    private func chooseFile(){
        let panel=NSOpenPanel();panel.allowedContentTypes=[.image];panel.allowsMultipleSelection=false;panel.canChooseDirectories=false
        guard panel.runModal() == .OK,let url=panel.url else{return}
        searching=true
        Task{defer{searching=false};do{cover=try await Task.detached(priority:.utility){try CatalogArtwork.prepare(url)}.value;status="Portada seleccionada."}catch{status=error.localizedDescription}}
    }
    private func saveAlbum(){
        let renamed=name.trimmingCharacters(in:.whitespacesAndNewlines),oldKey=target.id
        saving=true;completed=0;total=target.rows.count;errors=[]
        Task{defer{saving=false}
            do{
                errors=try await model.editAlbum(target.rows,name:renamed==oldTitle ? nil:renamed,cover:cover){done,all in completed=done;total=all}
                status=errors.isEmpty ? "Álbum actualizado.":"Se completó con \(errors.count) incidencias."
                if errors.isEmpty{
                    if renamed != oldTitle,case .album(let key)=model.route,key==oldKey{
                        model.navigate(.album(artist.folded+"\u{001F}"+renamed.folded))
                    }
                    dismiss()
                }
            }catch{status=error.localizedDescription}
        }
    }
    private func applyOrder(){
        let changes=modified
        saving=true;completed=0;total=changes.count;errors=[]
        Task{defer{saving=false}
            do{
                errors=try await model.bulkCatalog(changes){done,all in completed=done;total=all}
                status=errors.isEmpty ? "Orden actualizado.":"\(errors.count) pistas no modificadas."
                if errors.isEmpty{dismiss()}
            }catch{status=error.localizedDescription}
        }
    }
}

@MainActor
struct CatalogBulkPanel:View{
    @ObservedObject var model:AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var changes:[MetadataChange]=[]
    @State private var excluded:Set<String>=[]
    @State private var busy=false
    @State private var prepared=false
    @State private var status=""
    @State private var errors:[String]=[]
    @State private var done=0
    @State private var total=0
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            HStack{Text("Mantenimiento de metadatos").font(.title2.bold());Spacer();Button("Cerrar"){dismiss()}.disabled(busy).keyboardShortcut(.cancelAction)}
            HStack{
                Button("Actualizar antiguos"){prepare(legacy:true)}
                Button("Unificar artistas"){prepare(legacy:false)}
            }.disabled(busy || model.isOffline)
            if prepared{Text("\(changes.count-excluded.count) cambios seleccionados").foregroundStyle(.secondary)}
            ScrollView{
                LazyVStack(alignment:.leading,spacing:8){
                    ForEach($changes){$row in
                        VStack(alignment:.leading,spacing:7){
                            Toggle(isOn:Binding(get:{!excluded.contains(row.id)},set:{if $0{excluded.remove(row.id)}else{excluded.insert(row.id)}})){
                                Text(row.track.title).font(.headline)
                            }.toggleStyle(.checkbox)
                            Text(row.track.artistLabel+" · "+row.track.albumLabel).foregroundStyle(.secondary).font(.caption)
                            ForEach(row.edit.artists.indices,id:\.self){index in
                                HStack{
                                    TextField("Artista",text:$row.edit.artists[index]).textFieldStyle(.roundedBorder)
                                    Button{if row.edit.artists.count>1{row.edit.artists.remove(at:index)}}label:{Image(systemName:"minus.circle")}.disabled(row.edit.artists.count<=1)
                                }
                            }
                            Button("Añadir artista"){if row.edit.artists.count<12{row.edit.artists.append("")}}.disabled(row.edit.artists.count>=12)
                            TextField("Artista del álbum",text:$row.edit.albumArtist).textFieldStyle(.roundedBorder)
                            HStack{Stepper("Disco \(row.edit.discNumber)",value:$row.edit.discNumber,in:1...999);Stepper("Pista \(row.edit.trackNumber)",value:$row.edit.trackNumber,in:0...999)}
                        }.padding(11).background(.secondary.opacity(0.06),in:RoundedRectangle(cornerRadius:10)).disabled(busy)
                    }
                    ForEach(errors.indices,id:\.self){i in Text(errors[i]).font(.caption).foregroundStyle(.secondary)}
                }
            }
            if busy{ProgressView(value:Double(done),total:Double(max(1,total)))}
            if !status.isEmpty{Text(status).font(.caption).foregroundStyle(.secondary)}
            HStack{Spacer();Button("Aplicar cambios"){
                let selected=changes.filter{!excluded.contains($0.id)}
                busy=true;done=0;total=selected.count
                Task{defer{busy=false}
                    do{errors=try await model.bulkCatalog(selected){n,all in done=n;total=all};status=errors.isEmpty ? "Metadatos actualizados.":"\(errors.count) incidencias.";changes=[];prepared=false}
                    catch{status=error.localizedDescription}
                }
            }.buttonStyle(.borderedProminent).disabled(busy || !prepared || changes.filter{!excluded.contains($0.id)}.isEmpty || changes.contains{!excluded.contains($0.id) && $0.edit.request==nil} || model.isOffline || model.catalogMutation)}
        }.padding(24).frame(width:640,height:650).interactiveDismissDisabled(busy)
    }
    private func prepare(legacy:Bool){
        excluded=[];errors=[];status="";prepared=false;busy=true
        Task{defer{busy=false}
            if legacy{
                do{changes=try await model.prepareLegacyMetadata{n,all in done=n;total=all}}
                catch{status=error.localizedDescription;return}
            }else{changes=CatalogMaintenancePlan.canonical(model.catalog)}
            prepared=true
            if changes.isEmpty{status="No hay cambios necesarios."}
        }
    }
}

@MainActor
struct ArtistMaintenancePanel:View{
    @ObservedObject var model:AppModel
    let target:ArtistMaintenanceTarget
    @Environment(\.dismiss) private var dismiss
    @State private var choices:[JSONValue]=[]
    @State private var nextPage:Int?=0
    @State private var chosen:Data?
    @State private var source="user-upload"
    @State private var credit=""
    @State private var busy=false
    @State private var status=""
    var body:some View{
        VStack(alignment:.leading,spacing:13){
            HStack{Text(target.name).font(.title2.bold());Spacer();Button("Cerrar"){dismiss()}.keyboardShortcut(.cancelAction).disabled(busy)}
            HStack(alignment:.top){
                if let chosen,let image=NSImage(data:chosen){Image(nsImage:image).resizable().scaledToFit().frame(width:150,height:150).clipShape(RoundedRectangle(cornerRadius:14))}
                else{ArtistPortrait(model:model,name:target.name,fallback:nil,radius:14).frame(width:150)}
                VStack(alignment:.leading,spacing:9){
                    Button("Seleccionar archivo"){chooseFile()}.disabled(busy)
                    if let page=nextPage{Button(page==0 ? "Buscar fotografías":"Más fotografías"){load(page)}.disabled(busy)}
                    if !credit.isEmpty{Text(credit).font(.caption).foregroundStyle(.secondary)}
                }
                Spacer()
            }
            ScrollView{
                LazyVGrid(columns:[GridItem(.adaptive(minimum:145),spacing:12)],spacing:12){
                    ForEach(choices.indices,id:\.self){i in
                        let row=choices[i]
                        Button{
                            busy=true
                            Task{defer{busy=false};do{let result=try await model.artistChoiceImage(target.name,choice:row);chosen=result.0;source=result.1;credit=result.2;status="Foto seleccionada."}catch{status=error.localizedDescription}}
                        }label:{
                            VStack(spacing:6){
                                if let base64=row["data"].string,base64.count<=2_800_000,let data=Data(base64Encoded:base64),let image=NSImage(data:data){
                                    Image(nsImage:image).resizable().scaledToFill().frame(height:94).clipped()
                                }else{Image(systemName:"photo").font(.largeTitle).frame(height:94)}
                                Text(row["credit"].string ?? row["source"].string ?? "Fotografía").font(.caption).lineLimit(2)
                            }.frame(maxWidth:.infinity).padding(6).background(.secondary.opacity(0.06),in:RoundedRectangle(cornerRadius:10))
                        }.buttonStyle(.plain).disabled(busy)
                    }
                }
            }
            if busy{ProgressView().controlSize(.small)}
            if !status.isEmpty{Text(status).font(.caption).foregroundStyle(.secondary)}
            HStack{Spacer();Button("Guardar foto"){
                guard let data=chosen else{return};busy=true
                Task{defer{busy=false};do{try await model.publishArtistPhoto(target.name,data:data,source:source,credit:credit);dismiss()}catch{status=error.localizedDescription}}
            }.buttonStyle(.borderedProminent).disabled(chosen==nil || busy || model.isOffline)}
        }.padding(24).frame(width:650,height:585).interactiveDismissDisabled(busy)
    }
    private func load(_ page:Int){
        busy=true;Task{defer{busy=false};do{let data=try await model.artistChoices(target.name,page:page);choices+=(data["choices"].array ?? []).prefix(60);nextPage=data["nextPage"].number.flatMap{$0.isFinite && $0>Double(page) && $0<=100 ? Int($0):nil};status=data["warning"].string ?? "";if choices.isEmpty{status="No se encontraron fotografías."}}catch{status=error.localizedDescription}}
    }
    private func chooseFile(){
        let panel=NSOpenPanel();panel.allowedContentTypes=[.image];panel.allowsMultipleSelection=false;panel.canChooseDirectories=false
        guard panel.runModal() == .OK,let url=panel.url else{return}
        busy=true;Task{defer{busy=false};do{chosen=try await Task.detached(priority:.utility){try CatalogArtwork.prepare(url)}.value;source="user-upload";credit="";status="Foto seleccionada."}catch{status=error.localizedDescription}}
    }
}

@MainActor
struct OptimizeTrackPanel:View{
    @ObservedObject var model:AppModel
    let track:Track
    @Environment(\.dismiss) private var dismiss
    @State private var busy=false
    @State private var progress=0.0
    @State private var status=""
    var body:some View{
        VStack(alignment:.leading,spacing:14){
            Text("Optimizar original").font(.title2.bold())
            HStack{SongArt(model:model,track:track).frame(width:60);VStack(alignment:.leading){Text(track.title).font(.headline);Text(track.artistLabel).foregroundStyle(.secondary)}}
            Text("Se sustituirá la versión de R2 por un MP3 de 128 kbps. El Worker conserva el original hasta confirmar la nueva copia. Las descargas locales permanecen.")
            if busy{ProgressView(value:progress)}
            if !status.isEmpty{Text(status).font(.caption).foregroundStyle(.secondary)}
            HStack{Spacer();Button("Cancelar"){dismiss()}.disabled(busy);Button("Optimizar"){
                busy=true
                Task{defer{busy=false};do{try await model.optimizeCatalog(track){value in Task{@MainActor in progress=value}};dismiss()}catch{status=error.localizedDescription}}
            }.buttonStyle(.borderedProminent).disabled(busy || model.catalogMutation || model.isOffline || model.player.track?.id==track.id || track.duration*16000>=24*1024*1024)}
        }.padding(24).frame(width:480).interactiveDismissDisabled(busy)
    }
}
