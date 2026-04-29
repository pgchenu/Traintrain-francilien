import SwiftUI
import SwiftData

struct SelectSegmentView: View {
    let line: Line
    let onSubscribe: (Stop, Stop, String?) -> Void

    @State private var fromStop: Stop? = nil
    @State private var toStop: Stop? = nil
    @State private var isResolvingRoute = false

    var body: some View {
        Form {
            // En-tête : badge de la ligne
            Section {
                HStack {
                    Spacer()
                    VStack(spacing: 8) {
                        Text(line.shortName)
                            .font(.largeTitle)
                            .fontWeight(.bold)
                            .foregroundStyle(Color(hex: line.textColorHex))
                            .frame(width: 80, height: 80)
                            .background(Color(hex: line.colorHex))
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                        Text(line.name)
                            .font(.headline)
                        Text(line.operatorName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .listRowBackground(Color.clear)
            }

            Section("Gare de départ") {
                NavigationLink {
                    StopPickerView(line: line, selectedStop: $fromStop, title: "Gare de départ")
                } label: {
                    Text(fromStop?.name ?? "Choisir une gare")
                        .foregroundStyle(fromStop == nil ? .secondary : .primary)
                }
                .accessibilityLabel("Gare de départ : \(fromStop?.name ?? "non sélectionnée")")
                .accessibilityHint("Choisir la gare de départ")
            }

            Section("Gare d'arrivée") {
                NavigationLink {
                    StopPickerView(line: line, selectedStop: $toStop, title: "Gare d'arrivée")
                } label: {
                    Text(toStop?.name ?? "Choisir une gare")
                        .foregroundStyle(toStop == nil ? .secondary : .primary)
                }
                .accessibilityLabel("Gare d'arrivée : \(toStop?.name ?? "non sélectionnée")")
                .accessibilityHint("Choisir la gare d'arrivée")
            }

            Section {
                Button {
                    guard let from = fromStop, let to = toStop else { return }
                    isResolvingRoute = true
                    Task {
                        let routeId = await NavitiaService.shared.resolvePreferredRoute(
                            lineId: line.id,
                            fromStopId: from.stopId,
                            toStopId: to.stopId
                        )
                        isResolvingRoute = false
                        onSubscribe(from, to, routeId)
                    }
                } label: {
                    if isResolvingRoute {
                        HStack {
                            ProgressView()
                                .progressViewStyle(.circular)
                            Text("Calcul du sens…")
                        }
                        .frame(maxWidth: .infinity)
                    } else {
                        Text("S'abonner à cette ligne")
                            .frame(maxWidth: .infinity)
                            .fontWeight(.semibold)
                    }
                }
                .disabled(fromStop == nil || toStop == nil || isResolvingRoute)
            } footer: {
                Text("Les départs affichés seront filtrés dans le sens de votre gare d'arrivée.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Configurer l'abonnement")
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview {
    let line = Line(
        id: "1",
        name: "Métro Ligne 1",
        shortName: "1",
        colorHex: "#FFCC00",
        textColorHex: "#000000",
        mode: .metro,
        operatorName: "RATP"
    )
    return SelectSegmentView(line: line, onSubscribe: { _, _, _ in })
        .modelContainer(for: [Line.self, Stop.self, Subscription.self], inMemory: true)
}
