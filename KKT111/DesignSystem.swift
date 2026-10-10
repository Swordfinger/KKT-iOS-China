import SwiftUI

struct AppDesign {
    let mode: AppearanceMode

    var canvas: Color {
        switch mode {
        case .day: .white
        case .night: Color(red: 0.075, green: 0.078, blue: 0.075)
        case .heart: Color(red: 1.0, green: 0.975, blue: 0.972)
        }
    }

    var surface: Color {
        switch mode {
        case .day: Color(red: 0.965, green: 0.962, blue: 0.95)
        case .night: Color(red: 0.12, green: 0.125, blue: 0.12)
        case .heart: Color(red: 1.0, green: 0.94, blue: 0.945)
        }
    }

    var elevated: Color {
        switch mode {
        case .day, .heart: .white
        case .night: Color(red: 0.16, green: 0.165, blue: 0.16)
        }
    }

    var primaryText: Color {
        mode == .night ? Color(red: 0.95, green: 0.95, blue: 0.93) : Color(red: 0.10, green: 0.11, blue: 0.10)
    }

    var secondaryText: Color {
        mode == .night ? Color(red: 0.70, green: 0.71, blue: 0.68) : Color(red: 0.39, green: 0.40, blue: 0.38)
    }

    var accent: Color {
        switch mode {
        case .day: Color(red: 0.72, green: 0.20, blue: 0.14)
        case .night: Color(red: 0.91, green: 0.43, blue: 0.34)
        case .heart: Color(red: 0.78, green: 0.22, blue: 0.38)
        }
    }

    var cultural: Color {
        mode == .night
            ? Color(red: 0.44, green: 0.68, blue: 0.57)
            : Color(red: 0.10, green: 0.30, blue: 0.24)
    }

    var separator: Color {
        mode == .night ? .white.opacity(0.10) : .black.opacity(0.08)
    }

    var subtleShadow: Color {
        mode == .night ? .clear : .black.opacity(0.08)
    }

    static let pagePadding: CGFloat = 20
    static let cardRadius: CGFloat = 24
    static let controlRadius: CGFloat = 16
    static let compactSpacing: CGFloat = 8
    static let sectionSpacing: CGFloat = 24
}

struct BrandMark: View {
    let color: Color
    var progress: CGFloat = 1

    var body: some View {
        ZStack {
            ConnectionThread(mirrored: false)
                .trim(from: 0, to: progress)
                .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
            ConnectionThread(mirrored: true)
                .trim(from: 0, to: progress)
                .stroke(color.opacity(0.62), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            Circle()
                .fill(color)
                .frame(width: 9, height: 9)
                .opacity(progress > 0.82 ? 1 : 0)
        }
        .frame(width: 84, height: 66)
        .accessibilityHidden(true)
    }
}

private struct ConnectionThread: Shape {
    let mirrored: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let startX = mirrored ? rect.maxX : rect.minX
        let endX = mirrored ? rect.minX : rect.maxX
        path.move(to: CGPoint(x: startX, y: rect.height * 0.22))
        path.addCurve(
            to: CGPoint(x: rect.midX, y: rect.midY),
            control1: CGPoint(x: mirrored ? rect.width * 0.78 : rect.width * 0.22, y: rect.height * 0.18),
            control2: CGPoint(x: mirrored ? rect.width * 0.70 : rect.width * 0.30, y: rect.height * 0.56)
        )
        path.addCurve(
            to: CGPoint(x: endX, y: rect.height * 0.78),
            control1: CGPoint(x: mirrored ? rect.width * 0.30 : rect.width * 0.70, y: rect.height * 0.44),
            control2: CGPoint(x: mirrored ? rect.width * 0.22 : rect.width * 0.78, y: rect.height * 0.82)
        )
        return path
    }
}

struct PrimaryActionButtonStyle: ButtonStyle {
    let theme: AppDesign

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 52)
            .foregroundStyle(.white)
            .background(theme.accent.opacity(configuration.isPressed ? 0.78 : 1), in: RoundedRectangle(cornerRadius: AppDesign.controlRadius))
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
    }
}

struct CircularActionButton: View {
    let title: String
    let systemImage: String
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.title2.weight(.semibold))
                .frame(width: 56, height: 56)
                .foregroundStyle(color)
                .background(.background, in: Circle())
                .shadow(color: .black.opacity(0.10), radius: 10, y: 4)
        }
        .accessibilityLabel(title)
    }
}

struct SectionHeader: View {
    let eyebrow: String?
    let title: String
    let subtitle: String?
    let theme: AppDesign

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let eyebrow {
                Text(eyebrow.uppercased())
                    .font(.caption.weight(.semibold))
                    .tracking(1.2)
                    .foregroundStyle(theme.accent)
            }
            Text(title)
                .font(.system(.title, design: .rounded, weight: .bold))
                .foregroundStyle(theme.primaryText)
            if let subtitle {
                Text(subtitle)
                    .font(.body)
                    .foregroundStyle(theme.secondaryText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PremiumCardModifier: ViewModifier {
    let theme: AppDesign

    func body(content: Content) -> some View {
        content
            .padding(18)
            .background(theme.elevated, in: RoundedRectangle(cornerRadius: AppDesign.cardRadius))
            .overlay {
                RoundedRectangle(cornerRadius: AppDesign.cardRadius)
                    .stroke(theme.separator, lineWidth: 1)
            }
            .shadow(color: theme.subtleShadow, radius: 14, y: 6)
    }
}

extension View {
    func premiumCard(theme: AppDesign) -> some View {
        modifier(PremiumCardModifier(theme: theme))
    }
}
