import SwiftUI
import NoiseCore

@MainActor
struct CloudStoragePanel:View{
    @ObservedObject var model:AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var bucket:BucketUsage?
    @State private var database:DatabaseUsage?
    @State private var bucketError=""
    @State private var databaseError=""
    @State private var tab=0
    @State private var showClear=false
    @State private var bySongs=false
    @State private var increase=10.0
    @State private var operationsA=0.0
    @State private var operationsB=0.0
    @State private var r2Revision=0
    @State private var dbRevision=0
    @State private var r2Busy=false
    @State private var dbBusy=false
    @State private var measuredAt:Date?
    private var count:Int{Set(model.catalog.filter{!$0.isLocal}.map(\.id)).count}
    var body:some View{
        VStack(alignment:.leading,spacing:15){
            HStack{
                Text("Almacenamiento").font(.title2.bold());Spacer()
                Button("Cerrar"){dismiss()}.keyboardShortcut(.cancelAction)
            }
            Picker("Almacenamiento",selection:$tab){Text("Resumen").tag(0);Text("Simulador").tag(1)}.pickerStyle(.segmented).labelsHidden()
            ScrollView{
                VStack(alignment:.leading,spacing:18){
                    if model.isOffline{Label("Sin conexión",systemImage:"wifi.slash").foregroundStyle(.secondary)}
                    if tab==0{
                        bucketPanel
                        databasePanel
                        StorageUsageView(model:model).padding(16).background(.secondary.opacity(0.07),in:RoundedRectangle(cornerRadius:16))
                        Button("Limpiar R2…",role:.destructive){showClear=true}.disabled(model.isOffline || model.catalogMutation)
                    }else{simulator}
                }
            }
        }.padding(24).frame(width:690,height:660)
            .sheet(isPresented:$showClear){ClearBucketPanel(model:model)}
            .task(id:r2Revision){if r2Revision>0{await refreshBucket()}}
            .task(id:dbRevision){if dbRevision>0{await refreshDB()}}
            .onChange(of:model.account?.id){_,_ in bucket=nil;database=nil;dismiss()}
    }
    private func bytes(_ value:Int64)->String{ByteCountFormatter.string(fromByteCount:value,countStyle:.file)}
    private func amount(_ value:Double)->String{value.formatted(.number.precision(.fractionLength(0)))}
    private func pair(_ label:String,_ value:String)->some View{
        HStack{Text(LocalizedStringKey(label)).foregroundStyle(.secondary);Spacer();Text(value).monospacedDigit().fontWeight(.medium)}
    }
    private func meter(_ used:Double,_ limit:Double)->some View{
        ProgressView(value:min(1,max(0,used/limit))).tint(used>=limit ? .red:used>=limit*0.75 ? .orange:model.color)
    }
    private var refreshR2:some View{
        Button{r2Revision+=1}label:{Label("Actualizar R2",systemImage:"arrow.clockwise")}.disabled(r2Busy || model.isOffline)
    }
    private var bucketPanel:some View{
        VStack(alignment:.leading,spacing:11){
            HStack{Text("Cloudflare R2").font(.headline);Spacer();refreshR2}
            if let bucket{
                Text(bytes(bucket.bytes)).font(.system(size:30,weight:.bold)).monospacedDigit()
                meter(Double(bucket.standardBytes),Double(BucketUsage.standardReference))
                pair("Referencia Standard",bytes(bucket.standardBytes)+" / 10 GB")
                pair("Objetos",amount(Double(bucket.objects)))
                ForEach(BucketUsage.groups.indices,id:\.self){i in
                    pair(["Música","Portadas","Fotos de artistas","Pendientes","Otros archivos"][i],bytes(bucket.totals[BucketUsage.groups[i]] ?? 0))
                }
                if let measuredAt{Text(measuredAt,style:.time).font(.caption).foregroundStyle(.secondary)}
            }
            if r2Busy{ProgressView("Consultando R2…").controlSize(.small)}
            else if !bucketError.isEmpty{Text(bucketError).font(.caption).foregroundStyle(.secondary)}
            Text("Tamaño del bucket, no consumo facturado. La consulta solo se ejecuta al solicitarla.").font(.caption).foregroundStyle(.secondary)
        }.padding(16).background(.secondary.opacity(0.07),in:RoundedRectangle(cornerRadius:16))
    }
    private var databasePanel:some View{
        VStack(alignment:.leading,spacing:11){
            HStack{
                Text("Supabase · PostgreSQL").font(.headline);Spacer()
                Button{dbRevision+=1}label:{Label("Actualizar",systemImage:"arrow.clockwise")}.disabled(dbBusy || model.isOffline)
            }
            if let database{
                Text(bytes(database.bytes)).font(.system(size:30,weight:.bold)).monospacedDigit()
                meter(Double(database.bytes),Double(DatabaseUsage.reference))
                pair("Referencia por proyecto",bytes(database.bytes)+" / 500 MB")
                pair("Usuarios registrados",amount(Double(database.users)))
                pair("Último inicio de sesión en 30 días",amount(Double(database.activeUsers)))
                pair("Bibliotecas",amount(Double(database.libraries)))
                pair("Conexiones","\(database.connections) / \(database.maxConnections)")
                DisclosureGroup("Desglose por tabla"){
                    ForEach(database.tables){table in
                        HStack{VStack(alignment:.leading){Text(table.name);Text("\(table.rows) filas · \(table.deadRows) obsoletas").font(.caption).foregroundStyle(.secondary)};Spacer();Text(bytes(table.bytes)).monospacedDigit()}.padding(.vertical,4)
                    }
                }
            }
            if dbBusy{ProgressView("Consultando Supabase…").controlSize(.small)}
            else if !databaseError.isEmpty{Text(databaseError).font(.caption).foregroundStyle(.secondary)}
        }.padding(16).background(.secondary.opacity(0.07),in:RoundedRectangle(cornerRadius:16))
    }
    private var simulator:some View{
        VStack(alignment:.leading,spacing:14){
            HStack{Text("Simulador R2").font(.title2.bold());Spacer();refreshR2}
            if let bucket{
                pair("Biblioteca actual","\(count) canciones")
                if let avg=bucket.average(songCount:count),avg<Double(Int64.max){pair("Promedio por canción",bytes(Int64(avg)))}
                Picker("Simular crecimiento",selection:$bySongs){Text("Agregar GB").tag(false);Text("Agregar canciones").tag(true)}.pickerStyle(.segmented)
                TextField(bySongs ? "Canciones adicionales":"GB adicionales",value:$increase,format:.number).textFieldStyle(.roundedBorder)
                TextField("Operaciones clase A",value:$operationsA,format:.number).textFieldStyle(.roundedBorder)
                TextField("Operaciones clase B",value:$operationsB,format:.number).textFieldStyle(.roundedBorder)
                if let result=BucketProjection(usage:bucket,songCount:count,bySongs:bySongs,increase:increase,operationsA:operationsA,operationsB:operationsB){
                    Divider()
                    pair("Almacenamiento Standard previsto",(result.totalBytes/1e9).formatted(.number.precision(.fractionLength(2)))+" GB")
                    meter(result.totalBytes,Double(BucketUsage.standardReference))
                    pair("GB-mes facturables",amount(result.billableGB))
                    if let added=result.addedSongs{pair("Canciones adicionales",amount(added))}
                    let costs=result.referenceCost.formatted(.currency(code:"USD"))+" / "+result.futureReferenceCost.formatted(.currency(code:"USD"))
                    pair("Referencia PWA / referencia 2027",costs)
                    Text("Estimación mensual con los parámetros de la PWA 4.2.12, no una cotización ni tarifas comprobadas en tiempo real. No incluye impuestos, otros buckets ni servicios.").font(.caption).foregroundStyle(.secondary)
                }else{Text("Revisa las cantidades o utiliza la simulación por GB.").foregroundStyle(.secondary)}
            }else{Text(r2Busy ? "Consultando R2…":"Actualiza R2 para obtener una base de cálculo.").foregroundStyle(.secondary)}
            if !bucketError.isEmpty{Text(bucketError).font(.caption).foregroundStyle(.secondary)}
        }.padding(16).background(.secondary.opacity(0.07),in:RoundedRectangle(cornerRadius:16))
    }
    private func refreshBucket()async{
        r2Busy=true;bucketError="";defer{r2Busy=false}
        do{let value=try await model.bucketUsage();guard !Task.isCancelled else{return};bucket=value;measuredAt=Date()}
        catch{if !Task.isCancelled{bucketError=error.localizedDescription}}
    }
    private func refreshDB()async{
        dbBusy=true;databaseError="";defer{dbBusy=false}
        do{let value=try await model.databaseUsage();guard !Task.isCancelled else{return};database=value}
        catch{if !Task.isCancelled{databaseError=error.localizedDescription}}
    }
}

@MainActor
private struct ClearBucketPanel:View{
    @ObservedObject var model:AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var stage=1
    @State private var confirmation=""
    @State private var busy=false
    @State private var removed=0
    @State private var status=""
    var body:some View{
        VStack(alignment:.leading,spacing:15){
            Text("Limpiar R2 · \(stage) de 3").font(.title2.bold())
            Image(systemName:"exclamationmark.triangle.fill").font(.system(size:34)).foregroundStyle(.red)
            if stage==1{Text("Esta operación elimina definitivamente todos los objetos del bucket de Nøise. Afectará a todas las cuentas que usan esta biblioteca.")}
            if stage==2{Text("No hay recuperación automática. Supabase y las copias locales terminadas no se borrarán, pero las canciones no podrán descargarse otra vez desde R2.")}
            if stage==3{Text("Escribe LIMPIAR R2 exactamente para autorizar el borrado.").font(.headline);TextField("Confirmación",text:$confirmation).textFieldStyle(.roundedBorder).disabled(busy)}
            if busy{ProgressView();Text("\(removed) objetos eliminados").monospacedDigit()}
            if !status.isEmpty{Text(status).font(.caption).foregroundStyle(.secondary)}
            HStack{
                Spacer();Button("Cancelar"){dismiss()}.disabled(busy).keyboardShortcut(.cancelAction)
                if stage<3{Button("Continuar"){stage+=1}}
                else{Button("Eliminar definitivamente",role:.destructive){
                    busy=true;status=""
                    Task{defer{busy=false}
                        do{try await model.clearRemoteCatalog(confirmation:confirmation){count in await MainActor.run{removed=count}};dismiss()}
                        catch{status="La limpieza no se confirmó por completo. "+error.localizedDescription;confirmation=""}
                    }
                }.disabled(confirmation != "LIMPIAR R2" || busy || model.isOffline || model.catalogMutation)}
            }
        }.padding(25).frame(width:485).interactiveDismissDisabled(busy)
    }
}
