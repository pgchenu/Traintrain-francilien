import SwiftUI

struct SubscriptionRowView: View {
    let subscription: Subscription
    let lineStatus: DisruptionSeverity

    var body: some View {
        HStack(spacing: 12) {
            // Badge avec picto officiel IDFM + indicateur de statut
            ZStack(alignment: .topTrailing) {
                if let line = subscription.line {
                    LinePictoView(line: line, size: 44)
                } else {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(.gray.opacity(0.3))
                        .frame(width: 44, height: 44)
                }

                // Point de statut en overlay (sauf si normal)
                if lineStatus != .normal {
                    Circle()
                        .fill(lineStatus == .interrupted ? Color.red : Color.orange)
                        .frame(width: 8, height: 8)
                        .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                        .offset(x: 3, y: -3)
                }
            }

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

            // Placeholder horaires — rempli en Phase 2
            VStack(alignment: .trailing, spacing: 2) {
                Text("--:--")
                    .font(.headline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Text("--:--")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(subscriptionAccessibilityLabel)
    }

    private var subscriptionAccessibilityLabel: String {
        let lineName = subscription.line?.name ?? "Ligne inconnue"
        let segment: String
        if let from = subscription.fromStopName, let to = subscription.toStopName {
            segment = "de \(from) vers \(to)"
        } else {
            segment = "toute la ligne"
        }
        let status: String
        switch lineStatus {
        case .normal: status = ""
        case .disrupted: status = ", service perturbé"
        case .interrupted: status = ", service interrompu"
        }
        return "\(lineName), \(segment)\(status)"
    }
}
