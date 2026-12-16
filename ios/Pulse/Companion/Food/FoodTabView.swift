import SwiftUI

/// The Food tab: intake as the main screen, a chat bubble for logging.
struct FoodTabView: View {
    @EnvironmentObject private var session: CompanionSession
    @State private var showChat = false

    var body: some View {
        DayView(embedded: true, onLog: { kind in session.pendingKind = kind; showChat = true })
            .overlay(alignment: .bottomTrailing) {
                Button { showChat = true } label: {
                    Image(systemName: "bubble.left.fill")
                        .font(.title2)
                        .frame(width: 58, height: 58)
                        .background(Color(hex: "#0a84ff"), in: Circle())
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.4), radius: 8, y: 4)
                }
                .padding(20)
                .accessibilityLabel("Log food")
            }
            .sheet(isPresented: $showChat) { FoodChatView(asSheet: true, freshStart: true).environmentObject(session) }
    }
}
