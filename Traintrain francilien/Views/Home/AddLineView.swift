import SwiftUI
import SwiftData

struct AddLineView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var searchText = ""
    @Query(sort: \Line.shortName) private var allLines: [Line]

    /// Lignes dédupliquées par (shortName, mode) — filtrées par searchText si actif.
    private var filteredLines: [Line] {
        let source: [Line]
        if searchText.isEmpty {
            source = allLines
        } else {
            let q = searchText.lowercased()
            source = allLines.filter {
                $0.name.lowercased().contains(q)
                    || $0.shortName.lowercased().contains(q)
                    || $0.mode.displayName.lowercased().contains(q)
            }
        }
        var seen = Set<String>()
        return source.filter { line in
            seen.insert("\(line.shortName.lowercased())_\(line.mode.rawValue)").inserted
        }
    }

    private static let rerShortNames: Set<String> = ["A", "B", "C", "D", "E"]

    /// Lignes groupées par mode, triées par sortOrder, lignes triées par tri naturel (1, 2, 3, 10…).
    /// .train → .transilien (fusion) ; lignes A–E en .transilien → .rer (correction données legacy).
    private var linesByMode: [(mode: TransportMode, lines: [Line])] {
        let grouped = Dictionary(grouping: filteredLines) { line -> TransportMode in
            switch line.mode {
            case .train:
                return .transilien
            case .transilien where Self.rerShortNames.contains(line.shortName.uppercased()):
                return .rer
            default:
                return line.mode
            }
        }
        return grouped
            .map { (mode: $0.key, lines: $0.value.sorted {
                $0.shortName.localizedStandardCompare($1.shortName) == .orderedAscending
            }) }
            .sorted { $0.mode.sortOrder < $1.mode.sortOrder }
    }

    var body: some View {
        NavigationStack {
            List {
                if allLines.isEmpty {
                    ContentUnavailableView(
                        "Aucune ligne disponible",
                        systemImage: "tram.fill",
                        description: Text("Les données horaires ne sont pas encore chargées.")
                    )
                } else if filteredLines.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                } else if searchText.isEmpty {
                    ForEach(linesByMode, id: \.mode.rawValue) { section in
                        Section(section.mode.displayName) {
                            ForEach(section.lines) { line in
                                NavigationLink {
                                    SelectSegmentView(line: line, onSubscribe: { from, to, routeId in
                                        subscribe(to: line, from: from, to: to, routeId: routeId)
                                        dismiss()
                                    })
                                } label: {
                                    LineRowView(line: line)
                                }
                            }
                        }
                    }
                } else {
                    ForEach(filteredLines) { line in
                        NavigationLink {
                            SelectSegmentView(line: line, onSubscribe: { from, to, routeId in
                                subscribe(to: line, from: from, to: to, routeId: routeId)
                                dismiss()
                            })
                        } label: {
                            LineRowView(line: line)
                        }
                    }
                }
            }
            .searchable(text: $searchText, prompt: "Rechercher une ligne...")
            .navigationTitle("Ajouter une ligne")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
            }
        }
    }

    private func subscribe(to line: Line, from: Stop, to: Stop, routeId: String?) {
        let descriptor = FetchDescriptor<Subscription>()
        let count = (try? modelContext.fetchCount(descriptor)) ?? 0

        let subscription = Subscription(
            id: UUID(),
            lineId: line.id,
            fromStopId: from.stopId,
            toStopId: to.stopId,
            fromStopName: from.name,
            toStopName: to.name,
            preferredRouteId: routeId,
            createdAt: Date(),
            displayOrder: count,
            line: line
        )
        modelContext.insert(subscription)
        try? modelContext.save()
    }
}

#Preview {
    AddLineView()
        .modelContainer(for: [Line.self, Stop.self, Subscription.self], inMemory: true)
}
