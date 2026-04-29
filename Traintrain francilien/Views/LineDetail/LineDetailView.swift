import SwiftUI
import SwiftData

struct LineDetailView: View {
    let subscription: Subscription

    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @State private var viewModel = LineDetailViewModel()
    @State private var selectedTab = 0  // 0 = prochains départs, 1 = grille complète

    /// Ligne associée à l'abonnement (relation SwiftData, peut être nil si non chargée).
    var line: Line? { subscription.line }

    var body: some View {
        VStack(spacing: 0) {
            lineHeaderView

            Picker("Vue", selection: $selectedTab) {
                Text("Prochains").tag(0)
                Text("Grille horaire").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 8)

            // MARK: Indicateur de fraîcheur temps réel (Phase 2.4)
            if let freshness = viewModel.freshnessDescription {
                HStack(spacing: 6) {
                    Circle()
                        .fill(.green)
                        .frame(width: 8, height: 8)
                    Text(freshness)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if viewModel.isRealTimeFetching {
                        ProgressView().scaleEffect(0.7)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 4)
                .background(.bar)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Temps réel : \(freshness)")
            }

            // Avertissement clé API manquante (discret, non bloquant)
            if let rtError = viewModel.realTimeError {
                Label(rtError, systemImage: "key.slash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
                    .padding(.vertical, 4)
            }

            Group {
                if viewModel.isLoading {
                    loadingView
                } else if let error = viewModel.errorMessage {
                    errorView(message: error)
                } else if selectedTab == 0 {
                    upcomingDeparturesView
                } else {
                    fullScheduleView
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                toolbarTitle
            }
        }
        // MARK: Cycle de vie — chargement GTFS + démarrage du refresh temps réel
        .task {
            await viewModel.loadDepartures(for: subscription, modelContext: modelContext)
            viewModel.startRealTimeRefresh(for: subscription)
        }
        .onDisappear {
            viewModel.stopRealTimeRefresh()
        }
        // MARK: Gestion foreground/background (Phase 2.5)
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .active:
                viewModel.startRealTimeRefresh(for: subscription)
            case .background:
                viewModel.stopRealTimeRefresh()
            default:
                break
            }
        }
    }

    // MARK: - Sous-vues structurantes

    private var loadingView: some View {
        VStack {
            Spacer()
            ProgressView("Chargement des horaires…")
            Spacer()
        }
    }

    private func errorView(message: String) -> some View {
        VStack {
            Spacer()
            ContentUnavailableView(
                "Erreur",
                systemImage: "exclamationmark.triangle",
                description: Text(message)
            )
            Spacer()
        }
    }

    // MARK: - En-tête de ligne

    private var lineHeaderView: some View {
        HStack(spacing: 16) {
            if let line = line {
                // Picto officiel IDFM (ou badge colore en fallback)
                LinePictoView(line: line, size: 56)

                VStack(alignment: .leading, spacing: 4) {
                    Text(line.name)
                        .font(.headline)
                    if let from = subscription.fromStopName, let to = subscription.toStopName {
                        Text("\(from) → \(to)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Toute la ligne")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Text(line.operatorName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
        .padding()
        .glassEffect(.regular)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(headerAccessibilityLabel)
    }

    private var headerAccessibilityLabel: String {
        guard let line = line else { return "Ligne inconnue" }
        var label = "\(line.name), \(line.operatorName)"
        if let from = subscription.fromStopName, let to = subscription.toStopName {
            label += ", de \(from) vers \(to)"
        }
        return label
    }

    // MARK: - Titre de la barre de navigation

    @ViewBuilder
    private var toolbarTitle: some View {
        if let line = line {
            if let from = subscription.fromStopName, let to = subscription.toStopName {
                Text("\(from) → \(to)")
                    .font(.headline)
                    .lineLimit(1)
            } else {
                Text(line.name)
                    .font(.headline)
                    .lineLimit(1)
            }
        }
    }

    // MARK: - Onglet "Prochains départs"

    private var upcomingDeparturesView: some View {
        let upcoming = viewModel.upcomingDepartures
        return Group {
            if upcoming.isEmpty && viewModel.departures.isEmpty {
                ContentUnavailableView(
                    "Horaires temps réel uniquement",
                    systemImage: "antenna.radiowaves.left.and.right",
                    description: Text("Les horaires théoriques ne sont pas chargés. Les prochains trains s'afficheront dès la connexion à l'API PRIM.")
                )
            } else if upcoming.isEmpty {
                ContentUnavailableView(
                    "Plus de trains aujourd'hui",
                    systemImage: "moon.zzz.fill",
                    description: Text("Aucun départ prévu dans les prochaines heures.")
                )
            } else {
                List {
                    ForEach(upcoming) { departure in
                        if departure.tripId.isEmpty {
                            DepartureRowView(departure: departure)
                        } else {
                            NavigationLink {
                                TrainTrackingView(
                                    subscription: subscription,
                                    tripId: departure.tripId,
                                    headsign: departure.headsign,
                                    initialRealTimeInfo: departure.realTimeInfo.map {
                                        TrainTrackingViewModel.RealTimeInfoSnapshot(
                                            delayMinutes: $0.delayMinutes,
                                            status: $0.status.rawValue
                                        )
                                    }
                                )
                            } label: {
                                DepartureRowView(departure: departure)
                            }
                        }
                    }

                    // Infinite scroll trigger
                    if viewModel.isLoadingMore {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                        .listRowSeparator(.hidden)
                    } else {
                        Color.clear
                            .frame(height: 1)
                            .listRowSeparator(.hidden)
                            .onAppear {
                                Task {
                                    await viewModel.loadMoreDepartures()
                                }
                            }
                    }
                }
                .listStyle(.plain)
            }
        }
    }

    // MARK: - Onglet "Grille horaire complète"

    private var fullScheduleView: some View {
        Group {
            if viewModel.isLoadingSchedule {
                VStack {
                    Spacer()
                    ProgressView("Chargement de la grille horaire…")
                    Spacer()
                }
            } else if let error = viewModel.scheduleError {
                ContentUnavailableView(
                    "Grille horaire indisponible",
                    systemImage: "calendar.badge.exclamationmark",
                    description: Text(error)
                )
            } else if viewModel.scheduleDepartures.isEmpty {
                ContentUnavailableView(
                    "Aucun train prévu",
                    systemImage: "tram.fill",
                    description: Text("Aucun départ théorique trouvé pour cette ligne aujourd'hui.")
                )
            } else {
                List(viewModel.scheduleDepartures) { departure in
                    DepartureRowView(departure: departure)
                }
                .listStyle(.plain)
            }
        }
        .task {
            await viewModel.loadSchedule(for: subscription)
        }
    }
}

// MARK: - Preview

#Preview {
    let line = Line(
        id: "C01742",
        name: "RER A",
        shortName: "A",
        colorHex: "#E2231A",
        textColorHex: "#FFFFFF",
        mode: .rer,
        operatorName: "RATP"
    )
    let subscription = Subscription(
        lineId: "C01742",
        fromStopId: "StopPoint:IDFM:monomodalStopPlace:43047",
        toStopId: "StopPoint:IDFM:monomodalStopPlace:43064",
        fromStopName: "Nation",
        toStopName: "La Défense",
        line: line
    )
    NavigationStack {
        LineDetailView(subscription: subscription)
    }
    .modelContainer(for: [Line.self, Subscription.self], inMemory: true)
}
