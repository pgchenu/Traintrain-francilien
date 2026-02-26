import SwiftUI
import SwiftData

struct SelectSegmentView: View {
    let line: Line
    let onSubscribe: (Stop?, Stop?) -> Void

    @Environment(\.modelContext) private var modelContext
    @State private var fromStop: Stop? = nil
    @State private var toStop: Stop? = nil
    @State private var segmentMode = false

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

            // Toggle : toute la ligne ou segment
            Section {
                Toggle("Segment gare à gare", isOn: $segmentMode)
            } footer: {
                Text(segmentMode
                    ? "Vous ne verrez que les trains entre vos deux gares."
                    : "Vous verrez tous les trains de la ligne.")
            }

            // Sélection des gares si segment activé
            if segmentMode {
                Section("Gare de départ") {
                    NavigationLink {
                        StopPickerView(line: line, selectedStop: $fromStop, title: "Gare de départ")
                    } label: {
                        HStack {
                            Text(fromStop?.name ?? "Choisir une gare")
                                .foregroundStyle(fromStop == nil ? .secondary : .primary)
                            Spacer()
                        }
                    }
                }

                Section("Gare d'arrivée") {
                    NavigationLink {
                        StopPickerView(line: line, selectedStop: $toStop, title: "Gare d'arrivée")
                    } label: {
                        HStack {
                            Text(toStop?.name ?? "Choisir une gare")
                                .foregroundStyle(toStop == nil ? .secondary : .primary)
                            Spacer()
                        }
                    }
                }
            }

            // Bouton d'abonnement
            Section {
                Button {
                    onSubscribe(segmentMode ? fromStop : nil, segmentMode ? toStop : nil)
                } label: {
                    Text("S'abonner à cette ligne")
                        .frame(maxWidth: .infinity)
                        .fontWeight(.semibold)
                }
                .disabled(segmentMode && (fromStop == nil || toStop == nil))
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
    return SelectSegmentView(line: line, onSubscribe: { _, _ in })
        .modelContainer(for: [Line.self, Stop.self, Subscription.self], inMemory: true)
}
