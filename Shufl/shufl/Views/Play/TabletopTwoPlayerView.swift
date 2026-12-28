import SwiftUI

struct TabletopTwoPlayerView: View {
    @Environment(LiveMatchEngine.self) private var liveMatch
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let onEndMatch: () -> Void
    var onLeaveLive: (() -> Void)? = nil

    @State private var hapticCounter = 0
    @State private var heavyHapticCounter = 0
    @State private var warningHapticCounter = 0
    @State private var showOpponentBasePicker = false
    @State private var showYourBasePicker = false
    @State private var deployBaseTakesShield = true

    var body: some View {
        VStack(spacing: 0) {
            // Top Half — Rotated 180° for Opponent sitting across the table (no system Menu popovers inside!)
            playerHalf(
                title: liveMatch.opponentArchetype.isEmpty ? String(localized: "Opponent") : liveMatch.opponentArchetype,
                board: liveMatch.opponentBoard,
                isYou: false,
                isActiveTurn: !liveMatch.isYourTurn,
                isGoingFirst: !liveMatch.goingFirst,
                tint: .red,
                showBasePicker: $showOpponentBasePicker
            )
            .rotationEffect(.degrees(180))

            // Center Control Strip
            centerControlBar

            // Bottom Half — Upright for You
            playerHalf(
                title: liveMatch.selectedDeckName.isEmpty ? String(localized: "You") : liveMatch.selectedDeckName,
                board: liveMatch.yourBoard,
                isYou: true,
                isActiveTurn: liveMatch.isYourTurn,
                isGoingFirst: liveMatch.goingFirst,
                tint: .blue,
                showBasePicker: $showYourBasePicker
            )
        }
        .navigationBarHidden(true)
        .sensoryFeedback(.impact(weight: .light), trigger: hapticCounter)
        .sensoryFeedback(.impact(weight: .medium), trigger: heavyHapticCounter)
        .sensoryFeedback(.warning, trigger: warningHapticCounter)
        .onChange(of: liveMatch.isOvertime) {
            if liveMatch.isOvertime { warningHapticCounter += 1 }
        }
        .onChange(of: liveMatch.yourBoard.shields) {
            if liveMatch.yourBoard.shields == 0 { warningHapticCounter += 1 }
        }
        .onChange(of: liveMatch.opponentBoard.shields) {
            if liveMatch.opponentBoard.shields == 0 { warningHapticCounter += 1 }
        }
    }

    private var centerControlBar: some View {
        HStack(spacing: 6) {
            Button("Finish") {
                onEndMatch()
            }
            .font(.caption.weight(.bold))
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .controlSize(.small)

            // Combined Turn + Timer compact pill prevents 375pt horizontal overflow
            Button {
                liveMatch.toggleTimer()
                hapticCounter += 1
            } label: {
                VStack(spacing: 1) {
                    HStack(spacing: 4) {
                        Text(liveMatch.activeTurnLabel)
                            .foregroundStyle(liveMatch.isYourTurn ? Color.blue : Color.red)
                        if liveMatch.isOvertime {
                            Text("· Extra T\(liveMatch.overtimeExtraTurn)")
                                .foregroundStyle(.red)
                        }
                    }
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .lineLimit(1)

                    HStack(spacing: 3) {
                        Image(systemName: liveMatch.isTimerRunning ? "pause.fill" : "play.fill")
                            .font(.caption2)
                        Text(liveMatch.formattedTimer)
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .accessibleNumericTransition()
                        if liveMatch.isOvertime {
                            Text("· Tiebreak \(liveMatch.yourBoard.shieldAndBaseCount)–\(liveMatch.opponentBoard.shieldAndBaseCount)")
                                .font(.caption2.weight(.bold).monospacedDigit())
                        }
                    }
                    .foregroundStyle(liveMatch.isOvertime ? Color.red : (liveMatch.isLowTime ? Color.orange : Color.secondary))
                    .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color.secondary.opacity(0.13), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(liveMatch.isTimerRunning ? "Pause round timer" : "Resume round timer")

            Menu {
                if let onLeaveLive {
                    Button {
                        onLeaveLive()
                    } label: {
                        Label("Switch to Decks (Keep Match Live)", systemImage: "rectangle.stack")
                    }
                    Divider()
                }
                Toggle("Took Mulligan", isOn: Bindable(liveMatch).didMulligan)
                if liveMatch.isTimerEnabled {
                    Divider()
                    Button("Timer +1 min") { liveMatch.adjustTimer(deltaSeconds: 60) }
                    Button("Timer +5 min") { liveMatch.adjustTimer(deltaSeconds: 300) }
                    Button("Timer -1 min") { liveMatch.adjustTimer(deltaSeconds: -60) }
                }
            } label: {
                Image(systemName: liveMatch.didMulligan ? "ellipsis.circle.fill" : "ellipsis.circle")
                    .font(.body)
                    .foregroundStyle(liveMatch.didMulligan ? Color.orange : Color.secondary)
                    .frame(minWidth: 36, minHeight: 36)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Match options and timer")

            Spacer(minLength: 2)

            Button {
                liveMatch.undoLastAction()
                hapticCounter += 1
            } label: {
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .font(.title3)
                    .frame(minWidth: 36, minHeight: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(liveMatch.canUndo ? Color.primary : Color.secondary.opacity(0.3))
            .disabled(!liveMatch.canUndo)
            .accessibilityLabel("Undo last action")

            Button {
                liveMatch.endTurn()
                heavyHapticCounter += 1
            } label: {
                Label("End Turn", systemImage: "forward.fill")
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
            }
            .buttonStyle(.borderedProminent)
            .tint(liveMatch.isYourTurn ? .blue : .red)
            .controlSize(.regular)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(minHeight: 48)
        .background(.bar)
    }

    private func playerHalf(
        title: String,
        board: PlayerBoardState,
        isYou: Bool,
        isActiveTurn: Bool,
        isGoingFirst: Bool,
        tint: Color,
        showBasePicker: Binding<Bool>
    ) -> some View {
        ScrollView {
            VStack(spacing: 10) {
                // Header row
                HStack(spacing: 6) {
                    Text(title)
                        .font(.headline)
                        .lineLimit(1)

                    Text(isGoingFirst ? "1st" : "2nd")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.15), in: Capsule())
                        .foregroundStyle(.secondary)

                    if isActiveTurn {
                        Text("YOUR TURN")
                            .font(.caption2.weight(.heavy))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(tint.opacity(0.2), in: Capsule())
                            .foregroundStyle(tint)
                    }

                    Spacer()

                    Text("Lv.\(board.effectiveLevel)")
                        .font(.headline.monospacedDigit())
                        .accessibleNumericTransition()
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .foregroundStyle(.white)
                        .background(tint, in: Capsule())
                }

                // Shields 6-Pip Strip (+ extra 7–8 Shields support)
                HStack(spacing: 6) {
                    ForEach(1...6, id: \.self) { idx in
                        let isIntact = idx <= board.shields
                        Button {
                            if idx == board.shields {
                                liveMatch.setShields(forYou: isYou, count: idx - 1)
                            } else {
                                liveMatch.setShields(forYou: isYou, count: idx)
                            }
                            hapticCounter += 1
                        } label: {
                            Image(systemName: isIntact ? "shield.fill" : "shield")
                                .font(.title3)
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .foregroundStyle(isIntact ? tint : Color.secondary.opacity(0.3))
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(isIntact ? tint.opacity(0.15) : Color.secondary.opacity(0.06))
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(isYou ? String(localized: "Your Shield \(idx)") : String(localized: "Opponent Shield \(idx)"))
                        .accessibilityValue(isIntact ? String(localized: "Intact") : String(localized: "Broken"))
                    }
                    if board.shields > 6 {
                        Button {
                            liveMatch.adjustShields(forYou: isYou, delta: -1)
                            hapticCounter += 1
                        } label: {
                            Text("+\(board.shields - 6)")
                                .font(.caption.weight(.bold).monospacedDigit())
                                .frame(minWidth: 32, minHeight: 40)
                                .foregroundStyle(.white)
                                .background(tint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove 1 extra Shield")
                    }
                    if board.shields >= 6 && board.shields < PlayerBoardState.maxShields {
                        Button {
                            liveMatch.adjustShields(forYou: isYou, delta: 1)
                            hapticCounter += 1
                        } label: {
                            Image(systemName: "plus")
                                .font(.caption.weight(.bold))
                                .frame(width: 32, height: 40)
                                .foregroundStyle(tint)
                                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Add 1 extra Shield (up to 8)")
                    }
                }

                // Base HP + Resources/EX Boxes (inline rotated Base picker overlays cleanly without causing 180° scroll!)
                HStack(spacing: 10) {
                    // Base Box
                    VStack(spacing: 6) {
                        Button {
                            withReducedMotionAwareAnimation(reduceMotion, .snappy(duration: 0.2)) {
                                showBasePicker.wrappedValue.toggle()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(board.baseName ?? String(localized: "No Base"))
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                Image(systemName: showBasePicker.wrappedValue ? "chevron.up" : "chevron.down")
                                    .font(.caption2.weight(.bold))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .foregroundStyle(board.hasActiveBase ? Color.teal : Color.secondary)
                            .background(
                                (board.hasActiveBase ? Color.teal : Color.secondary).opacity(0.14),
                                in: Capsule()
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(isYou ? String(localized: "Choose your Base") : String(localized: "Choose opponent Base"))

                        HStack(spacing: 8) {
                            Button {
                                liveMatch.adjustBaseHP(forYou: isYou, delta: -1)
                                hapticCounter += 1
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .font(.title2)
                                    .frame(width: 40, height: 40)
                                    .contentShape(Rectangle())
                                    .foregroundStyle(board.baseHP > 0 ? Color.red : Color.secondary.opacity(0.25))
                            }
                            .buttonStyle(.plain)
                            .disabled(board.baseHP == 0)
                            .accessibilityLabel("Decrease Base HP by 1")

                            Text("\(board.baseHP)")
                                .font(.title2.weight(.bold).monospacedDigit())
                                .accessibleNumericTransition()
                                .frame(minWidth: 26)

                            Button {
                                if board.hasActiveBase {
                                    liveMatch.adjustBaseHP(forYou: isYou, delta: 1)
                                } else {
                                    liveMatch.deployBase(forYou: isYou, name: PlayerBoardState.exBaseName, hp: PlayerBoardState.exBaseHP)
                                }
                                hapticCounter += 1
                            } label: {
                                Image(systemName: "plus.circle.fill")
                                    .font(.title2)
                                    .frame(width: 40, height: 40)
                                    .contentShape(Rectangle())
                                    .foregroundStyle(.teal)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Increase Base HP by 1")
                        }

                        // Quick Damage Chips (-2, -3, Break)
                        if board.hasActiveBase {
                            HStack(spacing: 6) {
                                ForEach([-2, -3], id: \.self) { dmg in
                                    Button("\(dmg)") {
                                        liveMatch.adjustBaseHP(forYou: isYou, delta: dmg)
                                        hapticCounter += 1
                                    }
                                    .font(.caption2.weight(.bold).monospacedDigit())
                                    .frame(minWidth: 34, minHeight: 34)
                                    .foregroundStyle(.red)
                                    .background(Color.red.opacity(0.12), in: Capsule())
                                    .buttonStyle(.plain)
                                }
                                Button("Break") {
                                    liveMatch.breakBase(forYou: isYou)
                                    heavyHapticCounter += 1
                                }
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 10)
                                .frame(minHeight: 34)
                                .foregroundStyle(.secondary)
                                .background(Color.secondary.opacity(0.14), in: Capsule())
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(10)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                    // Resources (Open / Total) + EX (0-5) Box
                    VStack(spacing: 6) {
                        HStack(spacing: 4) {
                            Text("Active \(board.activeResources)/\(board.resources)")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .contentTransition(.numericText())
                            Spacer(minLength: 2)
                            Text("EX \(board.exResources)")
                                .font(.caption2.weight(.bold).monospacedDigit())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .foregroundStyle(board.hasEXResource ? Color.white : Color.secondary)
                                .background(
                                    Capsule().fill(board.hasEXResource ? Color.orange : Color.secondary.opacity(0.16))
                                )
                        }

                        HStack(spacing: 8) {
                            Button {
                                liveMatch.adjustResources(forYou: isYou, delta: -1)
                                hapticCounter += 1
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .font(.title2)
                                    .frame(width: 40, height: 40)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .disabled(board.resources == 0)
                            .accessibilityLabel("Decrease total resources")

                            Text("\(board.resources)")
                                .font(.title2.weight(.bold).monospacedDigit())
                                .contentTransition(.numericText())
                                .frame(minWidth: 26)

                            Button {
                                liveMatch.adjustResources(forYou: isYou, delta: 1)
                                hapticCounter += 1
                            } label: {
                                Image(systemName: "plus.circle.fill")
                                    .font(.title2)
                                    .frame(width: 40, height: 40)
                                    .foregroundStyle(.green)
                            }
                            .buttonStyle(.plain)
                            .disabled(board.resources >= PlayerBoardState.maxResources)
                            .accessibilityLabel("Increase total resources")
                        }

                        // Open / Rested + EX Resource large touch targets (>= 40pt)
                        HStack(spacing: 6) {
                            Button("Rest -1") {
                                liveMatch.adjustActiveResources(forYou: isYou, delta: -1)
                                hapticCounter += 1
                            }
                            .font(.caption2.weight(.semibold))
                            .frame(minHeight: 38)
                            .padding(.horizontal, 8)
                            .foregroundStyle(board.activeResources > 0 ? Color.primary : Color.secondary)
                            .background(Color.secondary.opacity(0.14), in: Capsule())
                            .buttonStyle(.plain)
                            .disabled(board.activeResources == 0)

                            Button("Active +1") {
                                liveMatch.adjustActiveResources(forYou: isYou, delta: 1)
                                hapticCounter += 1
                            }
                            .font(.caption2.weight(.semibold))
                            .frame(minHeight: 38)
                            .padding(.horizontal, 8)
                            .foregroundStyle(board.activeResources < board.resources ? Color.green : Color.secondary)
                            .background(Color.green.opacity(0.12), in: Capsule())
                            .buttonStyle(.plain)
                            .disabled(board.activeResources >= board.resources)
                        }

                        HStack(spacing: 8) {
                            Button {
                                liveMatch.adjustEXResources(forYou: isYou, delta: -1)
                                hapticCounter += 1
                            } label: {
                                Label("EX -1", systemImage: "minus")
                                    .font(.caption2.weight(.bold))
                                    .frame(maxWidth: .infinity, minHeight: 38)
                            }
                            .buttonStyle(.bordered)
                            .tint(.orange)
                            .disabled(board.exResources == 0)
                            .accessibilityLabel("Spend 1 EX Resource")

                            Button {
                                liveMatch.adjustEXResources(forYou: isYou, delta: 1)
                                hapticCounter += 1
                            } label: {
                                Label("EX +1", systemImage: "plus")
                                    .font(.caption2.weight(.bold))
                                    .frame(maxWidth: .infinity, minHeight: 38)
                            }
                            .buttonStyle(.bordered)
                            .tint(.orange)
                            .disabled(board.exResources >= PlayerBoardState.maxEXResources)
                            .accessibilityLabel("Add 1 EX Resource")
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(10)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .overlay {
                    if showBasePicker.wrappedValue {
                        inlineBasePresetOverlay(isYou: isYou, isPresented: showBasePicker)
                    }
                }
            }
            .padding(10)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(tint.opacity(isActiveTurn ? 0.09 : 0.03))
        .overlay(
            Rectangle()
                .strokeBorder(isActiveTurn ? tint.opacity(0.55) : Color.clear, lineWidth: 2)
        )
    }

    private func inlineBasePresetOverlay(isYou: Bool, isPresented: Binding<Bool>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Deploy Base")
                        .font(.caption.weight(.bold))
                    Text("Main Deck Bases add 1 Shield to hand")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    deployBaseTakesShield.toggle()
                } label: {
                    Label(
                        deployBaseTakesShield ? "Takes 1 Shield" : "Keep Shields",
                        systemImage: deployBaseTakesShield ? "shield.lefthalf.filled" : "shield"
                    )
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .foregroundStyle(deployBaseTakesShield ? .white : .secondary)
                    .background(deployBaseTakesShield ? Color.teal : Color.secondary.opacity(0.16), in: Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    isPresented.wrappedValue = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    presetBaseButton(title: "EX Base (3)", isYou: isYou, name: PlayerBoardState.exBaseName, hp: 3, isEXBase: true, isPresented: isPresented)
                    ForEach([2, 4, 5, 6, 7], id: \.self) { hp in
                        presetBaseButton(title: "Base \(hp) HP", isYou: isYou, name: "Base", hp: hp, isEXBase: false, isPresented: isPresented)
                    }
                    if isYou {
                        ForEach(liveMatch.deckBases) { base in
                            presetBaseButton(title: "\(base.name) (\(base.hp))", isYou: true, name: base.name, hp: max(base.hp, 1), isEXBase: false, isPresented: isPresented)
                        }
                    }
                    Button("No Base") {
                        liveMatch.breakBase(forYou: isYou)
                        isPresented.wrappedValue = false
                        hapticCounter += 1
                    }
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .foregroundStyle(.red)
                    .background(Color.red.opacity(0.14), in: Capsule())
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.teal.opacity(0.4), lineWidth: 1)
        )
    }

    private func presetBaseButton(
        title: String,
        isYou: Bool,
        name: String,
        hp: Int,
        isEXBase: Bool,
        isPresented: Binding<Bool>
    ) -> some View {
        Button(title) {
            liveMatch.deployBase(
                forYou: isYou,
                name: name,
                hp: hp,
                takeShieldToHand: !isEXBase && deployBaseTakesShield
            )
            isPresented.wrappedValue = false
            hapticCounter += 1
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .foregroundStyle(.teal)
        .background(Color.teal.opacity(0.14), in: Capsule())
        .buttonStyle(.plain)
    }
}
