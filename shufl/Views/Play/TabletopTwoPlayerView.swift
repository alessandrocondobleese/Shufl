import SwiftUI

struct TabletopTwoPlayerView: View {
    @Environment(LiveMatchEngine.self) private var liveMatch

    let onEndMatch: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            // Top Half — Rotated 180° for Opponent sitting across the table
            playerHalf(
                title: liveMatch.opponentArchetype.isEmpty ? "Opponent" : liveMatch.opponentArchetype,
                board: liveMatch.opponentBoard,
                isYou: false,
                tint: .red
            )
            .rotationEffect(.degrees(180))

            // Center Control Strip
            centerControlBar

            // Bottom Half — Upright for You
            playerHalf(
                title: liveMatch.selectedDeckName.isEmpty ? "You" : liveMatch.selectedDeckName,
                board: liveMatch.yourBoard,
                isYou: true,
                tint: .blue
            )
        }
        .navigationBarHidden(true)
    }

    private var centerControlBar: some View {
        HStack(spacing: 10) {
            Text("T\(liveMatch.turnNumber)")
                .font(.subheadline.weight(.bold).monospacedDigit())
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Color.accentColor.opacity(0.16), in: Capsule())
                .foregroundStyle(Color.accentColor)

            Button {
                liveMatch.toggleTimer()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: liveMatch.isTimerRunning ? "pause.fill" : "play.fill")
                        .font(.caption2)
                    Text(liveMatch.formattedTimer)
                        .font(.subheadline.weight(.bold).monospacedDigit())
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .foregroundStyle(liveMatch.isOvertime ? .red : (liveMatch.isLowTime ? .orange : .primary))
                .background(.secondary.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                liveMatch.undoLastAction()
            } label: {
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .font(.title3)
            }
            .buttonStyle(.plain)
            .foregroundStyle(liveMatch.canUndo ? Color.primary : Color.secondary.opacity(0.3))
            .disabled(!liveMatch.canUndo)

            Button {
                liveMatch.nextTurn()
            } label: {
                Label("Next", systemImage: "forward.fill")
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .foregroundStyle(.white)
                    .background(Color.accentColor, in: Capsule())
            }
            .buttonStyle(.plain)

            Button("End") {
                onEndMatch()
            }
            .font(.caption.weight(.bold))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .foregroundStyle(.white)
            .background(Color.red, in: Capsule())
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func playerHalf(
        title: String,
        board: PlayerBoardState,
        isYou: Bool,
        tint: Color
    ) -> some View {
        VStack(spacing: 12) {
            HStack {
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Text("Lv. \(board.effectiveLevel)")
                    .font(.headline.monospacedDigit())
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
                }
            }

            // Big Base HP + Resources + EX Resource Row
            HStack(spacing: 10) {
                // Base Box
                VStack(spacing: 6) {
                    Menu {
                        Button("EX Base (3 HP)") {
                            liveMatch.deployBase(forYou: isYou, name: PlayerBoardState.exBaseName, hp: PlayerBoardState.exBaseHP)
                        }
                        if isYou && !liveMatch.deckBases.isEmpty {
                            Divider()
                            ForEach(liveMatch.deckBases) { base in
                                Button("\(base.name) (\(base.hp) HP)") {
                                    liveMatch.deployBase(forYou: true, name: base.name, hp: max(base.hp, 1))
                                }
                            }
                        } else {
                            Button("Base (5 HP)") {
                                liveMatch.deployBase(forYou: isYou, name: "Base", hp: 5)
                            }
                            Button("Base (6 HP)") {
                                liveMatch.deployBase(forYou: isYou, name: "Base", hp: 6)
                            }
                        }
                        Divider()
                        Button("No Base", role: .destructive) {
                            liveMatch.breakBase(forYou: isYou)
                        }
                    } label: {
                        CompactMenuButtonLabel(title: board.baseName ?? "No Base", tint: .teal)
                    }

                    HStack(spacing: 12) {
                        Button {
                            liveMatch.adjustBaseHP(forYou: isYou, delta: -1)
                        } label: {
                            Image(systemName: "minus.circle.fill")
                                .font(.title2)
                                .foregroundStyle(board.baseHP > 0 ? Color.red : Color.secondary.opacity(0.25))
                        }
                        .buttonStyle(.plain)
                        .disabled(board.baseHP == 0)

                        Text("\(board.baseHP)")
                            .font(.title2.weight(.bold).monospacedDigit())
                            .frame(minWidth: 26)

                        Button {
                            if board.hasActiveBase {
                                liveMatch.adjustBaseHP(forYou: isYou, delta: 1)
                            } else {
                                liveMatch.deployBase(forYou: isYou, name: PlayerBoardState.exBaseName, hp: PlayerBoardState.exBaseHP)
                            }
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .font(.title2)
                                .foregroundStyle(.teal)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(10)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                // Resources + EX Box
                VStack(spacing: 6) {
                    HStack(spacing: 6) {
                        Text("Res")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Button {
                            liveMatch.toggleEXResource(forYou: isYou)
                        } label: {
                            Text(board.hasEXResource ? "EX ON" : "EX OFF")
                                .font(.system(size: 10, weight: .bold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .foregroundStyle(board.hasEXResource ? .white : .secondary)
                                .background(
                                    Capsule().fill(board.hasEXResource ? Color.orange : Color.secondary.opacity(0.16))
                                )
                        }
                        .buttonStyle(.plain)
                    }

                    HStack(spacing: 12) {
                        Button {
                            liveMatch.adjustResources(forYou: isYou, delta: -1)
                        } label: {
                            Image(systemName: "minus.circle.fill")
                                .font(.title2)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .disabled(board.resources == 0)

                        Text("\(board.resources)")
                            .font(.title2.weight(.bold).monospacedDigit())
                            .frame(minWidth: 26)

                        Button {
                            liveMatch.adjustResources(forYou: isYou, delta: 1)
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .font(.title2)
                                .foregroundStyle(.green)
                        }
                        .buttonStyle(.plain)
                        .disabled(board.resources >= PlayerBoardState.maxResources)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(10)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(tint.opacity(0.05))
    }
}
