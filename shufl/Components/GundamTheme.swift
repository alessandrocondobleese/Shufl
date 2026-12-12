import SwiftUI

extension GundamColor {
    var swiftUIColor: Color {
        switch self {
        case .blue: Color(red: 0.14, green: 0.46, blue: 0.88)
        case .green: Color(red: 0.14, green: 0.62, blue: 0.36)
        case .red: Color(red: 0.85, green: 0.22, blue: 0.24)
        case .white: Color(red: 0.78, green: 0.81, blue: 0.86)
        case .purple: Color(red: 0.56, green: 0.28, blue: 0.82)
        }
    }

    var badgeForeground: Color {
        switch self {
        case .white: .primary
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
        "\(Int((self * 100).rounded()))%"
    }

    var precisePercentFormatted: String {
        String(format: "%.1f%%", self * 100)
    }
}
