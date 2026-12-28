import SwiftUI
import Combine
import NoiseCore

@MainActor
struct FlowLaunchCard:View{
    let model:AppModel
    let player:NativePlayer
    @State private var working=false
    @State private var appearanceRevision=0
    @State private var flow=false
    @State private var playing=false
    var body:some View{
        let _=appearanceRevision
        Button{model.startFlow()}label:{
            HStack(spacing:16){
                ZStack {
                    Circle().fill(model.color.opacity(0.16)).frame(width:64,height:64)
                    Circle().strokeBorder(model.color.opacity(0.28),lineWidth:1).frame(width:64,height:64)
                    PlayingNoiseMark(playing:flow && playing).foregroundStyle(model.color).frame(width:44,height:44)
                }
                VStack(alignment:.leading,spacing:5){
                    Text("Nøise Flow").font(.title2.bold())
                    Text(flow ? "Tu sesión está activa":"Una sesión basada en tus gustos y afinidad musical").font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength:4)
                if working{ProgressView().controlSize(.small)}
                else{Image(systemName:flow ? "arrow.clockwise":"play.circle.fill").font(.system(size:30)).foregroundStyle(model.color)}
            }.padding(18).background(LinearGradient(colors:[model.color.opacity(0.20),model.color.opacity(0.05)],startPoint:.leading,endPoint:.trailing),in:RoundedRectangle(cornerRadius:15))
        }.buttonStyle(NoiseCardSurface()).disabled(working)
        .onReceive(player.$flowMode.removeDuplicates()){flow=$0}
        .onReceive(player.$playing.removeDuplicates()){playing=$0}
        .onReceive(model.$recommendationWorking.removeDuplicates().receive(on:RunLoop.main)){working=$0}
        .onReceive(model.artworkChanges){_ in appearanceRevision+=1}
    }
}
@MainActor
struct AutoplaySettingsPanel:View{
    let model:AppModel
    @State private var prefs:AutoplayTuning
    init(model:AppModel){self.model=model;_prefs=State(initialValue:model.autoplayTuning)}
    var body:some View{
        VStack(alignment:.leading,spacing:10){
            Text("Reproducir a continuación").font(.headline)
            Toggle("Reproducción automática",isOn:Binding(get:{prefs.enabled},set:{value in var t=model.autoplayTuning;t.enabled=value;model.setAutoplayTuning(t)}))
            tuning("Similitud artística",key:\.artistSimilarity)
            tuning("Similitud de género",key:\.genreSimilarity)
            tuning("Continuidad",key:\.continuity)
            tuning("Variedad",key:\.variety)
            tuning("Descubrimiento",key:\.discovery)
            Button("Restablecer ajustes"){var t=AutoplayTuning();t.enabled=model.autoplayTuning.enabled;model.setAutoplayTuning(t)}.buttonStyle(.bordered)
        }.onReceive(model.$autoplayTuning.removeDuplicates().receive(on:RunLoop.main)){prefs=$0}
    }
    private func tuning(_ label:String,key:WritableKeyPath<AutoplayTuning,Double>)->some View{
        TuningSlider(label:label,value:prefs[keyPath:key]){value in
            var t=model.autoplayTuning;t[keyPath:key]=value;model.setAutoplayTuning(t)
        }
    }
}
private struct TuningSlider:View{
    var label:String,value:Double,commit:(Double)->Void
    @State private var draft:Double?=nil
    @State private var editing=false
    var body:some View{
        HStack{
            Text(label).frame(width:135,alignment:.leading)
            Slider(value:Binding(get:{draft ?? value},set:{if editing{draft=$0}else{commit($0)}}),in:0...100,step:1,onEditingChanged:{active in
                editing=active
                if !active,let draft{commit(draft);self.draft=nil}
            })
            Text("\(Int(draft ?? value)) %").monospacedDigit().foregroundStyle(.secondary).frame(width:48,alignment:.trailing)
        }.font(.callout)
    }
}
