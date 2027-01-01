import Combine
import SwiftUI

/// Shown once to someone with a saved Mistral Medium model (`MistralMediumOffer`).
struct MistralMediumOfferBanner: View {
    let title: String
    let message: String
    let switchToFlash: () -> Void
    let notNow: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: "calendar.badge.exclamationmark")
                .font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            // Side by side, or stacked where large text leaves no room.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { buttons }
                VStack(alignment: .leading, spacing: 10) { buttons }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .padding()
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var buttons: some View {
        Button(String(localized: "Switch to Flash",
                      comment: "Mistral Medium notice: move saved Medium models to Mistral 5 Flash."),
               action: switchToFlash)
            .buttonStyle(.ogProminentCompact)
        Button("Not now", action: notNow)
            .buttonStyle(.bordered)
    }
}

/// Draws the offer over the tabs while it stands and nothing else holds the place.
struct MistralMediumOfferHost: ViewModifier {
    let appState: AppState
    let held: Bool
    let coveredByLaunchScreen: Bool
    @StateObject private var offer = MistralMediumOffer()

    private var showing: Bool { offer.ending != nil && !held }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if showing {
                    MistralMediumOfferBanner(title: offer.title, message: offer.message,
                                             switchToFlash: switchToFlash, notNow: { offer.notNow() })
                        .accessibilityHidden(coveredByLaunchScreen)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.25), value: showing)
            .onAppear { offer.refresh() }
            // Also when the saved models change, so a Medium removed in Settings takes the offer
            // with it, and on coming back, when a Keychain locked at launch can be read.
            .onReceive(changes) { _ in offer.refresh() }
    }

    private var changes: AnyPublisher<Notification, Never> {
        NotificationCenter.default.publisher(for: .cloudServicesChanged)
            .merge(with: NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification))
            .receive(on: DispatchQueue.main)
            .eraseToAnyPublisher()
    }

    private func switchToFlash() {
        if offer.switchToFlash() {
            appState.llmService.refreshActiveModel()
        } else {
            NoticeCenter.shared.post(String(localized: "Couldn't save the model to Keychain."),
                                     severity: .advisory, source: .app)
        }
    }
}
