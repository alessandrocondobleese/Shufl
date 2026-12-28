import SwiftUI
import UIKit

struct PlayTabView: View {
    @Environment(LiveMatchEngine.self) private var liveMatch
    @Environment(\.scenePhase) private var scenePhase

    var onSwitchTab: ((RootTabView.AppTab) -> Void)? = nil

    @State private var showingFinishSheet = false

    var body: some View {
        Group {
            if liveMatch.isMatchActive {
                switch liveMatch.mode {
                case .soloCopilot:
                    SoloCopilotView(
                        onEndMatch: { showingFinishSheet = true },
                        onLeaveLive: { onSwitchTab?(.decks) }
                    )
                case .tabletop2P:
                    TabletopTwoPlayerView(
                        onEndMatch: { showingFinishSheet = true },
                        onLeaveLive: { onSwitchTab?(.decks) }
                    )
                }
            } else {
                PlaySetupView()
            }
        }
        .toolbar(liveMatch.isMatchActive ? .hidden : .visible, for: .tabBar)
        .sheet(isPresented: $showingFinishSheet) {
            FinishMatchSheet()
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = liveMatch.isMatchActive && scenePhase == .active
            if liveMatch.isMatchActive {
                liveMatch.reconcileTimer()
            }
        }
        .onChange(of: liveMatch.isMatchActive) {
            UIApplication.shared.isIdleTimerDisabled = liveMatch.isMatchActive && scenePhase == .active
        }
        .onChange(of: scenePhase) {
            UIApplication.shared.isIdleTimerDisabled = liveMatch.isMatchActive && scenePhase == .active
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }
}
