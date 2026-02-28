import SwiftUI
import SwiftData

struct HomeView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Subscription.displayOrder) private var subscriptions: [Subscription]
    @Query private var allDisruptions: [Disruption]
    @State private var showAddLine = false
    @State private var showSettings = false
    @State private var selectedSubscriptionForDisruptions: Subscription?
    @State private var homeViewModel = HomeViewModel()

    var body: some View {
        NavigationStack {
            Group {
                if subscriptions.isEmpty {
                    emptyStateView
                } else {
                    subscriptionListView
                }
            }
            .navigationTitle("Traintrain")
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
                await homeViewModel.loadNextDepartures(for: subscriptions, modelContext: modelContext)
            }
            .onChange(of: subscriptions.count) {
                Task {
                    await homeViewModel.loadNextDepartures(for: subscriptions, modelContext: modelContext)
                }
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
            ForEach(subscriptions) { subscription in
                HStack(spacing: 0) {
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
            .onDelete(perform: deleteSubscriptions)
        }
    }

    /// Badge coloré avec indicateur de statut
    @ViewBuilder
    private func badgeView(for subscription: Subscription) -> some View {
        let lineStatus = DisruptionService.shared.lineStatus(
            for: subscription.line?.id ?? "",
            disruptions: allDisruptions
        )

        if let line = subscription.line {
            ZStack(alignment: .topTrailing) {
                Text(line.shortName)
                    .font(.headline)
                    .fontWeight(.bold)
                    .foregroundStyle(Color(hex: line.textColorHex))
                    .frame(width: 44, height: 44)
                    .background(Color(hex: line.colorHex))
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                if lineStatus != .normal {
                    Circle()
                        .fill(lineStatus == .interrupted ? Color.red : Color.orange)
                        .frame(width: 8, height: 8)
                        .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                        .offset(x: 3, y: -3)
                }
            }
        } else {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 10)
                    .fill(.gray.opacity(0.3))
                    .frame(width: 44, height: 44)

                if lineStatus != .normal {
                    Circle()
                        .fill(lineStatus == .interrupted ? Color.red : Color.orange)
                        .frame(width: 8, height: 8)
                        .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                        .offset(x: 3, y: -3)
                }
            }
        }
    }

    /// Informations de la row (nom, segment, horaires) — sans le badge
    @ViewBuilder
    private func rowInfoView(for subscription: Subscription) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(subscription.line?.name ?? "Ligne inconnue")
                .font(.headline)

            if let from = subscription.fromStopName, let to = subscription.toStopName {
                Text("\(from) → \(to)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Toute la ligne")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }

        Spacer()

        let departures = homeViewModel.nextDepartures[subscription.id]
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

    private func deleteSubscriptions(at offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(subscriptions[index])
        }
    }
}

#Preview {
    HomeView()
        .modelContainer(for: [Subscription.self, Line.self, Disruption.self], inMemory: true)
}
