import SwiftUI

/// Cores e peças do visual: o amarelo e o vermelho do logotipo da Kodak, papel creme
/// e o laranja do carimbo de data que a Charmera grava nas fotos.
enum Retro {
    static let yellow = Color(red: 0.98, green: 0.714, blue: 0.09)
    static let red = Color(red: 0.89, green: 0.024, blue: 0.075)
    static let orange = Color(red: 1.0, green: 0.42, blue: 0.07)

    /// Fundo: papel creme no modo claro, preto quente no escuro.
    static let paper = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.085, green: 0.07, blue: 0.055, alpha: 1)
            : UIColor(red: 0.975, green: 0.945, blue: 0.875, alpha: 1)
    })

    /// Texto principal: quase preto no claro, creme no escuro.
    static let ink = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.975, green: 0.945, blue: 0.875, alpha: 1)
            : UIColor(red: 0.11, green: 0.09, blue: 0.08, alpha: 1)
    })

    /// Preto do texto sobre o amarelo, igual nos dois modos.
    static let onYellow = Color(red: 0.11, green: 0.09, blue: 0.08)

    /// Data no formato do carimbo da câmera: "05 06 2025".
    static func stamp(_ date: Date) -> String {
        stampFormatter.string(from: date)
    }

    private static let stampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "dd MM yyyy"
        return formatter
    }()
}

/// As três faixas (vermelha, laranja, amarela) que atravessam a tela e o ícone.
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
    /// Texto no estilo do carimbo de data: laranja, monoespaçado, com um leve brilho.
    func stampStyle(size: CGFloat = 15) -> some View {
        font(.system(size: size, weight: .heavy, design: .monospaced))
            .foregroundStyle(Retro.orange)
            .shadow(color: Retro.orange.opacity(0.45), radius: 3)
    }

    /// Rótulos pequenos em caixa alta, como as inscrições no corpo da câmera.
    func labelStyle(size: CGFloat = 11) -> some View {
        font(.system(size: size, weight: .bold, design: .monospaced))
            .kerning(0.8)
            .textCase(.uppercase)
    }
}
