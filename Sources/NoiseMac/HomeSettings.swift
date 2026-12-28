import SwiftUI
import Combine
import NoiseCore

@MainActor
struct HomeSettings: View {
    let model:AppModel
    @State private var layout=HomeLayout()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        DisclosureGroup("Inicio personalizado") {
            ForEach(layout.macOrder,id:\.self) { key in
                HStack {
                    Toggle(key == "discovery" ? "Nøise Flow":HomeLayout.labels[key] ?? key,isOn:Binding(get:{ !layout.hidden.contains(key) },set:{ enabled in
                        if enabled { model.homeLayout.hidden.remove(key) } else { model.homeLayout.hidden.insert(key) }
                    }))
                    Spacer()
                    Button { move(key,by:-1) } label: { Image(systemName:"arrow.up") }
                        .disabled(key == layout.macOrder.first).accessibilityLabel("Subir")
                    Button { move(key,by:1) } label: { Image(systemName:"arrow.down") }
                        .disabled(key == layout.macOrder.last).accessibilityLabel("Bajar")
                }.padding(.vertical,4)
            }
            Button("Restablecer orden y visibilidad") { model.homeLayout = HomeLayout() }
        }.animation(reduceMotion ? nil : .easeInOut(duration:0.22),value:layout).onReceive(model.$homeLayout.removeDuplicates()){layout=$0}
    }
    // Reorder only Mac-visible entries while retaining legacy shared layout data.
    private func move(_ key:String,by delta:Int){
        let order=layout.macOrder
        guard let index=order.firstIndex(of:key),order.indices.contains(index+delta),
              let from=layout.order.firstIndex(of:key),let to=layout.order.firstIndex(of:order[index+delta]) else{return}
        model.homeLayout.move(key,by:to-from)
    }
}
extension HomeLayout{
    var macOrder:[String]{order.filter{$0 != "moments"}}
    var macVisible:[String]{visible.filter{$0 != "moments"}}
}
