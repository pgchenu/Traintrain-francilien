import SwiftUI
import SwiftData

struct HomeView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(NotificationNavigationState.self) private var notificationState
    @Query(sort: \Subscription.displayOrder) private var subscriptions: [Subscription]
    @Query private var allDisruptions: [Disruption]
    @State private var showAddLine = false
    @State private var showSettings = false
    @State private var selectedSubscriptionForDisruptions: Subscription?
    @State private var homeViewModel = HomeViewModel()

    /// Abonnements groupés par gare de départ, sections triées alphabétiquement.
    /// Au sein de chaque gare, les abonnements sont triés par nom de ligne.
    private var groupedSubscriptions: [(station: String, items: [Subscription])] {
        let grouped = Dictionary(grouping: subscriptions) { $0.fromStopName ?? "Gare inconnue" }
        return grouped
            .sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
            .map { (station: $0.key, items: $0.value.sorted {
                ($0.line?.name ?? "").localizedCaseInsensitiveCompare($1.line?.name ?? "") == .orderedAscending
            }) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if subscriptions.isEmpty {
                    emptyStateView
                } else {
                    subscriptionListView
                }
            }
            .navigationTitle("Traintrain francilien")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showAddLine = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .sheet(isPresented: $showAddLine) {
                AddLineView()
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
            }
            .sheet(item: $selectedSubscriptionForDisruptions) { subscription in
                DisruptionsView(subscription: subscription)
            }
            .task {
                // Import catalogue Navitia au lancement si nécessaire
                await NavitiaCatalogService.shared.importCatalogIfNeeded()
                await homeViewModel.loadNextDepartures(for: subscriptions, modelContext: modelContext)
            }
            .onChange(of: subscriptions.count) {
                Task {
                    await homeViewModel.loadNextDepartures(for: subscriptions, modelContext: modelContext)
                }
            }
            // Deep link depuis un tap sur notification → ouvrir DisruptionsView
            .onChange(of: notificationState.pendingSubscriptionId) { _, id in
                guard let id else { return }
                selectedSubscriptionForDisruptions = subscriptions.first { $0.id == id }
                notificationState.pendingSubscriptionId = nil
            }
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 16) {
            Image(systemName: "tram.fill")
                .font(.system(size: 60))
                .foregroundStyle(.secondary)
            Text("Aucune ligne abonnée")
                .font(.title2)
                .fontWeight(.semibold)
            Text("Appuyez sur + pour ajouter une ligne\net consulter ses horaires.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
        .padding()
    }

    private var subscriptionListView: some View {
        List {
            ForEach(groupedSubscriptions, id: \.station) { group in
                Section(group.station) {
                    ForEach(group.items) { subscription in
                        HStack(alignment: .center, spacing: 12) {
                            // Badge tappable → DisruptionsView
                            Button {
                                selectedSubscriptionForDisruptions = subscription
                            } label: {
                                badgeView(for: subscription)
                            }
                            .buttonStyle(.plain)

                            // Reste de la row → LineDetailView
                            NavigationLink {
                                LineDetailView(subscription: subscription)
                            } label: {
                                rowInfoView(for: subscription)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .onDelete { offsets in
                        deleteGroupedSubscriptions(from: group.items, at: offsets)
                    }
                }
            }
        }
    }

    /// Badge avec picto officiel IDFM + indicateur de statut
    @ViewBuilder
    private func badgeView(for subscription: Subscription) -> some View {
        let lineStatus = DisruptionService.shared.lineStatus(
            for: subscription.line?.id ?? "",
            disruptions: allDisruptions
        )

        ZStack(alignment: .topTrailing) {
            if let line = subscription.line {
                LinePictoView(line: line, size: 44)
            } else {
                RoundedRectangle(cornerRadius: 10)
                    .fill(.gray.opacity(0.3))
                    .frame(width: 44, height: 44)
            }

            if lineStatus != .normal {
                Circle()
                    .fill(lineStatus == .interrupted ? Color.red : Color.orange)
                    .frame(width: 8, height: 8)
                    .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                    .offset(x: 3, y: -3)
            }
        }
        .accessibilityLabel(badgeAccessibilityLabel(for: subscription, status: lineStatus))
        .accessibilityHint("Afficher les perturbations de cette ligne")
    }

    private func badgeAccessibilityLabel(for subscription: Subscription, status: DisruptionSeverity) -> String {
        let lineName = subscription.line?.shortName ?? "inconnue"
        switch status {
        case .normal: return "Ligne \(lineName), service normal"
        case .disrupted: return "Ligne \(lineName), service perturbé"
        case .interrupted: return "Ligne \(lineName), service interrompu"
        }
    }

    /// Informations de la row (nom, segment, horaires) — sans le badge
    private func rowInfoView(for subscription: Subscription) -> some View {
        let departures = homeViewModel.nextDepartures[subscription.id]
        return HStack(alignment: .center, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(subscription.line?.name ?? "Ligne inconnue")
                    .font(.headline)

                if let from = subscription.fromStopName, let to = subscription.toStopName {
                    Text("\(from) → \(to)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text(departures?.0 ?? "--:--")
                    .font(.headline)
                    .monospacedDigit()
                    .foregroundStyle(departures != nil ? .primary : .secondary)
                Text(departures?.1 ?? "--:--")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(rowAccessibilityLabel(for: subscription, departures: departures))
        .accessibilityHint("Voir les horaires de cette ligne")
    }

    private func rowAccessibilityLabel(for subscription: Subscription, departures: (String, String)?) -> String {
        let lineName = subscription.line?.name ?? "Ligne inconnue"
        var label = lineName
        if let from = subscription.fromStopName, let to = subscription.toStopName {
            label += ", \(from) vers \(to)"
        }
        if let dep = departures {
            label += ", prochain depart \(dep.0)"
            if dep.1 != "--:--" { label += " puis \(dep.1)" }
        }
        return label
    }

    private func deleteGroupedSubscriptions(from items: [Subscription], at offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(items[index])
        }
    }
}

#Preview {
    HomeView()
        .modelContainer(for: [Subscription.self, Line.self, Disruption.self], inMemory: true)
}
