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
        ScrollViewReader { proxy in
            ScrollView {
                if viewModel.isLoading {
                    loadingView
                } else if let error = viewModel.errorMessage {
                    errorView(error)
                } else if viewModel.stops.isEmpty {
                    emptyView
                } else {
                    stopsListView
                }
            }
            .onChange(of: viewModel.currentSegmentIndex) { _, newIndex in
                guard newIndex < viewModel.stops.count else { return }
                withAnimation(.easeInOut(duration: 0.5)) {
                    proxy.scrollTo(viewModel.stops[newIndex].id, anchor: .center)
                }
            }
        }
        .navigationTitle("Suivi du train")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                headerView
            }
        }
        .task {
            await viewModel.loadStops(modelContext: modelContext)
            viewModel.startTracking()
        }
        .onDisappear {
            viewModel.stopTracking()
        }
    }

    // MARK: - En-tete

    private var headerView: some View {
        HStack(spacing: 8) {
            lineBadge
            VStack(alignment: .leading, spacing: 1) {
                Text(headsign)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text("Mission \(String(tripId.suffix(6)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let info = initialRealTimeInfo,
                       info.status == "delayed",
                       let delay = info.delayMinutes, delay > 0 {
                        delayBadge(delay)
                    }
                }
            }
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

    private func delayBadge(_ minutes: Int) -> some View {
        Text("+\(minutes) min")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.orange, in: Capsule())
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
        let isPassed = index < viewModel.currentSegmentIndex
        let isCurrent = index == viewModel.currentSegmentIndex
        let isLast = index == viewModel.stops.count - 1

        return HStack(alignment: .top, spacing: 0) {
            // Colonne gauche : ligne verticale + cercle
            ZStack(alignment: .top) {
                // Ligne verticale
                VStack(spacing: 0) {
                    // Ligne au-dessus du cercle
                    if index > 0 {
                        Rectangle()
                            .fill(isPassed || isCurrent ? lineColor : Color.gray.opacity(0.3))
                            .frame(width: 3)
                            .frame(height: 20)
                    } else {
                        Spacer().frame(height: 20)
                    }

                    // Espace pour le cercle
                    Spacer().frame(height: 16)

                    // Ligne en dessous du cercle
                    if !isLast {
                        Rectangle()
                            .fill(isPassed ? lineColor : Color.gray.opacity(0.3))
                            .frame(width: 3)
                            .frame(minHeight: 30)
                            .frame(maxHeight: .infinity)
                    }
                }

                // Cercle de la gare
                VStack {
                    Spacer().frame(height: 16)
                    stopCircle(isPassed: isPassed, isCurrent: isCurrent, lineColor: lineColor)
                    Spacer()
                }
            }
            .frame(width: 50)

            // Colonne centrale : nom de la gare
            VStack(alignment: .leading, spacing: 2) {
                Spacer().frame(height: 16)
                Text(stop.name)
                    .font(isCurrent ? .headline : .body)
                    .foregroundStyle(isPassed ? .secondary : .primary)
                    .lineLimit(2)

                if isCurrent {
                    Text("Prochain arret")
                        .font(.caption)
                        .foregroundStyle(lineColor)
                }

                Spacer().frame(height: 16)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 8)

            // Colonne droite : horaires + badge delai
            VStack(alignment: .trailing, spacing: 2) {
                Spacer().frame(height: 16)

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

                Spacer().frame(height: 16)
            }
            .frame(width: 70)
            .padding(.trailing, 12)
        }
        .frame(minHeight: 64)
        .background(
            GeometryReader { geometry in
                Color.clear.preference(
                    key: StopRowHeightPreferenceKey.self,
                    value: [stop.id: geometry.size.height]
                )
            }
        )
    }

    // MARK: - Cercle de gare

    private func stopCircle(isPassed: Bool, isCurrent: Bool, lineColor: Color) -> some View {
        ZStack {
            if isPassed {
                // Gare passee : cercle plein gris
                Circle()
                    .fill(Color.gray.opacity(0.5))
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
                    .stroke(Color.gray.opacity(0.5), lineWidth: 2)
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
        .offset(x: 4, y: yOffset)
        .animation(.easeInOut(duration: 0.8), value: viewModel.trainPosition)
    }

    /// Calcule l'offset Y du train en fonction de trainPosition et de la hauteur totale.
    private func computeTrainYOffset() -> CGFloat {
        guard totalListHeight > 0, !viewModel.stops.isEmpty else { return 0 }

        // Calculer la position Y du premier et du dernier cercle (centre)
        // Chaque row commence a son offset cumule + 16pt (spacer avant cercle) + 7pt (rayon)
        let stops = viewModel.stops
        var cumulativeHeights: [CGFloat] = []
        var cumul: CGFloat = 0

        for stop in stops {
            let rowHeight = stopRowHeights[stop.id] ?? 64
            cumulativeHeights.append(cumul)
            cumul += rowHeight
        }

        guard cumulativeHeights.count >= 2 else { return 0 }

        // Centre du cercle de chaque gare : debut de la row + 16 (spacer) + 8 (rayon) + padding top 16
        let circleOffset: CGFloat = 16 + 16 + 8  // padding top + spacer + rayon
        let firstCircleY = cumulativeHeights[0] + circleOffset
        let lastCircleY = cumulativeHeights[cumulativeHeights.count - 1] + circleOffset

        let trackLength = lastCircleY - firstCircleY
        let trainY = firstCircleY + trackLength * viewModel.trainPosition

        // Decaler pour centrer la capsule sur le point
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
        let lineColor = Color(hex: "7B4F9D")

        return HStack(alignment: .top, spacing: 0) {
            ZStack(alignment: .top) {
                VStack(spacing: 0) {
                    if stop.sequence > 1 {
                        Rectangle()
                            .fill(isPassed || isCurrent ? lineColor : Color.gray.opacity(0.3))
                            .frame(width: 3, height: 20)
                    } else {
                        Spacer().frame(height: 20)
                    }
                    Spacer().frame(height: 16)
                    if stop.sequence < 7 {
                        Rectangle()
                            .fill(isPassed ? lineColor : Color.gray.opacity(0.3))
                            .frame(width: 3)
                            .frame(minHeight: 30, maxHeight: .infinity)
                    }
                }
                VStack {
                    Spacer().frame(height: 16)
                    Circle()
                        .fill(isPassed ? Color.gray.opacity(0.5) : isCurrent ? lineColor : Color.clear)
                        .overlay(
                            Circle().stroke(
                                isPassed || isCurrent ? Color.clear : Color.gray.opacity(0.5),
                                lineWidth: 2
                            )
                        )
                        .frame(width: isCurrent ? 16 : 14, height: isCurrent ? 16 : 14)
                    Spacer()
                }
            }
            .frame(width: 50)

            VStack(alignment: .leading, spacing: 2) {
                Spacer().frame(height: 16)
                Text(stop.name)
                    .font(isCurrent ? .headline : .body)
                    .foregroundStyle(isPassed ? .secondary : .primary)
                if isCurrent {
                    Text("Prochain arret")
                        .font(.caption)
                        .foregroundStyle(lineColor)
                }
                Spacer().frame(height: 16)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 8)

            VStack(alignment: .trailing, spacing: 2) {
                Spacer().frame(height: 16)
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
                Spacer().frame(height: 16)
            }
            .frame(width: 70)
            .padding(.trailing, 12)
        }
        .frame(minHeight: 64)
    }
}
