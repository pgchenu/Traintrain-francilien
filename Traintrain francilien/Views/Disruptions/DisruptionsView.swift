import SwiftUI
import SwiftData

// MARK: - DisruptionsView

/// Vue detaillee des perturbations pour une ligne abonnee.
///
/// Presentee en `.sheet(item:)` depuis HomeView.
/// Contient son propre `NavigationStack` (inline) pour la toolbar.
///
/// Layout :
///   - En-tete : badge ligne + nom + mode + bandeau de statut
///   - Corps : ScrollView avec sections "En cours" / "A venir"
///   - Pied : indicateur fraicheur + erreur eventuelle
struct DisruptionsView: View {

    let subscription: Subscription

    @Query private var allDisruptions: [Disruption]
    @Environment(\.modelContext) private var modelContext

    @State private var viewModel: DisruptionsViewModel
    @State private var lineNotificationsEnabled: Bool = true

    // MARK: - Init

    init(subscription: Subscription) {
        self.subscription = subscription
        _viewModel = State(wrappedValue: DisruptionsViewModel(subscription: subscription))
    }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    headerSection
                    statusBanner
                    contentSection
                    footerSection
                }
                .padding()
            }
            .navigationTitle("Perturbations")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        let newValue = !lineNotificationsEnabled
                        lineNotificationsEnabled = newValue
                        NotificationService.shared.setLineEnabled(subscription.lineId, newValue)
                    } label: {
                        Image(systemName: lineNotificationsEnabled ? "bell.fill" : "bell.slash")
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(lineNotificationsEnabled ? Color.accentColor : .secondary)
                    }
                    .help(lineNotificationsEnabled ? "Désactiver les notifications pour cette ligne" : "Activer les notifications pour cette ligne")
                    .accessibilityLabel(lineNotificationsEnabled ? "Notifications activées" : "Notifications désactivées")
                    .accessibilityHint("Activer ou désactiver les notifications pour cette ligne")
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task {
                            await viewModel.refresh(modelContext: modelContext)
                            viewModel.loadFromCache(allDisruptions: allDisruptions)
                        }
                    } label: {
                        if viewModel.isLoading {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(viewModel.isLoading)
                }
            }
            .task {
                // Lire la préférence de notification pour cette ligne
                lineNotificationsEnabled = NotificationService.shared.isLineEnabled(subscription.lineId)
                viewModel.loadFromCache(allDisruptions: allDisruptions)
                await viewModel.refresh(modelContext: modelContext)
                viewModel.loadFromCache(allDisruptions: allDisruptions)
            }
            .onChange(of: allDisruptions) {
                viewModel.loadFromCache(allDisruptions: allDisruptions)
            }
        }
    }

    // MARK: - En-tete

    private var headerSection: some View {
        HStack(spacing: 14) {
            // Badge de la ligne
            lineBadge

            VStack(alignment: .leading, spacing: 2) {
                Text(subscription.line?.name ?? "Ligne inconnue")
                    .font(.headline)

                if let line = subscription.line {
                    Label(line.mode.displayName, systemImage: line.mode.systemImage)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()
        }
    }

    private var lineBadge: some View {
        Group {
            if let line = subscription.line {
                Text(line.shortName)
                    .font(.title2)
                    .fontWeight(.bold)
                    .foregroundStyle(Color(hex: line.textColorHex))
                    .frame(width: 56, height: 56)
                    .background(Color(hex: line.colorHex))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            } else {
                RoundedRectangle(cornerRadius: 12)
                    .fill(.gray.opacity(0.3))
                    .frame(width: 56, height: 56)
            }
        }
    }

    // MARK: - Bandeau de statut

    private var statusBanner: some View {
        HStack {
            Image(systemName: statusIcon)
                .font(.body.weight(.semibold))
            Text(statusLabel)
                .font(.subheadline.weight(.semibold))
        }
        .foregroundStyle(statusForeground)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .capsule)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("État de la ligne : \(statusLabel)")
    }

    private var statusIcon: String {
        switch viewModel.lineStatus {
        case .normal:      return "checkmark.circle.fill"
        case .disrupted:   return "exclamationmark.triangle.fill"
        case .interrupted: return "xmark.octagon.fill"
        }
    }

    private var statusLabel: String {
        switch viewModel.lineStatus {
        case .normal:      return "Service normal"
        case .disrupted:   return "Service perturbe"
        case .interrupted: return "Service interrompu"
        }
    }

    private var statusForeground: Color {
        switch viewModel.lineStatus {
        case .normal:      return .green
        case .disrupted:   return .orange
        case .interrupted: return .red
        }
    }

    // MARK: - Contenu principal

    @ViewBuilder
    private var contentSection: some View {
        if viewModel.ongoingDisruptions.isEmpty && viewModel.upcomingDisruptions.isEmpty {
            emptyState
        } else {
            VStack(spacing: 16) {
                if !viewModel.ongoingDisruptions.isEmpty {
                    disruptionSection(
                        title: "En cours",
                        disruptions: viewModel.ongoingDisruptions
                    )
                }

                if !viewModel.upcomingDisruptions.isEmpty {
                    disruptionSection(
                        title: "A venir",
                        disruptions: viewModel.upcomingDisruptions
                    )
                }
            }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Aucune perturbation", systemImage: "checkmark.circle")
        } description: {
            Text("Service normal sur cette ligne")
        }
        .padding(.vertical, 40)
    }

    // MARK: - Section de perturbations

    private func disruptionSection(title: String, disruptions: [Disruption]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.title3.weight(.semibold))
                .padding(.leading, 4)

            ForEach(disruptions, id: \.disruptionId) { disruption in
                DisruptionCard(disruption: disruption)
            }
        }
    }

    // MARK: - Pied de vue

    private var footerSection: some View {
        VStack(spacing: 6) {
            if let error = viewModel.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }

            if let lastRefresh = viewModel.lastRefreshDate {
                Text("Derniere mise a jour : \(relativeTime(from: lastRefresh))")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.top, 8)
    }

    // MARK: - Helpers

    private func relativeTime(from date: Date) -> String {
        let seconds = Int(Date().timeIntervalSince(date))
        if seconds < 60 { return "a l'instant" }
        let minutes = seconds / 60
        if minutes == 1 { return "il y a 1 min" }
        if minutes < 60 { return "il y a \(minutes) min" }
        let hours = minutes / 60
        if hours == 1 { return "il y a 1 h" }
        return "il y a \(hours) h"
    }
}

// MARK: - DisruptionCard

/// Carte individuelle pour une perturbation.
///
/// Design :
///   - Barre verticale coloree a gauche (orange/rouge selon severite)
///   - Chips cause/effet
///   - Titre + description (max 3 lignes, expandable)
///   - Dates de validite
private struct DisruptionCard: View {

    let disruption: Disruption

    @State private var isExpanded = false

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            // Barre de severite verticale
            RoundedRectangle(cornerRadius: 2)
                .fill(severityColor)
                .frame(width: 3)
                .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 8) {
                // Chips cause / effet
                chipsRow

                // Titre
                Text(disruption.title)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)

                // Description (expandable)
                if !disruption.summary.isEmpty {
                    Text(disruption.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(isExpanded ? nil : 3)
                        .fixedSize(horizontal: false, vertical: true)
                        .onTapGesture {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                isExpanded.toggle()
                            }
                        }
                }

                // Dates
                dateRow
            }
            .padding(.leading, 10)
            .padding(.vertical, 4)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 12))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(cardAccessibilityLabel)
    }

    private var cardAccessibilityLabel: String {
        var parts: [String] = []
        if let cause = disruption.cause, !cause.isEmpty { parts.append(cause) }
        parts.append(disruption.title)
        if !disruption.summary.isEmpty { parts.append(disruption.summary) }
        if disruption.isUpcoming {
            parts.append("A partir du \(formatDate(disruption.startDate))")
        } else if let endDate = disruption.endDate {
            parts.append("Jusqu'au \(formatDate(endDate))")
        } else {
            parts.append("Durée indéterminée")
        }
        return parts.joined(separator: ". ")
    }

    // MARK: - Chips

    @ViewBuilder
    private var chipsRow: some View {
        let hasCause = disruption.cause != nil && !disruption.cause!.isEmpty
        let hasEffect = disruption.effect != nil && !disruption.effect!.isEmpty

        if hasCause || hasEffect {
            HStack(spacing: 6) {
                if let cause = disruption.cause, !cause.isEmpty {
                    chipView(text: cause, color: severityColor)
                }
                if let effect = disruption.effect, !effect.isEmpty {
                    chipView(text: effect, color: .secondary)
                }
            }
        }
    }

    private func chipView(text: String, color: Color) -> some View {
        Text(text.uppercased())
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule())
    }

    // MARK: - Dates

    private var dateRow: some View {
        HStack {
            Spacer()
            Group {
                if disruption.isUpcoming {
                    Text("A partir du \(formatDate(disruption.startDate))")
                } else if let endDate = disruption.endDate {
                    Text("Jusqu'au \(formatDate(endDate))")
                } else {
                    Text("Duree indeterminee")
                }
            }
            .font(.caption2)
            .foregroundStyle(.tertiary)
        }
    }

    // MARK: - Helpers

    private var severityColor: Color {
        switch disruption.severity {
        case .normal:      return .green
        case .disrupted:   return .orange
        case .interrupted: return .red
        }
    }

    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "dd/MM 'a' HH:mm"
        formatter.locale = Locale(identifier: "fr_FR")
        return formatter.string(from: date)
    }
}

// MARK: - Preview

#Preview {
    DisruptionsView(subscription: Subscription(
        lineId: "IDFM:C01742",
        fromStopId: nil,
        toStopId: nil,
        fromStopName: nil,
        toStopName: nil,
        displayOrder: 0
    ))
    .modelContainer(for: [Disruption.self, Subscription.self, Line.self])
}
