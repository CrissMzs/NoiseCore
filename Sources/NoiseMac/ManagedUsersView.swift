import SwiftUI
import NoiseCore
@MainActor
struct ManagedUsersView:View{
    @ObservedObject var model:AppModel
    @State private var rows:[ManagedUser]=[]
    @State private var next:Int?
    @State private var busy=false
    @State private var status=""
    @State private var name=""
    @State private var email=""
    @State private var password=""
    @State private var passwordUser:ManagedUser?
    @State private var newPassword=""
    @State private var confirmation:ManagedUserAction?
    @State private var confirmationText=""
    var body:some View{
        VStack(alignment:.leading,spacing:16){
            HStack{
                Text("Usuarios colaboradores").font(.largeTitle.bold())
                Spacer()
                if busy{ProgressView().controlSize(.small)}
                Button{Task{await load()}}label:{Label("Actualizar",systemImage:"arrow.clockwise")}.disabled(busy)
            }
            if model.approvals?.admin == true, let uid = model.account?.id, uid.lowercased() == model.config?.ownerId, !model.isOffline {
                AdminDNAView(model:model,users:rows).id(uid)
            }
            if model.approvals?.allows(.addUsers)==true{
                DisclosureGroup("Añadir usuario"){
                    VStack(alignment:.leading){
                        TextField("Nombre",text:$name)
                        TextField("Correo",text:$email)
                        SecureField("Contraseña inicial (12–72 bytes)",text:$password)
                        Button("Crear usuario"){
                            let action=ManagedUserAction.create(name:name,email:email,password:password)
                            password="";perform(action)
                        }.buttonStyle(.borderedProminent).disabled(busy || name.isEmpty || !email.contains("@") || !ManagedUserAction.validPassword(password))
                    }.textFieldStyle(.roundedBorder).padding(6)
                }
            }
            if !status.isEmpty{Text(status).font(.callout).foregroundStyle(.secondary)}
            if let directory=model.approvals,let me=model.account?.id{
                ForEach(rows){user in
                    VStack(alignment:.leading,spacing:10){
                        HStack{
                            Image(systemName:user.admin || user.role=="moderator" ? "shield":"person.crop.circle").font(.title2).foregroundStyle(model.color)
                            VStack(alignment:.leading){Text(user.name).font(.headline);Text(user.email).font(.caption).foregroundStyle(.secondary);Text((user.admin ? "Administrador":user.role=="moderator" ? "Moderador":"Colaborador")+" · "+(user.active ? "Activo":"Suspendido")).font(.caption2)}
                            Spacer()
                            if user.editable(by:directory,me:me){
                                Menu("Gestionar"){
                                    Button(user.active ? "Suspender":"Reactivar"){ask(user.active ? .suspend(user):.activate(user),user.active ? "¿Suspender el acceso de "+user.name+"?":"¿Reactivar a "+user.name+"?")}
                                    Button("Cambiar contraseña"){passwordUser=user;newPassword=""}
                                    if user.role=="moderator"{Button("Retirar rol de moderador"){ask(.permissions(user,moderator:false,[]),"¿Retirar el rol y todos sus permisos?")}}
                                    else{Button("Hacer moderador"){ask(.permissions(user,moderator:true,[.approve]),"¿Conceder permiso de aprobación?")}}
                                }
                            }
                            if user.deletable(by:directory,me:me){
                                Button("Eliminar",role:.destructive){ask(.delete(user),"¿Eliminar permanentemente la cuenta de "+user.name+"? Sus canciones publicadas no se eliminarán de R2.")}
                            }
                        }
                        if user.role=="moderator",user.editable(by:directory,me:me){
                            ModeratorPermissionEditor(user:user,busy:busy){permissions in perform(.permissions(user,moderator:true,permissions))}
                                .id(user.id+user.permissions.map(\.rawValue).sorted().joined())
                        }
                    }.padding(12).background(.quaternary.opacity(0.3),in:RoundedRectangle(cornerRadius:12)).disabled(busy)
                }
            }
            if let next{Button("Mostrar más"){Task{await load(page:next)}}.disabled(busy)}
        }.frame(maxWidth:.infinity,alignment:.leading)
        .task(id:model.account?.id){await load()}
        .confirmationDialog(confirmationText,isPresented:Binding(get:{confirmation != nil},set:{if !$0{confirmation=nil}}),titleVisibility:.visible){
            Button("Confirmar",role:.destructive){if let action=confirmation{perform(action)};confirmation=nil}
            Button("Cancelar",role:.cancel){confirmation=nil}
        }
        .sheet(item:$passwordUser){user in
            VStack(alignment:.leading,spacing:15){
                Text("Cambiar contraseña").font(.title2.bold());Text(user.name)
                SecureField("Nueva contraseña",text:$newPassword).textFieldStyle(.roundedBorder)
                HStack{
                    Button("Cancelar"){newPassword="";passwordUser=nil}
                    Spacer()
                    Button("Guardar"){let action=ManagedUserAction.password(user,newPassword);newPassword="";passwordUser=nil;perform(action)}.buttonStyle(.borderedProminent).disabled(!ManagedUserAction.validPassword(newPassword))
                }
            }.padding(24).frame(width:380)
        }
    }
    private func ask(_ action:ManagedUserAction,_ title:String){confirmationText=title;confirmation=action}
    private func load(page:Int=1)async{
        guard !busy else{return}
        busy=true;defer{busy=false}
        do{
            let result=try await model.loadManagedUsers(page:page)
            guard !Task.isCancelled else{return}
            if page==1{rows=[]}
            for user in result.users{rows.removeAll{$0.id==user.id};rows.append(user)}
            next=result.nextPage;status=""
        }catch{status=error.localizedDescription}
    }
    private func perform(_ action:ManagedUserAction){
        guard !busy else{return}
        busy=true;status=""
        Task{do{try await model.changeUser(action);name="";email="";busy=false;await load();if status.isEmpty{status="Cambios guardados."}}catch{status=error.localizedDescription;busy=false}}
    }
}
@MainActor
private struct ModeratorPermissionEditor:View{
    let user:ManagedUser,busy:Bool,save:(Set<ModerationPermission>)->Void
    @State private var permissions:Set<ModerationPermission>=[]
    var body:some View{
        DisclosureGroup("Permisos del moderador"){
            VStack(alignment:.leading){
                ForEach(ModerationPermission.allCases,id:\.rawValue){permission in
                    Toggle(permission.label,isOn:Binding(get:{permissions.contains(permission)},set:{if $0{permissions.insert(permission)}else{permissions.remove(permission)}}))
                }
                Button("Guardar permisos"){save(permissions)}.disabled(busy || permissions==user.permissions)
            }.padding(6)
        }.onAppear{permissions=user.permissions}
    }
}
