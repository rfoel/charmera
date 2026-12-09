import SwiftUI

/// Colors and pieces of the look: the yellow and red of the Kodak logo, cream paper,
/// and the orange of the date stamp the Charmera burns into its photos.
enum Retro {
    static let yellow = Color(red: 0.98, green: 0.714, blue: 0.09)
    static let red = Color(red: 0.89, green: 0.024, blue: 0.075)
    static let orange = Color(red: 1.0, green: 0.42, blue: 0.07)

    /// Background: cream paper in light mode, warm black in dark mode.
    static let paper = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.085, green: 0.07, blue: 0.055, alpha: 1)
            : UIColor(red: 0.975, green: 0.945, blue: 0.875, alpha: 1)
    })

    /// Main text: near black in light mode, cream in dark mode.
    static let ink = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.975, green: 0.945, blue: 0.875, alpha: 1)
            : UIColor(red: 0.11, green: 0.09, blue: 0.08, alpha: 1)
    })

    /// Black for text on yellow, the same in both modes.
    static let onYellow = Color(red: 0.11, green: 0.09, blue: 0.08)

    /// Date in the camera's stamp format: "05 06 2025".
    static func stamp(_ date: Date) -> String {
        stampFormatter.string(from: date)
    }

    private static let stampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "dd MM yyyy"
        return formatter
    }()
}

/// The three stripes (red, orange, yellow) that run across the screen.
struct RetroStripes: View {
    var thickness: CGFloat = 5

    var body: some View {
        VStack(spacing: 0) {
            Retro.red.frame(height: thickness)
            Retro.orange.frame(height: thickness)
            Retro.yellow.frame(height: thickness)
        }
        .accessibilityHidden(true)
    }
}

struct Logotype: View {
    var size: CGFloat = 30

    var body: some View {
        Text("CHARMERA")
            .font(.system(size: size, weight: .black))
            .fontWidth(.expanded)
            .foregroundStyle(Retro.ink)
            .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    /// Text in the date-stamp style: orange, monospaced, with a slight glow.
    func stampStyle(size: CGFloat = 15) -> some View {
        font(.system(size: size, weight: .heavy, design: .monospaced))
            .foregroundStyle(Retro.orange)
            .shadow(color: Retro.orange.opacity(0.45), radius: 3)
    }

    /// Small uppercase labels, like the markings on a camera body.
    func labelStyle(size: CGFloat = 11) -> some View {
        font(.system(size: size, weight: .bold, design: .monospaced))
            .kerning(0.8)
            .textCase(.uppercase)
    }
}
