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
            ForEach(layout.order,id:\.self) { key in
                HStack {
                    Toggle(HomeLayout.labels[key] ?? key,isOn:Binding(get:{ !layout.hidden.contains(key) },set:{ enabled in
                        if enabled { model.homeLayout.hidden.remove(key) } else { model.homeLayout.hidden.insert(key) }
                    }))
                    Spacer()
                    Button { model.homeLayout.move(key,by:-1) } label: { Image(systemName:"arrow.up") }
                        .disabled(key == layout.order.first).accessibilityLabel("Subir")
                    Button { model.homeLayout.move(key,by:1) } label: { Image(systemName:"arrow.down") }
                        .disabled(key == layout.order.last).accessibilityLabel("Bajar")
                }.padding(.vertical,4)
            }
            Button("Restablecer orden y visibilidad") { model.homeLayout = HomeLayout() }
        }.animation(reduceMotion ? nil : .easeInOut(duration:0.22),value:layout).onReceive(model.$homeLayout.removeDuplicates()){layout=$0}
    }
}
