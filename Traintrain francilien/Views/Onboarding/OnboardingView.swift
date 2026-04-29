//
//  OnboardingView.swift
//  Traintrain francilien
//

import SwiftUI

struct OnboardingView: View {
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false
    @State private var currentPage = 0

    var body: some View {
        TabView(selection: $currentPage) {
            welcomePage
                .tag(0)
                .accessibilityLabel("Bienvenue sur Traintrain. Vos horaires de transports franciliens, en un coup d'œil.")
            featuresPage
                .tag(1)
                .accessibilityLabel("Fonctionnalités : horaires en temps réel, alertes perturbations, mode hors-ligne.")
            getStartedPage
                .tag(2)
                .accessibilityLabel("C'est parti ! Ajoutez votre première ligne pour commencer.")
        }
        .tabViewStyle(.page(indexDisplayMode: .always))
        .indexViewStyle(.page(backgroundDisplayMode: .always))
    }

    // MARK: - Step 1: Welcome

    private var welcomePage: some View {
        VStack(spacing: 24) {
            Spacer()

            Image(systemName: "tram.fill")
                .font(.system(size: 80))
                .foregroundStyle(.tint)

            Text("Bienvenue sur Traintrain")
                .font(.largeTitle)
                .fontWeight(.bold)
                .multilineTextAlignment(.center)

            Text("Vos horaires de transports franciliens, en un coup d'œil.")
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            Spacer()

            nextButton {
                withAnimation {
                    currentPage = 1
                }
            }

            Spacer()
                .frame(height: 40)
        }
        .padding()
    }

    // MARK: - Step 2: Features

    private var featuresPage: some View {
        VStack(spacing: 24) {
            Spacer()

            VStack(alignment: .leading, spacing: 28) {
                featureRow(
                    icon: "clock.fill",
                    title: "Horaires en temps réel",
                    subtitle: "Consultez les prochains départs de vos lignes."
                )
                featureRow(
                    icon: "bell.badge.fill",
                    title: "Alertes perturbations",
                    subtitle: "Soyez prévenu des retards et interruptions."
                )
                featureRow(
                    icon: "wifi.slash",
                    title: "Mode hors-ligne",
                    subtitle: "Vos horaires restent disponibles sans internet."
                )
            }
            .padding(.horizontal, 24)

            Spacer()

            nextButton {
                withAnimation {
                    currentPage = 2
                }
            }

            Spacer()
                .frame(height: 40)
        }
        .padding()
    }

    // MARK: - Step 3: Get Started

    private var getStartedPage: some View {
        VStack(spacing: 24) {
            Spacer()

            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 80))
                .foregroundStyle(.green)

            Text("C'est parti !")
                .font(.largeTitle)
                .fontWeight(.bold)
                .multilineTextAlignment(.center)

            Text("Ajoutez votre première ligne pour commencer.")
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            Spacer()

            Button {
                hasCompletedOnboarding = true
            } label: {
                Text("Commencer")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.horizontal, 40)

            Spacer()
                .frame(height: 40)
        }
        .padding()
    }

    // MARK: - Components

    private func featureRow(icon: String, title: String, subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 36, height: 36)

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func nextButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text("Suivant")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .padding(.horizontal, 40)
    }
}

#Preview {
    OnboardingView()
}
