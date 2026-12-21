import SwiftUI
import NoiseCore

@MainActor
struct HomeSettings: View {
    @ObservedObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        DisclosureGroup("Inicio personalizado") {
            ForEach(model.homeLayout.order,id:\.self) { key in
                HStack {
                    Toggle(HomeLayout.labels[key] ?? key,isOn:Binding(get:{ !model.homeLayout.hidden.contains(key) },set:{ enabled in
                        if enabled { model.homeLayout.hidden.remove(key) } else { model.homeLayout.hidden.insert(key) }
                    }))
                    Spacer()
                    Button { model.homeLayout.move(key,by:-1) } label: { Image(systemName:"arrow.up") }
                        .disabled(key == model.homeLayout.order.first).accessibilityLabel("Subir")
                    Button { model.homeLayout.move(key,by:1) } label: { Image(systemName:"arrow.down") }
                        .disabled(key == model.homeLayout.order.last).accessibilityLabel("Bajar")
                }.padding(.vertical,4)
            }
            Button("Restablecer orden y visibilidad") { model.homeLayout = HomeLayout() }
        }.animation(reduceMotion ? nil : .easeInOut(duration:0.22),value:model.homeLayout)
    }
}
