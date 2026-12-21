import SwiftUI
import NoiseCore

@MainActor
struct AdminDNAView: View {
    @ObservedObject var model:AppModel
    let users:[ManagedUser]
    @State private var query = ""
    @State private var selected = ""
    @State private var report:DNAReport?
    @State private var status = ""
    @State private var expanded = false
    private var filtered:[ManagedUser] {
        users.filter { $0.id == selected || query.isEmpty || ($0.name+" "+$0.email).localizedStandardContains(query) }
    }
    var body:some View {
        DisclosureGroup("ADN · Aprendizaje musical",isExpanded:$expanded) {
            VStack(alignment:.leading,spacing:12) {
                TextField("Buscar por nombre o correo",text:$query).textFieldStyle(.roundedBorder)
                Picker("Perfil",selection:$selected) {
                    Text("Selecciona un usuario").tag("")
                    ForEach(filtered) { person in Text(person.name+" · "+person.email).tag(person.id) }
                }
                if !status.isEmpty { Text(status).foregroundStyle(.secondary) }
                if let report {
                    Text("Señales observadas").font(.title3.bold())
                    if let date = report.updated { Text(date).font(.caption) }
                    ForEach(DNAReport.rules.indices,id:\.self) { i in
                        let rule = DNAReport.rules[i]
                        LabeledContent(rule.1+" ("+format(rule.2)+")",value:String(Int(report.counts[rule.0] ?? 0)))
                    }
                    Text("El peso de cada escucha se reduce a la mitad cada 90 días. Una favorita aporta cinco puntos mientras siga marcada.").foregroundStyle(.secondary)
                    ranks("Artistas",report.artists)
                    ranks("Géneros",report.genres)
                    Text("Decisiones · \(report.tracks.count) de \(report.total)").font(.headline)
                    LazyVStack(alignment:.leading,spacing:10) {
                        ForEach(report.tracks) { row in decision(row) }
                    }
                }
            }.padding(.vertical,12)
        }
        .task(id:expanded ? selected : "") {
            report = nil
            status = ""
            guard expanded, users.contains(where:{$0.id == selected}) else { return }
            status = "Consultando señales…"
            do {
                let data = try await model.adminDNA(selected)
                try Task.checkCancellation()
                report = data
                status = ""
            } catch { if !Task.isCancelled { status = error.localizedDescription } }
        }
        .onChange(of:users.map(\.id)) { _,ids in
            if !ids.contains(selected) { selected = ""; report = nil }
        }
    }
    private func format(_ n:Double) -> String { String(format:"%+.2f",n) }
    private func ranks(_ title:String,_ values:[String:Double]) -> some View {
        DisclosureGroup(title) {
            let entries = values.sorted { $0.value > $1.value }.prefix(15)
            if entries.isEmpty { Text("Sin evidencia todavía.") }
            ForEach(Array(entries),id:\.key) { pair in LabeledContent(pair.key,value:format(pair.value)) }
        }
    }
    private func decision(_ row:DNAReport.Decision) -> some View {
        let score = row.score
        let signals = DNAReport.rules.compactMap { key,label,_ in row.counts[key].map { label+" × "+String($0) } }
        return DisclosureGroup {
            VStack(alignment:.leading,spacing:6) {
                Text(signals.joined(separator:" · "))
                Text("Evidencia \(format(row.evidence)) · Canción \(format(score.song)) · Artistas \(format(score.artist)) · Géneros \(format(score.genre))")
                Text("Flow \(format(score.total*1.4)) · DJ \(format(score.total*0.85)) · A continuación \(format(score.total*0.18))")
                Text(score.total < 0 ? "Reduce la prioridad sin excluir la canción." : score.total > 0 ? "Favorece canciones compatibles." : "Sin efecto neto.")
            }.font(.callout).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading)
        } label: {
            LabeledContent(row.title+" · "+row.artist,value:format(score.total))
        }
    }
}
