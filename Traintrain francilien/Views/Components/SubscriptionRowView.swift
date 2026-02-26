import SwiftUI

struct SubscriptionRowView: View {
    let subscription: Subscription

    var body: some View {
        HStack(spacing: 12) {
            // Badge de la ligne (couleur + nom court)
            if let line = subscription.line {
                Text(line.shortName)
                    .font(.headline)
                    .fontWeight(.bold)
                    .foregroundStyle(Color(hex: line.textColorHex))
                    .frame(width: 44, height: 44)
                    .background(Color(hex: line.colorHex))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            } else {
                RoundedRectangle(cornerRadius: 10)
                    .fill(.gray.opacity(0.3))
                    .frame(width: 44, height: 44)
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
