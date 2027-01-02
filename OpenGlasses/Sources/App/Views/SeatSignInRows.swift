import SwiftUI

/// Plan QB P2 — what the person can do about their own seat, under the licence: sign in again when
/// the company needs it, or bring their seat over from another phone. Draws nothing otherwise.
struct SeatSignInRows: View {
    let service: OrgEnrolmentService
    @ObservedObject private var seats = DeviceSeatService.shared
    @State private var isWorking = false
    @State private var problem: String?

    var body: some View {
        if service.offersWorkAccount, let action = seats.personalAction {
            if case .signIn(let until?) = action {
                Text("Sign in again by \(until.formatted(date: .abbreviated, time: .omitted)) to keep using Field Assist on this phone.")
                    .font(.caption)
                    .foregroundStyle(OGTheme.errorLabel)
            }
            Button {
                isWorking = true
                problem = nil
                Task { @MainActor in
                    switch action {
                    case .signIn: problem = await service.signInAgain()
                    case .moveSeat: await service.moveSeatHere()
                    }
                    isWorking = false
                }
            } label: {
                switch action {
                case .signIn: Text("Sign in with your work account")
                case .moveSeat: Text("Move My Seat Here")
                }
            }
            .buttonStyle(.borderless)
            .disabled(isWorking)
            if let problem {
                Text(verbatim: problem)
                    .font(.caption)
                    .foregroundStyle(OGTheme.errorLabel)
            }
        }
    }
}
