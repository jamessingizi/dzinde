import SwiftUI
import AppKit
import DzindeCore

/// Botanical Herbarium Studio — adaptive Light & Dark macOS design tokens.
public enum DzindeTheme {

    // MARK: - Adaptive Color Helper

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let hex = isDark ? dark : light
            let r = CGFloat((hex >> 16) & 0xFF) / 255.0
            let g = CGFloat((hex >> 8) & 0xFF) / 255.0
            let b = CGFloat(hex & 0xFF) / 255.0
            return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
        })
    }

    // Surfaces
    public static let canvas = adaptive(light: 0xF7F5F0, dark: 0x131715)
    public static let surface = adaptive(light: 0xFFFFFF, dark: 0x1B211E)
    public static let surfaceSubtle = adaptive(light: 0xEFECE5, dark: 0x222925)
    public static let surfaceHover = adaptive(light: 0xE8E3D9, dark: 0x2A322E)
    public static let hairline = adaptive(light: 0xDFDAD0, dark: 0x2E3833)
    public static let hairlineStrong = adaptive(light: 0xCBC4B7, dark: 0x3D4942)

    // Ink
    public static let inkPrimary = adaptive(light: 0x1B231E, dark: 0xEEF2EE)
    public static let inkSecondary = adaptive(light: 0x556059, dark: 0xA0ACA4)
    public static let inkTertiary = adaptive(light: 0x616B65, dark: 0x8D9A92)

    // Brand & Semantic Roles
    public static let rootAccent = adaptive(light: 0x266D4E, dark: 0x5BC496)
    public static let rootAccentHover = adaptive(light: 0x1F5B40, dark: 0x70D4A8)
    public static let rootAccentSoft = adaptive(light: 0xE3F0EA, dark: 0x1C3429)
    public static let rootAccentInk = adaptive(light: 0xFFFFFF, dark: 0x0E1F17)

    // Lineage Thread Roles (replaces legacy pastel blue/pink gender boxes)
    public static let paternal = adaptive(light: 0x356585, dark: 0x72A9CF)
    public static let paternalSoft = adaptive(light: 0xEBF3F8, dark: 0x1A2832)
    public static let maternal = adaptive(light: 0x9F553B, dark: 0xDA8E72)
    public static let maternalSoft = adaptive(light: 0xF8EEE9, dark: 0x2E201A)
    public static let neutralLine = adaptive(light: 0x8F8A80, dark: 0x5B6660)

    // Status
    public static let ochre = adaptive(light: 0x925D12, dark: 0xE4AE56)
    public static let ochreSoft = adaptive(light: 0xFBF1DC, dark: 0x302616)
    public static let crimson = adaptive(light: 0xAE3333, dark: 0xE87676)
    public static let crimsonSoft = adaptive(light: 0xFBEAEA, dark: 0x341D1D)

    // Typography helpers (New York serif ONLY for editorial person/archive titles; SF Pro everywhere else)
    public static func editorialTitle(_ size: CGFloat = 24, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }

    public static func editorialBody(_ size: CGFloat = 14) -> Font {
        .system(size: size, weight: .regular, design: .serif)
    }

    public static func hexColor(_ hex: String) -> Color {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        guard Scanner(string: cleaned).scanHexInt64(&int), cleaned.count == 6 else {
            return rootAccent
        }
        let r = Double((int >> 16) & 0xFF) / 255.0
        let g = Double((int >> 8) & 0xFF) / 255.0
        let b = Double(int & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }

    public static func lineageColor(for sex: Sex) -> Color {
        switch sex {
        case .male: return paternal
        case .female: return maternal
        case .unknown: return neutralLine
        }
    }

    public static func lineageSoft(for sex: Sex) -> Color {
        switch sex {
        case .male: return paternalSoft
        case .female: return maternalSoft
        case .unknown: return surfaceSubtle
        }
    }

    public static let colorCodePalette: [Color] = [
        .clear,
        Color(red: 0.78, green: 0.25, blue: 0.25),
        Color(red: 0.36, green: 0.59, blue: 0.28),
        Color(red: 0.21, green: 0.45, blue: 0.67),
        Color(red: 0.66, green: 0.26, blue: 0.48),
        Color(red: 0.80, green: 0.63, blue: 0.16),
        Color(red: 0.18, green: 0.56, blue: 0.60),
        Color(red: 0.55, green: 0.55, blue: 0.54),
        Color(red: 0.55, green: 0.20, blue: 0.20),
        Color(red: 0.15, green: 0.43, blue: 0.31)
    ]

    public static func personColorCode(_ index: Int) -> Color {
        guard index > 0 && index < colorCodePalette.count else { return .clear }
        return colorCodePalette[index]
    }
}

// MARK: - Shared macOS Studio Primitives

public struct ArchivalCard<Content: View>: View {
    let padding: CGFloat
    let content: Content

    public init(padding: CGFloat = 16, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    public var body: some View {
        content
            .padding(padding)
            .background(DzindeTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(DzindeTheme.hairline, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.04), radius: 8, x: 0, y: 2)
    }
}

/// Small portraits, decoded once. Scans can be 50 MB, and the tree redraws often.
@MainActor
private enum PhotoCache {
    static let images = NSCache<NSString, NSImage>()

    static func image(_ path: String) -> NSImage? {
        if let hit = images.object(forKey: path as NSString) { return hit }
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                         kCGImageSourceThumbnailMaxPixelSize: 160] as CFDictionary) else { return nil }
        let image = NSImage(cgImage: small, size: .zero)
        images.setObject(image, forKey: path as NSString)
        return image
    }
}

public struct PersonAvatar: View {
    let person: PersonSummary
    let size: CGFloat

    public init(person: PersonSummary, size: CGFloat = 36) {
        self.person = person
        self.size = size
    }

    public var body: some View {
        Group {
            if let photo = person.photoPath, let nsImage = PhotoCache.image(photo) {
                Image(nsImage: nsImage)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    Circle().fill(DzindeTheme.lineageSoft(for: person.sex))
                    Text(person.initials)
                        .font(.system(size: max(10, size * 0.38), weight: .semibold, design: .rounded))
                        .foregroundStyle(DzindeTheme.lineageColor(for: person.sex))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(DzindeTheme.lineageColor(for: person.sex).opacity(0.32), lineWidth: 1))
        .accessibilityHidden(true) // the name is always beside it
    }
}

public struct StatusPill: View {
    let text: String
    let icon: String?
    let foreground: Color
    let background: Color

    public init(_ text: String, icon: String? = nil, foreground: Color = DzindeTheme.rootAccent, background: Color = DzindeTheme.rootAccentSoft) {
        self.text = text
        self.icon = icon
        self.foreground = foreground
        self.background = background
    }

    public var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(background, in: Capsule())
    }
}

public struct EmptyStudioState: View {
    let symbol: String
    let title: String
    let message: String
    let actionTitle: String?
    let action: (() -> Void)?

    public init(symbol: String, title: String, message: String, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.symbol = symbol
        self.title = title
        self.message = message
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(DzindeTheme.inkTertiary)
                .padding(14)
                .background(DzindeTheme.surfaceSubtle, in: Circle())
            Text(title)
                .font(DzindeTheme.editorialTitle(19))
                .foregroundStyle(DzindeTheme.inkPrimary)
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(DzindeTheme.inkSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .tint(DzindeTheme.rootAccent)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }
}
