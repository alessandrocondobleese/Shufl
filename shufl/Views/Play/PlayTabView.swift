import SwiftUI
import UIKit

struct PlayTabView: View {
    @Environment(LiveMatchEngine.self) private var liveMatch

    @State private var showingFinishSheet = false

    var body: some View {
        Group {
            if liveMatch.isMatchActive {
                switch liveMatch.mode {
                case .soloCopilot:
                    SoloCopilotView(onEndMatch: { showingFinishSheet = true })
                case .tabletop2P:
                    TabletopTwoPlayerView(onEndMatch: { showingFinishSheet = true })
                }
            } else {
                PlaySetupView()
            }
        }
        .sheet(isPresented: $showingFinishSheet) {
            FinishMatchSheet()
        }
        .task(id: liveMatch.isMatchActive) {
            UIApplication.shared.isIdleTimerDisabled = liveMatch.isMatchActive
            guard liveMatch.isMatchActive else { return }
            while !Task.isCancelled && liveMatch.isMatchActive {
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled && liveMatch.isMatchActive {
                    liveMatch.tickTimer()
                }
            }
        }
        .onDisappear {
            if !liveMatch.isMatchActive {
                UIApplication.shared.isIdleTimerDisabled = false
            }
        }
    }
}
