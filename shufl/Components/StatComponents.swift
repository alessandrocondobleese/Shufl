import SwiftUI

struct InfoPopoverButton: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let title: LocalizedStringKey
    let message: LocalizedStringKey

    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Image(systemName: "questionmark.circle")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(minWidth: 36, minHeight: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .popover(isPresented: $isPresented) {
            Group {
                if horizontalSizeClass == .compact {
                    ScrollView {
                        popoverContent
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                } else {
                    popoverContent
                        .frame(width: 340, alignment: .topLeading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .presentationCompactAdaptation(.sheet)
        }
    }

    private var popoverContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Label(title, systemImage: "info.circle.fill")
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button {
                    isPresented = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }

            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
    }
}

struct ColorPip: View {
    let color: GundamColor
    var size: CGFloat = 12
    var showCode: Bool = false

    var body: some View {
        ZStack {
            Circle()
                .fill(color.swiftUIColor)
                .overlay(
                    Circle()
                        .strokeBorder(color.contrastStrokeColor, lineWidth: color == .white ? 1.25 : 0.85)
                )
            if showCode {
                Text(color.shortCode)
                    .font(.caption2.weight(.black))
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(color.badgeForeground)
            }
        }
        .frame(width: showCode ? max(size, 18) : size, height: showCode ? max(size, 18) : size)
        .accessibilityHidden(true)
    }
}

struct ColorPipStack: View {
    let colors: [GundamColor]
    var pipSize: CGFloat = 14
    var showCodes: Bool = true

    var body: some View {
        HStack(spacing: 4) {
            if colors.isEmpty {
                Circle()
                    .fill(.secondary.opacity(0.4))
                    .frame(width: pipSize, height: pipSize)
            } else {
                ForEach(colors) { color in
                    ColorPip(color: color, size: pipSize, showCode: showCodes && pipSize >= 14)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(colors.isEmpty ? String(localized: "Colorless") : colors.map(\.localizedName).joined(separator: ", "))
    }
}

struct ValidityBadge: View {
    let report: DeckValidationReport
    var showsDisclosureIndicator: Bool = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: report.isTournamentLegal ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.caption2)
            Text(report.statusSummary)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
            if showsDisclosureIndicator && !report.issues.isEmpty {
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .foregroundStyle(report.isTournamentLegal ? .green : .orange)
        .background(
            Capsule()
                .fill((report.isTournamentLegal ? Color.green : Color.orange).opacity(0.14))
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Deck status: \(report.statusSummary)")
    }
}

struct StatMetricTile: View {
    enum SurfaceStyle {
        case card
        case nested
    }

    let title: LocalizedStringKey
    let value: String
    var subtitle: String? = nil
    var tint: Color = .primary
    var surface: SurfaceStyle = .card
    var subtitleLineLimit: Int? = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(value)
                .font(.title3.weight(.bold).monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            if let subtitle {
                Text(subtitle)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(subtitleLineLimit)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(12)
        .background(
            surface == .card
                ? AnyShapeStyle(.regularMaterial)
                : AnyShapeStyle(Color.primary.opacity(0.05)),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(surface == .nested ? Color.primary.opacity(0.08) : Color.clear, lineWidth: 0.75)
        )
        .accessibilityElement(children: .combine)
    }
}

/// Unified accessible chip button with consistent height, padding, selection traits, and visual hierarchy.
struct ShuflChipButton: View {
    let title: String
    var systemImage: String? = nil
    let isSelected: Bool
    var tint: Color = .accentColor
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.caption2.weight(.semibold))
                }
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .frame(minHeight: 32)
            .foregroundStyle(isSelected ? .white : .primary)
            .background(
                isSelected ? AnyShapeStyle(tint) : AnyShapeStyle(Color.secondary.opacity(0.12)),
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct CardBadgePill: View {
    let label: String
    var tint: Color = .secondary

    var body: some View {
        Text(label)
            .font(.caption2.weight(.semibold).monospacedDigit())
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(tint)
            .background(tint.opacity(0.14), in: Capsule())
    }
}

struct CompactMenuButtonLabel: View {
    let title: String
    var tint: Color = .accentColor

    var body: some View {
        HStack(spacing: 5) {
            Text(title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .truncationMode(.tail)
            Image(systemName: "chevron.up.chevron.down")
                .font(.caption2.weight(.semibold))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .foregroundStyle(tint)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct CardQuickStatsRow: View {
    let card: Card

    var body: some View {
        WrappingChipLayout(spacing: 5, lineSpacing: 4) {
            if let color = card.color {
                Circle()
                    .fill(color.swiftUIColor)
                    .overlay(Circle().strokeBorder(.primary.opacity(0.25), lineWidth: 0.75))
                    .frame(width: 9, height: 9)
                    .padding(.vertical, 4)
            }
            if !card.isResourceLike && !card.isUnitToken && !card.isEXBase {
                CardBadgePill(label: "Lv.\(card.level)", tint: .secondary)
                CardBadgePill(label: "C\(card.cost)", tint: .blue)
            }
            if card.isDualPilotCommand {
                CardBadgePill(label: "Pilot/Cmd", tint: .purple)
            }
            if let stat = card.compactStatLabel {
                CardBadgePill(label: stat, tint: card.isBaseLike ? .teal : (card.isPureCommand ? .purple : .orange))
            }
            if card.hasBurst {
                CardBadgePill(label: "Burst", tint: .pink)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct CompactCurveMiniBar: View {
    let buckets: [CurveBucket]
    let title: String
    var sharedMaxCount: Int? = nil

    private var effectiveMaxCount: Int {
        max(sharedMaxCount ?? (buckets.map(\.totalCount).max() ?? 1), 1)
    }

    private var spokenSummary: String {
        let nonZero = buckets.filter { $0.totalCount > 0 }.map { "\($0.value): \($0.totalCount)" }
        return "\(title). " + (nonZero.isEmpty ? String(localized: "Empty") : nonZero.joined(separator: ", "))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(buckets) { bucket in
                    let barHeight: CGFloat = bucket.totalCount == 0
                        ? 2
                        : max(5, CGFloat(bucket.totalCount) / CGFloat(effectiveMaxCount) * 28)
                    VStack(spacing: 2) {
                        if bucket.totalCount > 0 {
                            Text("\(bucket.totalCount)")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .minimumScaleFactor(0.75)
                                .lineLimit(1)
                                .foregroundStyle(.secondary)
                        }
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(bucket.totalCount > 0 ? Color.accentColor : Color.secondary.opacity(0.15))
                            .frame(maxWidth: .infinity, minHeight: barHeight, maxHeight: barHeight)
                        Text("\(bucket.value)")
                            .font(.caption2.weight(.medium).monospacedDigit())
                            .minimumScaleFactor(0.75)
                            .lineLimit(1)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 58, alignment: .bottom)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenSummary)
    }
}

struct WrappingChipLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    private struct RowLayout {
        var totalHeight: CGFloat
        var maxRowWidth: CGFloat
        var frames: [CGRect]
    }

    private func computeLayout(maxWidth: CGFloat, subviews: Subviews) -> RowLayout {
        let isFinite = maxWidth.isFinite && maxWidth > 0
        let subviewProposal = ProposedViewSize(width: isFinite ? maxWidth : nil, height: nil)

        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxRowWidth: CGFloat = 0
        var frames: [CGRect] = []
        frames.reserveCapacity(subviews.count)

        for subview in subviews {
            var size = subview.sizeThatFits(subviewProposal)
            if isFinite {
                size.width = min(size.width, maxWidth)
            }

            if isFinite && x > 0 && (x + size.width) > maxWidth {
                maxRowWidth = max(maxRowWidth, x - spacing)
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }

            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }

        if x > 0 {
            maxRowWidth = max(maxRowWidth, x - spacing)
        }
        let totalHeight = frames.isEmpty ? 0 : (y + rowHeight)
        return RowLayout(totalHeight: totalHeight, maxRowWidth: maxRowWidth, frames: frames)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let proposedWidth = proposal.width ?? .infinity
        let layout = computeLayout(maxWidth: proposedWidth, subviews: subviews)
        let finalWidth = proposedWidth.isFinite ? proposedWidth : layout.maxRowWidth
        return CGSize(width: finalWidth, height: layout.totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let layout = computeLayout(maxWidth: bounds.width, subviews: subviews)
        for (subview, frame) in zip(subviews, layout.frames) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size)
            )
        }
    }
}

/// Runs `body` with animation only when iOS Reduce Motion is off.
func withReducedMotionAwareAnimation(
    _ reduceMotion: Bool,
    _ animation: Animation? = .snappy(duration: 0.2),
    _ body: () -> Void
) {
    if reduceMotion {
        body()
    } else {
        withAnimation(animation, body)
    }
}

private struct AccessibleNumericTransitionModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.contentTransition(reduceMotion ? .identity : .numericText())
    }
}

extension View {
    func accessibleNumericTransition() -> some View {
        modifier(AccessibleNumericTransitionModifier())
    }
}

/// Shared tappable keyword pill with official Gundam TCG glossary popover (used in CardDetail & Synergies).
struct KeywordGlossaryPill: View {
    let keywordName: CardKeywordName
    var value: Int? = nil
    var labelOverride: String? = nil

    @State private var isPresented = false

    init(keyword: CardKeyword) {
        self.keywordName = keyword.name
        self.value = keyword.value
        self.labelOverride = keyword.displayLabel
    }

    init(keywordName: CardKeywordName, value: Int? = nil, labelOverride: String? = nil) {
        self.keywordName = keywordName
        self.value = value
        self.labelOverride = labelOverride
    }

    private var displayTitle: String {
        if let labelOverride { return labelOverride }
        if let value { return "\(keywordName.rawValue) \(value)" }
        return keywordName.rawValue
    }

    private var explanation: String {
        switch keywordName {
        case .blocker:
            return String(localized: "You may rest this Unit during your opponent's attack to redirect the attack to this Unit.")
        case .highManeuver:
            return String(localized: "Cannot be blocked by opponent's Units with <Blocker>.")
        case .breach:
            let dmg = value ?? 1
            return String(localized: "When this Unit destroys an enemy Unit in battle, deal \(dmg) damage to the top card of the opponent's Shield area.")
        case .firstStrike:
            return String(localized: "Deals battle damage first when attacking; if the defending Unit is destroyed, this Unit takes no battle damage.")
        case .repair:
            let heal = value ?? 1
            return String(localized: "At the end of your turn, this Unit recovers \(heal) HP.")
        case .suppression:
            return String(localized: "Damages 2 Shields simultaneously when attacking the opponent directly.")
        case .support:
            let bonus = value ?? 1
            return String(localized: "Rest this Unit during your Main Phase to give another friendly Unit +\(bonus) AP this turn.")
        }
    }

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            HStack(spacing: 4) {
                Text(displayTitle)
                Image(systemName: "info.circle")
                    .font(.caption2)
            }
            .font(.caption2.weight(.semibold).monospacedDigit())
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundStyle(.indigo)
            .background(Color.indigo.opacity(0.14), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Explain \(displayTitle)")
        .popover(isPresented: $isPresented) {
            VStack(alignment: .leading, spacing: 6) {
                Text(displayTitle)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.indigo)
                Text(explanation)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(maxWidth: 260)
            .presentationCompactAdaptation(.popover)
        }
    }
}

#Preview {
    VStack(spacing: 12) {
        ColorPipStack(colors: [.blue, .white])
        HStack {
            StatMetricTile(title: "Win Rate", value: "68%", subtitle: "17-8", tint: .green)
            StatMetricTile(title: "Avg Level", value: "3.4", subtitle: "Cost 2.1")
        }
    }
    .padding()
}
