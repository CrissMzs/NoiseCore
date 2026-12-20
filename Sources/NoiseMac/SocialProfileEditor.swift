import SwiftUI
import AppKit
import UniformTypeIdentifiers
import NoiseCore

@MainActor
struct SocialProfileEditor:View{
    @ObservedObject var model:AppModel
    let person:SocialPerson
    @Environment(\.dismiss) private var dismiss
    @State private var name:String
    @State private var avatar:String?
    @State private var status:String?
    @State private var preparing=false
    @State private var saving=false
    @State private var revision=UUID()
    @State private var photoTask:Task<Void,Never>?
    init(model:AppModel,person:SocialPerson){
        self.model=model;self.person=person
        _name=State(initialValue:person.name);_avatar=State(initialValue:person.avatar.flatMap{PersonalCover.valid($0) ? $0:nil})
    }
    var body:some View{
        VStack(alignment:.leading,spacing:17){
            Text("Editar perfil").font(.title2.bold())
            HStack(spacing:20){
                ShareAvatar(model:model,name:name,reference:avatar,size:92)
                VStack(alignment:.leading,spacing:10){
                    Button{choose()}label:{Label("Cambiar foto",systemImage:"photo")}
                    Button(role:.destructive){
                        revision=UUID();photoTask?.cancel();preparing=false;avatar=nil;status="Foto eliminada al guardar."
                    }label:{Label("Quitar foto",systemImage:"trash")}
                        .disabled(avatar==nil && !preparing)
                }
            }
            Text("Nombre").font(.headline)
            TextField("Nombre",text:$name).textFieldStyle(.roundedBorder)
                .onChange(of:name){_,value in if value.utf16.count>60{name=String(value.prefix(60));while name.utf16.count>60{name.removeLast()}}}
            if let status{Text(status).font(.caption).foregroundStyle(.secondary)}
            if preparing || saving{ProgressView().controlSize(.small)}
            HStack{
                Button("Cancelar"){dismiss()}.keyboardShortcut(.cancelAction).disabled(saving)
                Spacer()
                Button("Guardar cambios"){
                    saving=true;status="Guardando…"
                    Task{
                        defer{saving=false}
                        do{try await model.saveSocialProfile(name:name,avatar:avatar,expectedUID:person.id);dismiss()}
                        catch{status=error.localizedDescription}
                    }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(preparing || saving || model.socialBusy || name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || model.offlinePrefs.offlineOnly)
            }
        }.padding(22).frame(width:380)
            .interactiveDismissDisabled(saving).onDisappear{revision=UUID();photoTask?.cancel()}
            .disabled(saving)
    }
    private func choose(){
        let panel=NSOpenPanel();panel.allowedContentTypes=[.image];panel.allowsMultipleSelection=false;panel.canChooseDirectories=false;panel.message="Selecciona una imagen de hasta 12 MB."
        guard panel.runModal() == .OK,let url=panel.url else{return}
        photoTask?.cancel();revision=UUID();let epoch=revision;preparing=true;status="Preparando imagen…"
        photoTask=Task{
            let work=Task.detached(priority:.userInitiated){try PersonalCover.prepare(url)}
            defer{if revision==epoch{preparing=false}}
            do{
                let data=try await withTaskCancellationHandler(operation:{try await work.value},onCancel:{work.cancel()})
                guard revision==epoch,!Task.isCancelled,model.account?.id==person.id,let inline=PersonalCover.inline(data)else{return}
                avatar=inline;status="Foto lista para guardar."
            }catch{if revision==epoch,!Task.isCancelled{status="No se pudo preparar la foto."}}
        }
    }
}
