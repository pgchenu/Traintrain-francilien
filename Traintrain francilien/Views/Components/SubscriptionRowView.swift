import SwiftUI

struct SubscriptionRowView: View {
    let subscription: Subscription
    let lineStatus: DisruptionSeverity

    var body: some View {
        HStack(spacing: 12) {
            // Badge de la ligne (couleur + nom court) avec indicateur de statut
            if let line = subscription.line {
                ZStack(alignment: .topTrailing) {
                    Text(line.shortName)
                        .font(.headline)
                        .fontWeight(.bold)
                        .foregroundStyle(Color(hex: line.textColorHex))
                        .frame(width: 44, height: 44)
                        .background(Color(hex: line.colorHex))
                        .clipShape(RoundedRectangle(cornerRadius: 10))

                    // Point de statut en overlay (sauf si normal)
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

                    // Point de statut en overlay (sauf si normal)
                    if lineStatus != .normal {
                        Circle()
                            .fill(lineStatus == .interrupted ? Color.red : Color.orange)
                            .frame(width: 8, height: 8)
                            .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                            .offset(x: 3, y: -3)
                    }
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
    }
}
