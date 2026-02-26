import SwiftUI

struct SettingsView: View {
    var body: some View {
        NavigationStack {
            VStack {
                Text("Paramètres")
                    .font(.title)
                Text("À venir")
                    .foregroundStyle(.secondary)
            }
            .navigationTitle("Paramètres")
        }
    }
}

#Preview {
    SettingsView()
}
