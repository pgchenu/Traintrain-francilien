import SwiftUI
import SwiftData

// MARK: - PreferenceKey pour mesurer la hauteur totale de la liste d'arrets

private struct StopRowHeightPreferenceKey: PreferenceKey {
    static var defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

private struct TotalListHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

// MARK: - TrainTrackingView

struct TrainTrackingView: View {
    let subscription: Subscription
    let tripId: String
    let headsign: String
    let initialRealTimeInfo: TrainTrackingViewModel.RealTimeInfoSnapshot?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @State private var viewModel: TrainTrackingViewModel

    // Hauteurs mesurees pour positionner le train
    @State private var stopRowHeights: [String: CGFloat] = [:]
    @State private var totalListHeight: CGFloat = 0

    init(
        subscription: Subscription,
        tripId: String,
        headsign: String,
        initialRealTimeInfo: TrainTrackingViewModel.RealTimeInfoSnapshot? = nil
    ) {
        self.subscription = subscription
        self.tripId = tripId
        self.headsign = headsign
        self.initialRealTimeInfo = initialRealTimeInfo
        self._viewModel = State(initialValue: TrainTrackingViewModel(
            subscription: subscription,
            tripId: tripId,
            headsign: headsign,
            initialRealTimeInfo: initialRealTimeInfo
        ))
    }

    var body: some View {
        VStack(spacing: 0) {
            stickyHeaderView
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    if viewModel.isLoading {
                        loadingView
                    } else if let error = viewModel.errorMessage {
                        errorView(error)
                    } else if viewModel.stops.isEmpty {
                        emptyView
                    } else {
                        freshnessView
                        stopsListView
                        if viewModel.trainPosition >= 1.0 {
                            arrivedBanner
                        }
                    }
                }
                .refreshable { await viewModel.refresh() }
                .onChange(of: viewModel.currentSegmentIndex) { _, newIndex in
                    let nextIndex = min(newIndex + 1, viewModel.stops.count - 1)
                    guard nextIndex < viewModel.stops.count else { return }
                    withAnimation(.easeInOut(duration: 0.5)) {
                        proxy.scrollTo(viewModel.stops[nextIndex].id, anchor: .center)
                    }
                }
                .task {
                    await viewModel.loadStops(modelContext: modelContext)
                    viewModel.startTracking()
                    // Auto-scroll initial vers le prochain arret
                    let nextIndex = min(viewModel.currentSegmentIndex + 1, viewModel.stops.count - 1)
                    if nextIndex >= 0 && nextIndex < viewModel.stops.count {
                        withAnimation(.easeInOut(duration: 0.5)) {
                            proxy.scrollTo(viewModel.stops[nextIndex].id, anchor: .center)
                        }
                    }
                }
            }
        }
        .navigationTitle("Suivi du train")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear {
            viewModel.stopTracking()
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .active:
                viewModel.startTracking()
            case .background, .inactive:
                viewModel.stopTracking()
            @unknown default:
                break
            }
        }
    }

    // MARK: - En-tete sticky

    private var stickyHeaderView: some View {
        HStack(spacing: 12) {
            lineBadge
            VStack(alignment: .leading, spacing: 2) {
                Text(headsign)
                    .font(.headline)
                    .lineLimit(1)
                Text("Mission \(String(tripId.suffix(6)))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            statusBadge
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassEffect(.regular)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(headerAccessibilityLabel)
    }

    private var headerAccessibilityLabel: String {
        let lineName = subscription.line?.shortName ?? "?"
        var label = "Ligne \(lineName), \(headsign)"
        switch viewModel.globalStatus {
        case .onTime: label += ", à l'heure"
        case .delayed(let m): label += ", retard de \(m) minutes"
        case .cancelled: label += ", supprimé"
        case .unknown: break
        }
        return label
    }

    private var statusBadge: some View {
        switch viewModel.globalStatus {
        case .onTime:
            return AnyView(
                Text("A l'heure")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.green, in: Capsule())
                    .accessibilityLabel("À l'heure")
            )
        case .delayed(let minutes):
            return AnyView(
                Text("+\(minutes) min")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.orange, in: Capsule())
                    .accessibilityLabel("Retard de \(minutes) minutes")
            )
        case .cancelled:
            return AnyView(
                Text("Supprime")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.red, in: Capsule())
                    .accessibilityLabel("Train supprimé")
            )
        case .unknown:
            return AnyView(EmptyView())
        }
    }

    private var lineBadge: some View {
        let lineColor = Color(hex: subscription.line?.colorHex ?? "007AFF")
        let textColor = Color(hex: subscription.line?.textColorHex ?? "FFFFFF")
        return Text(subscription.line?.shortName ?? "?")
            .font(.system(size: 14, weight: .bold, design: .rounded))
            .foregroundStyle(textColor)
            .frame(width: 36, height: 36)
            .background(lineColor, in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Indicateur de fraicheur

    private var freshnessView: some View {
        HStack(spacing: 6) {
            if viewModel.isRefreshing {
                ProgressView().scaleEffect(0.7)
                Text("Actualisation...")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if let refreshedAt = viewModel.lastRefreshedAt {
                Image(systemName: "clock")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text("Mis a jour \(refreshedAt, style: .relative)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    // MARK: - Banniere train arrive

    private var arrivedBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
            Text("Train arrive a destination")
                .font(.subheadline.weight(.semibold))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(.green.opacity(0.12))
        .overlay(Rectangle().frame(height: 1).foregroundStyle(.green.opacity(0.3)), alignment: .top)
        .accessibilityLabel("Train arrivé à destination")
    }

    // MARK: - Etats vide / chargement / erreur

    private var loadingView: some View {
        VStack(spacing: 16) {
            ProgressView()
            Text("Chargement du trajet...")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 300)
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
                .foregroundStyle(.orange)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, minHeight: 300)
    }

    private var emptyView: some View {
        VStack(spacing: 12) {
            Image(systemName: "tram")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("Aucun arret disponible pour ce trajet.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 300)
    }

    // MARK: - Liste des arrets avec infographie

    private var stopsListView: some View {
        let lineColor = Color(hex: subscription.line?.colorHex ?? "007AFF")

        return ZStack(alignment: .topLeading) {
            // Couche 1 : liste des arrets
            VStack(spacing: 0) {
                ForEach(Array(viewModel.stops.enumerated()), id: \.element.id) { enumItem in
                    stopRow(stop: enumItem.element, index: enumItem.offset, lineColor: lineColor)
                        .id(enumItem.element.id)
                }
            }
            .background(
                GeometryReader { geometry in
                    Color.clear.preference(
                        key: TotalListHeightPreferenceKey.self,
                        value: geometry.size.height
                    )
                }
            )

            // Couche 2 : indicateur train anime
            trainIndicator(lineColor: lineColor)
        }
        .padding(.vertical, 16)
        .onPreferenceChange(StopRowHeightPreferenceKey.self) { heights in
            stopRowHeights = heights
        }
        .onPreferenceChange(TotalListHeightPreferenceKey.self) { height in
            totalListHeight = height
        }
    }

    // MARK: - Ligne d'un arret

    private func stopRow(stop: TrainTrackingViewModel.TrainStop, index: Int, lineColor: Color) -> some View {
        let isPassed = index <= viewModel.currentSegmentIndex
        let isCurrent = index == viewModel.currentSegmentIndex + 1
        let isFirst = index == 0
        let isLast = index == viewModel.stops.count - 1

        // Hauteur du cercle selon l'etat
        let circleSize: CGFloat = isCurrent ? 16 : 14

        return HStack(alignment: .top, spacing: 0) {
            // Colonne gauche : timeline (ligne + cercle)
            // On utilise un overlay pour centrer le cercle sur la premiere ligne de texte
            VStack(spacing: 0) {
                // Segment superieur : du haut de la row au centre du cercle
                Rectangle()
                    .fill(isFirst ? .clear : (isPassed || isCurrent ? lineColor : Color(.separator)))
                    .frame(width: 3)
                    .frame(height: 28) // padding top (12) + demi-hauteur texte (~16/2 = 8) + ajustement (8)

                // Cercle de la gare
                stopCircle(isPassed: isPassed, isCurrent: isCurrent, lineColor: lineColor)
                    .frame(width: circleSize, height: circleSize)

                // Segment inferieur : du cercle au bas de la row
                Rectangle()
                    .fill(isLast ? .clear : (isPassed ? lineColor : Color(.separator)))
                    .frame(width: 3)
                    .frame(maxHeight: .infinity)
                    .frame(minHeight: 20)
            }
            .frame(width: 44)
            .padding(.leading, 8)

            // Colonne centrale : nom de la gare + indicateurs
            VStack(alignment: .leading, spacing: 3) {
                Text(stop.name)
                    .font(isCurrent ? .headline : .body)
                    .foregroundStyle(isPassed ? .secondary : .primary)
                    .lineLimit(2)

                if isCurrent {
                    Text("Prochain arret")
                        .font(.caption)
                        .foregroundStyle(lineColor)
                }

                if let fromId = subscription.fromStopId,
                   Self.normalizedStopSuffix(stop.stopId) == Self.normalizedStopSuffix(fromId) {
                    subscriptionPill(text: "Votre montee", color: .blue)
                }
                if let toId = subscription.toStopId,
                   Self.normalizedStopSuffix(stop.stopId) == Self.normalizedStopSuffix(toId) {
                    subscriptionPill(text: "Votre descente", color: .green)
                }

                if isLast {
                    Label("Terminus", systemImage: "flag.checkered")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 10)
            .padding(.vertical, 12)

            // Colonne droite : horaires + badge delai
            VStack(alignment: .trailing, spacing: 2) {
                if let arrival = stop.theoreticalArrival, arrival != stop.theoreticalDeparture {
                    Text("arr. \(arrival)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Text(stop.theoreticalDeparture)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(isPassed ? .secondary : .primary)

                if let delay = stop.delayMinutes, delay > 0 {
                    let effectiveMinutes = stop.theoreticalDepartureMinutes + delay
                    Text(TrainTrackingViewModel.formatMinutesToDisplay(effectiveMinutes))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.orange)

                    Text("+\(delay) min")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(.orange, in: Capsule())
                }
            }
            .frame(width: 80)
            .padding(.vertical, 12)
            .padding(.trailing, 16)
        }
        .frame(minHeight: 56)
        .background(
            GeometryReader { geometry in
                Color.clear.preference(
                    key: StopRowHeightPreferenceKey.self,
                    value: [stop.id: geometry.size.height]
                )
            }
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel({
            var parts: [String] = [stop.name]
            if isCurrent { parts.append("Prochain arret") }
            parts.append("Depart a \(stop.theoreticalDeparture)")
            if let delay = stop.delayMinutes, delay > 0 {
                parts.append("Retard de \(delay) minutes")
            }
            if isPassed { parts.append("Arret passe") }
            return parts.joined(separator: ", ")
        }())
        .accessibilityAddTraits(isCurrent ? .isSelected : AccessibilityTraits())
    }

    // MARK: - Helpers

    private static func normalizedStopSuffix(_ stopId: String) -> String {
        if let lastColon = stopId.lastIndex(of: ":") {
            return String(stopId[stopId.index(after: lastColon)...])
        }
        return stopId
    }

    private func subscriptionPill(text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.12), in: Capsule())
            .overlay(Capsule().stroke(color.opacity(0.3), lineWidth: 0.5))
    }

    // MARK: - Cercle de gare

    private func stopCircle(isPassed: Bool, isCurrent: Bool, lineColor: Color) -> some View {
        ZStack {
            if isPassed {
                // Gare passee : cercle plein gris
                Circle()
                    .fill(Color(.tertiaryLabel))
                    .frame(width: 14, height: 14)
            } else if isCurrent {
                // Gare courante : cercle plein couleur de ligne + pulsation
                Circle()
                    .fill(lineColor)
                    .frame(width: 16, height: 16)
                    .overlay(
                        Circle()
                            .stroke(lineColor.opacity(0.4), lineWidth: 3)
                            .frame(width: 24, height: 24)
                            .modifier(PulseModifier())
                    )
            } else {
                // Gare a venir : cercle vide
                Circle()
                    .stroke(Color(.separator), lineWidth: 2)
                    .frame(width: 14, height: 14)
            }
        }
    }

    // MARK: - Indicateur train anime

    private func trainIndicator(lineColor: Color) -> some View {
        let yOffset = computeTrainYOffset()

        return HStack(spacing: 4) {
            Image(systemName: transportIcon)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(lineColor, in: Capsule())
        .shadow(color: lineColor.opacity(0.4), radius: 4, y: 2)
        .offset(x: 6, y: yOffset)
        .animation(.easeInOut(duration: 0.8), value: viewModel.trainPosition)
    }

    /// Calcule l'offset Y du train en fonction de trainPosition et de la hauteur totale.
    private func computeTrainYOffset() -> CGFloat {
        guard totalListHeight > 0, !viewModel.stops.isEmpty else { return 0 }

        let stops = viewModel.stops
        var cumulativeHeights: [CGFloat] = []
        var cumul: CGFloat = 0

        for stop in stops {
            let rowHeight = stopRowHeights[stop.id] ?? 56
            cumulativeHeights.append(cumul)
            cumul += rowHeight
        }

        guard cumulativeHeights.count >= 2 else { return 0 }

        // Centre du cercle dans chaque row :
        // segment superieur = 28pt, puis demi-cercle = ~7pt
        // Donc centre du cercle = debut de la row + 28 + 7 = 35pt
        let circleOffset: CGFloat = 28 + 7
        let firstCircleY = cumulativeHeights[0] + circleOffset
        let lastCircleY = cumulativeHeights[cumulativeHeights.count - 1] + circleOffset

        let trackLength = lastCircleY - firstCircleY
        let trainY = firstCircleY + trackLength * viewModel.trainPosition

        // Decaler pour centrer la capsule (hauteur ~24pt) sur le point
        return trainY - 12
    }

    private var transportIcon: String {
        guard let mode = subscription.line?.mode else { return "tram.fill" }
        switch mode {
        case .train, .rer, .transilien:
            return "train.side.front.car"
        case .metro:
            return "train.side.front.car"
        case .tram:
            return "tram.fill"
        case .bus:
            return "bus.fill"
        case .other:
            return "tram.fill"
        }
    }
}

// MARK: - Modificateur de pulsation

private struct PulseModifier: ViewModifier {
    @State private var isPulsing = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(isPulsing ? 1.3 : 1.0)
            .opacity(isPulsing ? 0.0 : 0.6)
            .animation(
                .easeInOut(duration: 1.2).repeatForever(autoreverses: false),
                value: isPulsing
            )
            .onAppear {
                isPulsing = true
            }
    }
}

// MARK: - Preview

#Preview("Suivi train") {
    NavigationStack {
        TrainTrackingPreviewWrapper()
    }
}

/// Wrapper pour le Preview qui fournit des donnees mockees sans SwiftData reel.
private struct TrainTrackingPreviewWrapper: View {
    var body: some View {
        // On simule la vue avec un apercu statique car SwiftData
        // n'est pas disponible dans les previews sans conteneur.
        TrainTrackingPreviewContent()
    }
}

private struct TrainTrackingPreviewContent: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(previewStops) { stop in
                    previewStopRow(stop: stop)
                }
            }
            .padding(.vertical, 16)
        }
        .navigationTitle("Suivi du train")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var previewStops: [TrainTrackingViewModel.TrainStop] {
        [
            TrainTrackingViewModel.TrainStop(
                id: "stop1", stopId: "stop1", name: "Gare du Nord",
                sequence: 1, theoreticalArrival: nil, theoreticalDeparture: "07:30",
                theoreticalDepartureMinutes: 450, delayMinutes: 3, status: "delayed"
            ),
            TrainTrackingViewModel.TrainStop(
                id: "stop2", stopId: "stop2", name: "Stade de France - Saint-Denis",
                sequence: 2, theoreticalArrival: "07:34", theoreticalDeparture: "07:35",
                theoreticalDepartureMinutes: 455, delayMinutes: 3, status: "delayed"
            ),
            TrainTrackingViewModel.TrainStop(
                id: "stop3", stopId: "stop3", name: "Pierrefitte - Stains",
                sequence: 3, theoreticalArrival: "07:40", theoreticalDeparture: "07:41",
                theoreticalDepartureMinutes: 461, delayMinutes: 3, status: "delayed"
            ),
            TrainTrackingViewModel.TrainStop(
                id: "stop4", stopId: "stop4", name: "Garges - Sarcelles",
                sequence: 4, theoreticalArrival: "07:44", theoreticalDeparture: "07:45",
                theoreticalDepartureMinutes: 465, delayMinutes: 3, status: "delayed"
            ),
            TrainTrackingViewModel.TrainStop(
                id: "stop5", stopId: "stop5", name: "Villiers-le-Bel",
                sequence: 5, theoreticalArrival: "07:49", theoreticalDeparture: "07:50",
                theoreticalDepartureMinutes: 470, delayMinutes: nil, status: nil
            ),
            TrainTrackingViewModel.TrainStop(
                id: "stop6", stopId: "stop6", name: "Goussainville",
                sequence: 6, theoreticalArrival: "07:55", theoreticalDeparture: "07:56",
                theoreticalDepartureMinutes: 476, delayMinutes: nil, status: nil
            ),
            TrainTrackingViewModel.TrainStop(
                id: "stop7", stopId: "stop7", name: "Louvres",
                sequence: 7, theoreticalArrival: "08:00", theoreticalDeparture: "08:01",
                theoreticalDepartureMinutes: 481, delayMinutes: nil, status: nil
            ),
        ]
    }

    private func previewStopRow(stop: TrainTrackingViewModel.TrainStop) -> some View {
        let isPassed = stop.sequence <= 2
        let isCurrent = stop.sequence == 3
        let isFirst = stop.sequence == 1
        let isLast = stop.sequence == 7
        let lineColor = Color(hex: "7B4F9D")
        let circleSize: CGFloat = isCurrent ? 16 : 14

        return HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 0) {
                Rectangle()
                    .fill(isFirst ? .clear : (isPassed || isCurrent ? lineColor : Color(.separator)))
                    .frame(width: 3)
                    .frame(height: 28)

                Circle()
                    .fill(isPassed ? Color(.tertiaryLabel) : isCurrent ? lineColor : Color.clear)
                    .overlay(
                        Circle().stroke(
                            isPassed || isCurrent ? Color.clear : Color(.separator),
                            lineWidth: 2
                        )
                    )
                    .frame(width: circleSize, height: circleSize)

                Rectangle()
                    .fill(isLast ? .clear : (isPassed ? lineColor : Color(.separator)))
                    .frame(width: 3)
                    .frame(maxHeight: .infinity)
                    .frame(minHeight: 20)
            }
            .frame(width: 44)
            .padding(.leading, 8)

            VStack(alignment: .leading, spacing: 3) {
                Text(stop.name)
                    .font(isCurrent ? .headline : .body)
                    .foregroundStyle(isPassed ? .secondary : .primary)
                if isCurrent {
                    Text("Prochain arret")
                        .font(.caption)
                        .foregroundStyle(lineColor)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 10)
            .padding(.vertical, 12)

            VStack(alignment: .trailing, spacing: 2) {
                Text(stop.theoreticalDeparture)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(isPassed ? .secondary : .primary)
                if let delay = stop.delayMinutes, delay > 0 {
                    Text("+\(delay) min")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(.orange, in: Capsule())
                }
            }
            .frame(width: 80)
            .padding(.vertical, 12)
            .padding(.trailing, 16)
        }
        .frame(minHeight: 56)
    }
}
