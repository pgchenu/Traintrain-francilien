import SwiftUI
import SwiftData

struct HomeView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Subscription.displayOrder) private var subscriptions: [Subscription]
    @State private var showAddLine = false
    @State private var showSettings = false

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
                NavigationLink {
                    LineDetailView(subscription: subscription)
                } label: {
                    SubscriptionRowView(subscription: subscription)
                }
            }
            .onDelete(perform: deleteSubscriptions)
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
        .modelContainer(for: [Subscription.self, Line.self], inMemory: true)
}
