import SwiftUI

struct TabletopTwoPlayerView: View {
    @Environment(LiveMatchEngine.self) private var liveMatch

    let onEndMatch: () -> Void

    @State private var hapticCounter = 0
    @State private var showOpponentBasePicker = false
    @State private var showYourBasePicker = false

    var body: some View {
        VStack(spacing: 0) {
            // Top Half — Rotated 180° for Opponent sitting across the table (no system Menu popovers inside!)
            playerHalf(
                title: liveMatch.opponentArchetype.isEmpty ? "Opponent" : liveMatch.opponentArchetype,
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
                title: liveMatch.selectedDeckName.isEmpty ? "You" : liveMatch.selectedDeckName,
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
    }

    private var centerControlBar: some View {
        HStack(spacing: 6) {
            Button("Finish") {
                onEndMatch()
            }
            .font(.caption.weight(.bold))
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .foregroundStyle(.white)
            .background(Color.red, in: Capsule())
            .buttonStyle(.plain)

            Text(liveMatch.activeTurnLabel)
                .font(.caption.weight(.bold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    (liveMatch.isYourTurn ? Color.blue : Color.red).opacity(0.16),
                    in: Capsule()
                )
                .foregroundStyle(liveMatch.isYourTurn ? Color.blue : Color.red)
                .contentTransition(.numericText())

            Button {
                liveMatch.toggleTimer()
                hapticCounter += 1
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: liveMatch.isTimerRunning ? "pause.fill" : "play.fill")
                        .font(.caption2)
                    Text(liveMatch.formattedTimer)
                        .font(.caption.weight(.bold).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .contentTransition(.numericText())
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .foregroundStyle(liveMatch.isOvertime ? Color.red : (liveMatch.isLowTime ? Color.orange : Color.primary))
                .background(Color.secondary.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(liveMatch.isTimerRunning ? "Pause round timer" : "Resume round timer")

            if liveMatch.isOvertime {
                Text("Extra T\(liveMatch.overtimeExtraTurn)")
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(.red)
            }

            Menu {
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
                    .frame(width: 30, height: 30)
            }
            .accessibilityLabel("Match options and timer")

            Spacer(minLength: 2)

            Button {
                liveMatch.undoLastAction()
                hapticCounter += 1
            } label: {
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .font(.title3)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .foregroundStyle(liveMatch.canUndo ? Color.primary : Color.secondary.opacity(0.3))
            .disabled(!liveMatch.canUndo)
            .accessibilityLabel("Undo last action")

            Button {
                liveMatch.endTurn()
                hapticCounter += 1
            } label: {
                Label("End Turn", systemImage: "forward.fill")
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .foregroundStyle(.white)
                    .background(Color.accentColor, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(minHeight: 44)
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
                        Text("ACTIVE")
                            .font(.caption2.weight(.heavy))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(tint.opacity(0.2), in: Capsule())
                            .foregroundStyle(tint)
                    }

                    Spacer()

                    Text("Lv. \(board.effectiveLevel)")
                        .font(.headline.monospacedDigit())
                        .contentTransition(.numericText())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .foregroundStyle(.white)
                        .background(tint, in: Capsule())
                }

                // Shields 6-Pip Strip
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
                                .frame(maxWidth: .infinity, minHeight: 38)
                                .foregroundStyle(isIntact ? tint : Color.secondary.opacity(0.3))
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(isIntact ? tint.opacity(0.15) : Color.secondary.opacity(0.06))
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(isYou ? "Your" : "Opponent") Shield \(idx)")
                        .accessibilityValue(isIntact ? "Intact" : "Broken")
                    }
                    if board.shields > 6 {
                        Text("+\(board.shields - 6)")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(tint)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .background(tint.opacity(0.16), in: Capsule())
                    }
                }

                // Inline Rotated Base Preset Picker (replaces upside-down system Menu!)
                if showBasePicker.wrappedValue {
                    inlineBasePresetStrip(isYou: isYou, isPresented: showBasePicker)
                }

                // Base HP + Resources/EX Boxes
                HStack(spacing: 10) {
                    // Base Box
                    VStack(spacing: 6) {
                        Button {
                            withAnimation(.snappy(duration: 0.2)) {
                                showBasePicker.wrappedValue.toggle()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(board.baseName ?? "No Base")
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
                        .accessibilityLabel("Choose \(isYou ? "your" : "opponent") Base")

                        HStack(spacing: 10) {
                            Button {
                                liveMatch.adjustBaseHP(forYou: isYou, delta: -1)
                                hapticCounter += 1
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .font(.title2)
                                    .frame(width: 36, height: 36)
                                    .foregroundStyle(board.baseHP > 0 ? Color.red : Color.secondary.opacity(0.25))
                            }
                            .buttonStyle(.plain)
                            .disabled(board.baseHP == 0)
                            .accessibilityLabel("Decrease Base HP by 1")

                            Text("\(board.baseHP)")
                                .font(.title2.weight(.bold).monospacedDigit())
                                .contentTransition(.numericText())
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
                                    .frame(width: 36, height: 36)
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
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .foregroundStyle(.red)
                                    .background(Color.red.opacity(0.12), in: Capsule())
                                    .buttonStyle(.plain)
                                }
                                Button("Break") {
                                    liveMatch.breakBase(forYou: isYou)
                                    hapticCounter += 1
                                }
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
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
                        HStack(spacing: 6) {
                            Text("Res \(board.activeResources)/\(board.resources)")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .contentTransition(.numericText())

                            Spacer(minLength: 2)

                            // EX Resource 0...5 Counter
                            HStack(spacing: 4) {
                                Button {
                                    liveMatch.adjustEXResources(forYou: isYou, delta: -1)
                                    hapticCounter += 1
                                } label: {
                                    Image(systemName: "minus")
                                        .font(.caption2.weight(.bold))
                                        .frame(width: 24, height: 24)
                                }
                                .buttonStyle(.plain)
                                .disabled(board.exResources == 0)
                                .accessibilityLabel("Spend 1 EX Resource")

                                Text("EX \(board.exResources)")
                                    .font(.caption2.weight(.bold).monospacedDigit())
                                    .contentTransition(.numericText())

                                Button {
                                    liveMatch.adjustEXResources(forYou: isYou, delta: 1)
                                    hapticCounter += 1
                                } label: {
                                    Image(systemName: "plus")
                                        .font(.caption2.weight(.bold))
                                        .frame(width: 24, height: 24)
                                }
                                .buttonStyle(.plain)
                                .disabled(board.exResources >= PlayerBoardState.maxEXResources)
                                .accessibilityLabel("Add 1 EX Resource")
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .foregroundStyle(board.hasEXResource ? Color.white : Color.secondary)
                            .background(
                                Capsule().fill(board.hasEXResource ? Color.orange : Color.secondary.opacity(0.16))
                            )
                        }

                        HStack(spacing: 10) {
                            Button {
                                liveMatch.adjustResources(forYou: isYou, delta: -1)
                                hapticCounter += 1
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .font(.title2)
                                    .frame(width: 36, height: 36)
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
                                    .frame(width: 36, height: 36)
                                    .foregroundStyle(.green)
                            }
                            .buttonStyle(.plain)
                            .disabled(board.resources >= PlayerBoardState.maxResources)
                            .accessibilityLabel("Increase total resources")
                        }

                        // Open / Rested tap buttons
                        HStack(spacing: 6) {
                            Button("Rest -1") {
                                liveMatch.adjustActiveResources(forYou: isYou, delta: -1)
                                hapticCounter += 1
                            }
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .foregroundStyle(board.activeResources > 0 ? Color.primary : Color.secondary)
                            .background(Color.secondary.opacity(0.14), in: Capsule())
                            .buttonStyle(.plain)
                            .disabled(board.activeResources == 0)

                            Button("Active +1") {
                                liveMatch.adjustActiveResources(forYou: isYou, delta: 1)
                                hapticCounter += 1
                            }
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .foregroundStyle(board.activeResources < board.resources ? Color.green : Color.secondary)
                            .background(Color.green.opacity(0.12), in: Capsule())
                            .buttonStyle(.plain)
                            .disabled(board.activeResources >= board.resources)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(10)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
            .padding(12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(tint.opacity(isActiveTurn ? 0.09 : 0.03))
        .overlay(
            Rectangle()
                .strokeBorder(isActiveTurn ? tint.opacity(0.55) : Color.clear, lineWidth: 2)
        )
    }

    private func inlineBasePresetStrip(isYou: Bool, isPresented: Binding<Bool>) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                presetBaseButton(title: "EX Base (3)", isYou: isYou, name: PlayerBoardState.exBaseName, hp: 3, isPresented: isPresented)
                ForEach([2, 4, 5, 6, 7], id: \.self) { hp in
                    presetBaseButton(title: "Base \(hp) HP", isYou: isYou, name: "Base", hp: hp, isPresented: isPresented)
                }
                if isYou {
                    ForEach(liveMatch.deckBases) { base in
                        presetBaseButton(title: "\(base.name) (\(base.hp))", isYou: true, name: base.name, hp: max(base.hp, 1), isPresented: isPresented)
                    }
                }
                Button("No Base") {
                    liveMatch.breakBase(forYou: isYou)
                    isPresented.wrappedValue = false
                    hapticCounter += 1
                }
                .font(.caption2.weight(.bold))
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .foregroundStyle(.red)
                .background(Color.red.opacity(0.14), in: Capsule())
                .buttonStyle(.plain)
            }
        }
    }

    private func presetBaseButton(
        title: String,
        isYou: Bool,
        name: String,
        hp: Int,
        isPresented: Binding<Bool>
    ) -> some View {
        Button(title) {
            liveMatch.deployBase(forYou: isYou, name: name, hp: hp)
            isPresented.wrappedValue = false
            hapticCounter += 1
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .foregroundStyle(.teal)
        .background(Color.teal.opacity(0.14), in: Capsule())
        .buttonStyle(.plain)
    }
}
