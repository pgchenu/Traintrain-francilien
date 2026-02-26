import SwiftUI

struct DisruptionsView: View {
    var body: some View {
        NavigationStack {
            VStack {
                Text("Perturbations")
                    .font(.title)
                Text("Aucune perturbation signalée")
                    .foregroundStyle(.secondary)
            }
            .navigationTitle("Perturbations")
        }
    }
}

#Preview {
    DisruptionsView()
}
