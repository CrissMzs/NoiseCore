import SwiftUI
import NoiseCore
private struct ApprovalGroup:Identifiable{let id:String;let rows:[ApprovalItem]}
@MainActor
struct ApprovalView:View{
    @ObservedObject var model:AppModel
    @State private var reject:ApprovalItem?
    @State private var approveGroup:[ApprovalItem]=[]
    var body:some View{
        VStack(alignment:.leading,spacing:16){
            HStack{
                Text(model.approvals?.allows(.approve)==true ? "Aprobaciones":"Mis solicitudes").font(.largeTitle.bold())
                Spacer()
                if let dir=model.approvals,dir.allows(.addUsers) || dir.allows(.deleteUsers){
                    Button{model.navigate(.users)}label:{Label("Usuarios",systemImage:"person.2")}
                }
                if model.approvalBusy{ProgressView().controlSize(.small)}
                Button{model.refreshApprovals()}label:{Label("Actualizar",systemImage:"arrow.clockwise")}.disabled(model.approvalBusy || model.offlinePrefs.offlineOnly)
            }
            if model.offlinePrefs.offlineOnly{Text("Conéctate para consultar y revisar solicitudes.").foregroundStyle(.secondary)}
            if !model.approvalStatus.isEmpty{Text(model.approvalStatus).font(.callout).foregroundStyle(.secondary)}
            if let directory=model.approvals{
                ForEach(directory.groups.compactMap{ rows in rows.first.map{ ApprovalGroup(id:$0.group,rows:rows) } }){entry in
                    let group=entry.rows
                    if let first=group.first{
                        let eligible=group.filter{$0.allows(.approve)}
                        VStack(alignment:.leading,spacing:12){
                            HStack{
                                Image(systemName:"square.stack").font(.title2).foregroundStyle(model.color).frame(width:52,height:52).background(model.color.opacity(0.12),in:RoundedRectangle(cornerRadius:10))
                                VStack(alignment:.leading){Text(first.album.isEmpty ? "Sin álbum":first.album).font(.headline);Text(first.albumArtist+" · \(group.count) canciones").foregroundStyle(.secondary)}
                                Spacer()
                                if directory.permits(.approve),!eligible.isEmpty{
                                    Button("Aprobar álbum (\(eligible.count))"){approveGroup=eligible}.buttonStyle(.borderedProminent).disabled(model.approvalBusy || model.offlinePrefs.offlineOnly)
                                }
                            }
                            DisclosureGroup("Ver canciones · \(group.count)"){
                                ForEach(group){item in
                                    Divider()
                                    HStack{
                                        VStack(alignment:.leading,spacing:3){
                                            Text(item.title).font(.callout.bold());Text(item.artist).font(.caption).foregroundStyle(.secondary)
                                            if directory.allows(.approve){Text("Usuario: "+item.uploader).font(.caption2).foregroundStyle(.secondary)}
                                        }
                                        Spacer()
                                        if directory.permits(.approve),item.allows(.approve){Button(item.locked == .approve ? "Completar aprobación":"Aprobar"){model.review([item],decision:.approve)}}
                                        if directory.permits(.reject),item.allows(.reject){Button(item.locked == .reject ? "Completar rechazo":"Rechazar",role:.destructive){reject=item}}
                                    }.disabled(model.approvalBusy || model.offlinePrefs.offlineOnly).padding(.vertical,4)
                                }
                            }
                        }.padding(14).background(.quaternary.opacity(0.3),in:RoundedRectangle(cornerRadius:13))
                    }
                }
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
        .task(id:model.account?.id){model.refreshApprovals()}
        .confirmationDialog("¿Aprobar el álbum?",isPresented:Binding(get:{!approveGroup.isEmpty},set:{if !$0{approveGroup=[]}}),titleVisibility:.visible){
            Button("Publicar \(approveGroup.count) canciones"){let selected=approveGroup;approveGroup=[];model.review(selected,decision:.approve)}
            Button("Cancelar",role:.cancel){approveGroup=[]}
        }message:{Text("Se publicarán las canciones elegibles del álbum en Nøise.")}
        .confirmationDialog("¿Rechazar la canción?",isPresented:Binding(get:{reject != nil},set:{if !$0{reject=nil}}),titleVisibility:.visible){
            Button("Rechazar y eliminar audio de R2",role:.destructive){if let item=reject{model.review([item],decision:.reject)};reject=nil}
            Button("Cancelar",role:.cancel){reject=nil}
        }message:{Text("El audio de esta solicitud se eliminará de R2.")}
    }
}
