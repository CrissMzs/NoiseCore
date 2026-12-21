import SwiftUI
import NoiseCore

@MainActor
struct NoiseDataPanel:View{
    @ObservedObject var model:AppModel
    let subject:NoiseDataSubject
    var compact=false
    @State private var open=false
    @State private var result:NoiseDataResult?
    @State private var busy=false
    @State private var status=""
    @State private var live=""
    @State private var answer=""
    @State private var selected:String?
    @State private var job:Task<Void,Never>?
    var body:some View{
        DisclosureGroup(isExpanded:$open){
            ScrollView{
                VStack(alignment:.leading,spacing:8){
                    if let result{
                        Text(result.text).font(.callout).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                        ForEach(result.questions,id:\.self){question in
                            Button{ask(question,previous:result)}label:{HStack{NoiseMark().frame(width:16,height:17);Text(question).multilineTextAlignment(.leading);Spacer()}}.buttonStyle(.bordered).disabled(busy || ((model.isOffline || !model.djCredentialReady) && model.cachedNoiseAnswer(subject,question:question,previous:result)==nil))
                        }
                    }
                    if let selected{
                        VStack(alignment:.leading,spacing:4){Text(selected).font(.caption.bold());Text(answer.isEmpty ? (busy ? "Preparando respuesta…":"Sin respuesta"):answer).font(.callout).textSelection(.enabled)}
                            .padding(9).background(.secondary.opacity(0.10),in:RoundedRectangle(cornerRadius:9))
                    }
                    if busy && selected==nil{
                        if subject.kind != .song,!live.isEmpty{Text(live).font(.callout).foregroundStyle(.secondary)}
                        else{ForEach(0..<3,id:\.self){i in RoundedRectangle(cornerRadius:3).fill(.secondary.opacity(0.17)).frame(height:11).padding(.trailing,CGFloat(i)*22)}}
                        ProgressView().controlSize(.small)
                    }
                    if !status.isEmpty{Text(status).font(.caption).foregroundStyle(.secondary)}
                    HStack{
                        if result==nil || !busy{Button(result==nil ? "Generar descripción":"Actualizar"){generate()}.buttonStyle(.bordered).disabled(busy || !model.djCredentialReady || model.isOffline)}
                        if busy{Button("Cancelar"){job?.cancel();busy=false;job=nil}.buttonStyle(.bordered)}
                        Spacer()
                        if !model.djCredentialReady{Button("Configurar IA"){model.settings=true}.buttonStyle(.link)}
                        else if let result{Text(result.provider.label).font(.caption2).foregroundStyle(.secondary)}
                    }
                }.padding(.vertical,7)
            }.frame(maxHeight:compact ? 155:300)
        }label:{
            HStack{NoiseMark().frame(width:22,height:20).foregroundStyle(model.color);Text(subject.kind.title).font(.headline)}
        }.padding(9).background(.secondary.opacity(0.07),in:RoundedRectangle(cornerRadius:10))
            .task(id:subject.key+"|"+(model.account?.id ?? "local")){
                job?.cancel();busy=false;live="";status="";answer="";selected=nil;open=false
                result=model.cachedNoiseData(subject)
            }.onDisappear{job?.cancel()}
            .onChange(of:open){_,opened in if !opened{job?.cancel();job=nil;busy=false}}
    }
    private func generate(){
        job?.cancel();selected=nil;answer="";status="";live="";busy=true
        job=Task{do{
            let value=try await model.requestNoiseData(subject,onText:{text in await MainActor.run{live=text}})
            guard !Task.isCancelled else{return};result=value
        }catch is CancellationError{}catch{if !Task.isCancelled{status=error.localizedDescription}}
            if !Task.isCancelled{busy=false;job=nil}
        }
    }
    private func ask(_ question:String,previous:NoiseDataResult){
        guard previous.questions.contains(question)else{return}
        job?.cancel();selected=question;answer="";status="";busy=true
        if let cached=model.cachedNoiseAnswer(subject,question:question,previous:previous){answer=cached.text;busy=false;job=nil;return}
        job=Task{do{
            let value=try await model.requestNoiseData(subject,question:question,previous:previous,onText:{text in await MainActor.run{answer=text}})
            guard !Task.isCancelled else{return};answer=value.text
        }catch is CancellationError{}catch{if !Task.isCancelled{status=error.localizedDescription}}
            if !Task.isCancelled{busy=false;job=nil}
        }
    }
}
