// Wolmix/Views/Components/DeviceBadge.swift
import SwiftUI
import AppKit

/// Circular tinted badge that replaces the leading radio button on a device row.
/// Selected state uses `Color.accentColor` so it follows the user's
/// system accent at full scope. Unselected state uses a monochrome fill from
/// `DesignTokens.Colors.deviceBadgeMonoFill`.
///
/// The badge owns no behavior. The parent row container handles tap-to-set-default
/// via a row-level `TapGesture` so the click target spans the whole row, mirroring
/// the macOS Sound submenu pattern.
struct DeviceBadge: View {
    /// The device's icon image, if available. Falls back to `fallbackSymbol`.
    let icon: NSImage?
    /// Whether this row is the current default device.
    let isSelected: Bool
    /// SF Symbol name used when `icon` is nil. Defaults to a speaker glyph for
    /// output devices; input device rows pass `"mic"` so the fallback matches
    /// the row's domain.
    var fallbackSymbol: String = "speaker.wave.2.fill"

    private static let badgeSize: CGFloat = 28
    private static let glyphSize: CGFloat = 20

    var body: some View {
        ZStack {
            Circle().fill(isSelected ? Color.accentColor : DesignTokens.Colors.deviceBadgeMonoFill)

            // Glyph — device icon when present, fallback SF Symbol otherwise.
            Group {
                if let icon {
                    Image(nsImage: icon)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: fallbackSymbol)
                        .symbolRenderingMode(.hierarchical)
                }
            }
            .frame(width: Self.glyphSize, height: Self.glyphSize)
            .foregroundStyle(glyphForeground)
        }
        .frame(width: Self.badgeSize, height: Self.badgeSize)
        .overlay(alignment: .bottomTrailing) {
            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .bold)).symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Color.accentColor)
                    .background(Circle().fill(.background).padding(-1)).offset(x: 3, y: 2)
            }
        }
        .accessibilityHidden(true)
    }

    private var glyphForeground: Color {
        isSelected
            ? Color.white
            : DesignTokens.Colors.deviceBadgeMonoForeground
    }
}

// MARK: - Previews

#Preview("DeviceBadge States") {
    HStack(spacing: 16) {
        VStack(spacing: 6) {
            DeviceBadge(icon: nil, isSelected: true)
            Text("Selected")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        VStack(spacing: 6) {
            DeviceBadge(icon: nil, isSelected: false)
            Text("Unselected")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
    .padding()
    .frame(width: 200)
}
