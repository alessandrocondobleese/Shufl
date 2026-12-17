import SwiftUI
import UIKit

extension GundamColor {
    var swiftUIColor: Color {
        switch self {
        case .blue: Color(red: 0.14, green: 0.46, blue: 0.88)
        case .green: Color(red: 0.14, green: 0.62, blue: 0.36)
        case .red: Color(red: 0.85, green: 0.22, blue: 0.24)
        case .white: Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.82, green: 0.85, blue: 0.90, alpha: 1.0)
                : UIColor(red: 0.62, green: 0.67, blue: 0.74, alpha: 1.0)
        })
        case .purple: Color(red: 0.56, green: 0.28, blue: 0.82)
        }
    }

    /// High-contrast border/label tint so White chips and chart segments stay clearly visible in Light & Dark Mode.
    var contrastStrokeColor: Color {
        switch self {
        case .white:
            Color(uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.92, green: 0.94, blue: 0.98, alpha: 0.65)
                    : UIColor(red: 0.35, green: 0.40, blue: 0.48, alpha: 0.85)
            })
        default:
            swiftUIColor.opacity(0.65)
        }
    }

    var badgeForeground: Color {
        switch self {
        case .white: .black
        default: .white
        }
    }
}

extension CardType {
    var accentColor: Color {
        switch self {
        case .unit: .blue
        case .pilot: .orange
        case .command: .purple
        case .base: .teal
        case .resource: .green
        case .exBase: .cyan
        case .exResource: .mint
        case .unitToken: .indigo
        }
    }

    var systemImage: String {
        switch self {
        case .unit: "shield.lefthalf.filled"
        case .pilot: "person.fill"
        case .command: "bolt.fill"
        case .base: "building.2.fill"
        case .resource: "diamond.fill"
        case .exBase: "building.columns.fill"
        case .exResource: "sparkles"
        case .unitToken: "square.stack.3d.up.fill"
        }
    }
}

extension MatchOutcome {
    var accentColor: Color {
        switch self {
        case .win: .green
        case .loss: .red
        case .draw: .orange
        }
    }
}

nonisolated extension Double {
    var percentFormatted: String {
        if self > 0 && self < 0.005 { return "<1%" }
        if self > 0.995 && self < 1.0 { return ">99%" }
        return "\(Int((self * 100).rounded()))%"
    }

    var precisePercentFormatted: String {
        if self > 0 && self < 0.0005 { return "<0.1%" }
        if self > 0.9995 && self < 1.0 { return ">99.9%" }
        return String(format: "%.1f%%", self * 100)
    }

    /// Percentage-point delta (e.g. `"+3.4 pp"`, `"-1.8 pp"`), unambiguous vs relative percent change.
    var ppDeltaFormatted: String {
        let pp = self * 100.0
        if abs(pp) < 0.05 { return "0.0 pp" }
        return String(format: "%+.1f pp", pp)
    }
}
