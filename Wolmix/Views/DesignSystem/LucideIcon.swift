import AppKit
import SwiftUI

/// Semantic icon set based on Lucide Icons (ISC/MIT, 24×24 viewBox, 2px round stroke).
/// Every icon name maps to an unambiguous meaning across Wolmix's UI.
enum LucideIconName: Sendable {
    case volume
    case volume1
    case volume2
    case volumeX
    case mic
    case micOff
    case settings
    case slidersHorizontal
    case arrowUpDown
    case arrowUp
    case arrowDown
    case check
    case chevronDown
    case chevronRight
    case cornerDownRight
    case plus
    case trash2
    case x
    case search
    case refreshCw
    case alertTriangle
    case shieldCheck
    case info
    case layers
    case layoutList
    case audioWaveform
    case speaker
    case headphones
    case gitBranch
    case heart
    case star
    case externalLink
    case power
    case download
    case undo2
    case redo2
    case pencil
    case square
    case squareCheck
    case command
    case shieldAlert
    case eye
    case eyeOff
    case pin
    case gripHorizontal
    case lock
    case copy
    case ellipsis
}

struct LucideIcon: View {
    let name: LucideIconName
    var size: CGFloat = 14
    var strokeWidth: CGFloat = 1.9

    var body: some View {
        Canvas { ctx, canvasSize in
            let scale = min(canvasSize.width, canvasSize.height) / 24.0
            let dx = (canvasSize.width - 24.0 * scale) * 0.5
            let dy = (canvasSize.height - 24.0 * scale) * 0.5
            var transform = CGAffineTransform(translationX: dx, y: dy)
            transform = transform.scaledBy(x: scale, y: scale)
            let style = StrokeStyle(lineWidth: strokeWidth * scale, lineCap: .round, lineJoin: .round)
            for rawPath in Self.paths(for: name) {
                ctx.stroke(rawPath.applying(transform), with: .foreground, style: style)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private struct ImageCacheKey: Hashable {
        let name: LucideIconName
        let sizeTenths: Int
        let strokeTenths: Int
    }

    @MainActor private static var imageCache: [ImageCacheKey: NSImage] = [:]

    /// Renders a cached template NSImage for native AppKit controls (Menu, Picker) that strip Canvas views.
    @MainActor static func nsImage(for name: LucideIconName, size: CGFloat = 14, strokeWidth: CGFloat = 1.9) -> NSImage {
        let key = ImageCacheKey(
            name: name,
            sizeTenths: Int((size * 10).rounded()),
            strokeTenths: Int((strokeWidth * 10).rounded())
        )
        if let cached = imageCache[key] { return cached }
        let iconView = LucideIcon(name: name, size: size, strokeWidth: strokeWidth)
            .foregroundStyle(.black)
        let renderer = ImageRenderer(content: iconView)
        renderer.scale = 2.0
        guard let cgImage = renderer.cgImage else {
            return NSImage(size: NSSize(width: size, height: size))
        }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: size, height: size))
        image.isTemplate = true
        imageCache[key] = image
        return image
    }

    private static func paths(for name: LucideIconName) -> [Path] {
        switch name {
        case .volume:
            return [speakerBody()]
        case .volume1:
            return [speakerBody(), arc(cx: 15.5, cy: 12, r: 3.5, startDeg: -45, endDeg: 45)]
        case .volume2:
            return [
                speakerBody(),
                arc(cx: 15.5, cy: 12, r: 3.2, startDeg: -45, endDeg: 45),
                arc(cx: 15.5, cy: 12, r: 6.4, startDeg: -48, endDeg: 48)
            ]
        case .volumeX:
            return [
                speakerBody(),
                line(17, 9, 22, 15),
                line(22, 9, 17, 15)
            ]
        case .mic:
            return [
                roundedRect(x: 9, y: 2, w: 6, h: 11, r: 3),
                arc(cx: 12, cy: 10, r: 7, startDeg: 0, endDeg: 180),
                line(12, 17, 12, 22),
                line(8, 22, 16, 22)
            ]
        case .micOff:
            return [
                line(2, 2, 22, 22),
                roundedRect(x: 9, y: 2, w: 6, h: 11, r: 3),
                arc(cx: 12, cy: 10, r: 7, startDeg: 25, endDeg: 165),
                line(12, 17, 12, 22),
                line(8, 22, 16, 22)
            ]
        case .settings:
            // Lucide settings gear (center circle + 8 radial teeth)
            var out: [Path] = [circle(cx: 12, cy: 12, r: 3.2), circle(cx: 12, cy: 12, r: 7.2)]
            for i in 0..<8 {
                let a = Double(i) * .pi / 4.0
                out.append(line(12 + 7.2 * cos(a), 12 + 7.2 * sin(a), 12 + 9.6 * cos(a), 12 + 9.6 * sin(a)))
            }
            return out
        case .slidersHorizontal:
            return [
                line(3, 6, 10, 6), line(14, 6, 21, 6), line(14, 3.5, 14, 8.5),
                line(3, 12, 8, 12), line(12, 12, 21, 12), line(8, 9.5, 8, 14.5),
                line(3, 18, 15, 18), line(19, 18, 21, 18), line(15, 15.5, 15, 20.5)
            ]
        case .arrowUpDown:
            return [
                polyline([(7, 20), (7, 4)]),
                polyline([(3, 8), (7, 4), (11, 8)]),
                polyline([(17, 4), (17, 20)]),
                polyline([(13, 16), (17, 20), (21, 16)])
            ]
        case .arrowUp:
            return [line(12, 19, 12, 5), polyline([(5, 12), (12, 5), (19, 12)])]
        case .arrowDown:
            return [line(12, 5, 12, 19), polyline([(19, 12), (12, 19), (5, 12)])]
        case .check:
            return [polyline([(20, 6), (9, 17), (4, 12)])]
        case .chevronDown:
            return [polyline([(6, 9), (12, 15), (18, 9)])]
        case .chevronRight:
            return [polyline([(9, 18), (15, 12), (9, 6)])]
        case .cornerDownRight:
            return [
                polyline([(15, 10), (20, 15), (15, 20)]),
                polyline([(4, 4), (4, 13), (6, 15), (20, 15)])
            ]
        case .plus:
            return [line(12, 5, 12, 19), line(5, 12, 19, 12)]
        case .trash2:
            return [
                line(3, 6, 21, 6),
                polyline([(8, 6), (8, 4), (16, 4), (16, 6)]),
                polyline([(19, 6), (18, 20), (6, 20), (5, 6)]),
                line(10, 11, 10, 16),
                line(14, 11, 14, 16)
            ]
        case .x:
            return [line(18, 6, 6, 18), line(6, 6, 18, 18)]
        case .search:
            return [circle(cx: 11, cy: 11, r: 7.5), line(21, 21, 16.65, 16.65)]
        case .refreshCw:
            return [
                arc(cx: 12, cy: 12, r: 8, startDeg: -155, endDeg: -20),
                polyline([(21, 4), (20, 9), (15, 8)]),
                arc(cx: 12, cy: 12, r: 8, startDeg: 25, endDeg: 160),
                polyline([(3, 20), (4, 15), (9, 16)])
            ]
        case .alertTriangle:
            return [
                polygon([(12, 3), (22, 20), (2, 20)]),
                line(12, 9.5, 12, 14),
                line(12, 17, 12.01, 17)
            ]
        case .shieldCheck:
            return [
                polygon([(12, 2.5), (20, 6), (20, 12), (17.5, 17.5), (12, 21.5), (6.5, 17.5), (4, 12), (4, 6)]),
                polyline([(9, 12), (11, 14), (15.5, 9.5)])
            ]
        case .info:
            return [circle(cx: 12, cy: 12, r: 9.5), line(12, 16, 12, 12), line(12, 8, 12.01, 8)]
        case .layers:
            return [
                polygon([(12, 3), (21, 8), (12, 13), (3, 8)]),
                polyline([(3, 12.5), (12, 17.5), (21, 12.5)]),
                polyline([(3, 16.5), (12, 21.5), (21, 16.5)])
            ]
        case .layoutList:
            return [
                roundedRect(x: 3, y: 4, w: 6, h: 6, r: 1),
                roundedRect(x: 3, y: 14, w: 6, h: 6, r: 1),
                line(13, 6, 21, 6), line(13, 9.5, 21, 9.5),
                line(13, 15.5, 21, 15.5), line(13, 19, 21, 19)
            ]
        case .audioWaveform:
            return [
                line(2, 12, 4.5, 12),
                line(6.5, 8, 6.5, 16),
                line(10, 4, 10, 20),
                line(14, 7, 14, 17),
                line(17.5, 9.5, 17.5, 14.5),
                line(20, 12, 22, 12)
            ]
        case .speaker:
            return [
                roundedRect(x: 5, y: 2.5, w: 14, h: 19, r: 2),
                circle(cx: 12, cy: 7, r: 1),
                circle(cx: 12, cy: 14.5, r: 3.5)
            ]
        case .headphones:
            return [
                arc(cx: 12, cy: 13, r: 8.5, startDeg: 180, endDeg: 360),
                roundedRect(x: 3, y: 13, w: 4, h: 7, r: 1.5),
                roundedRect(x: 17, y: 13, w: 4, h: 7, r: 1.5)
            ]
        case .gitBranch:
            return [
                line(6, 3, 6, 15),
                circle(cx: 18, cy: 6, r: 2.5),
                circle(cx: 6, cy: 18, r: 2.5),
                polyline([(18, 8.5), (18, 12), (14, 15), (8.5, 17)])
            ]
        case .heart:
            var p = Path()
            p.move(to: CGPoint(x: 12, y: 20.5))
            p.addCurve(to: CGPoint(x: 3, y: 9.5), control1: CGPoint(x: 6, y: 16), control2: CGPoint(x: 3, y: 13))
            p.addCurve(to: CGPoint(x: 12, y: 6.5), control1: CGPoint(x: 3, y: 5.2), control2: CGPoint(x: 8.5, y: 3.8))
            p.addCurve(to: CGPoint(x: 21, y: 9.5), control1: CGPoint(x: 15.5, y: 3.8), control2: CGPoint(x: 21, y: 5.2))
            p.addCurve(to: CGPoint(x: 12, y: 20.5), control1: CGPoint(x: 21, y: 13), control2: CGPoint(x: 18, y: 16))
            p.closeSubpath()
            return [p]
        case .star:
            return [polygon([
                (12, 2.5), (14.9, 8.4), (21.4, 9.3), (16.7, 13.9), (17.8, 20.4),
                (12, 17.3), (6.2, 20.4), (7.3, 13.9), (2.6, 9.3), (9.1, 8.4)
            ])]
        case .externalLink:
            return [
                polyline([(15, 3), (21, 3), (21, 9)]),
                line(10, 14, 21, 3),
                polyline([(18, 13), (18, 20), (4, 20), (4, 6), (11, 6)])
            ]
        case .power:
            return [
                line(12, 2.5, 12, 11.5),
                arc(cx: 12, cy: 13, r: 7.5, startDeg: -50, endDeg: 230)
            ]
        case .download:
            return [
                line(12, 3, 12, 15),
                polyline([(7, 10), (12, 15), (17, 10)]),
                polyline([(4, 17), (4, 20), (20, 20), (20, 17)])
            ]
        case .undo2:
            return [
                polyline([(9, 14), (4, 9), (9, 4)]),
                polyline([(4, 9), (14.5, 9), (18, 10.5), (19.5, 14), (18, 17.5), (14.5, 19), (11, 19)])
            ]
        case .redo2:
            return [
                polyline([(15, 14), (20, 9), (15, 4)]),
                polyline([(20, 9), (9.5, 9), (6, 10.5), (4.5, 14), (6, 17.5), (9.5, 19), (13, 19)])
            ]
        case .pencil:
            return [
                polygon([(17, 3), (21, 7), (8, 20), (3, 21), (4, 16)]),
                line(14.5, 5.5, 18.5, 9.5)
            ]
        case .square:
            return [roundedRect(x: 3.5, y: 3.5, w: 17, h: 17, r: 3)]
        case .squareCheck:
            return [
                roundedRect(x: 3.5, y: 3.5, w: 17, h: 17, r: 3),
                polyline([(8.5, 12.2), (11, 14.8), (16, 9.2)])
            ]
        case .command:
            return [
                roundedRect(x: 3, y: 3, w: 6, h: 6, r: 3),
                roundedRect(x: 15, y: 3, w: 6, h: 6, r: 3),
                roundedRect(x: 3, y: 15, w: 6, h: 6, r: 3),
                roundedRect(x: 15, y: 15, w: 6, h: 6, r: 3),
                roundedRect(x: 9, y: 9, w: 6, h: 6, r: 0)
            ]
        case .shieldAlert:
            return [
                polygon([(12, 2.5), (20, 6), (20, 12), (17.5, 17.5), (12, 21.5), (6.5, 17.5), (4, 12), (4, 6)]),
                line(12, 8.5, 12, 13),
                line(12, 16, 12.01, 16)
            ]
        case .eye:
            var upper = Path()
            upper.move(to: CGPoint(x: 2.5, y: 12))
            upper.addQuadCurve(to: CGPoint(x: 21.5, y: 12), control: CGPoint(x: 12, y: 3.5))
            var lower = Path()
            lower.move(to: CGPoint(x: 2.5, y: 12))
            lower.addQuadCurve(to: CGPoint(x: 21.5, y: 12), control: CGPoint(x: 12, y: 20.5))
            return [upper, lower, circle(cx: 12, cy: 12, r: 3)]
        case .eyeOff:
            var upper = Path()
            upper.move(to: CGPoint(x: 2.5, y: 12))
            upper.addQuadCurve(to: CGPoint(x: 21.5, y: 12), control: CGPoint(x: 12, y: 3.5))
            var lower = Path()
            lower.move(to: CGPoint(x: 2.5, y: 12))
            lower.addQuadCurve(to: CGPoint(x: 21.5, y: 12), control: CGPoint(x: 12, y: 20.5))
            return [upper, lower, circle(cx: 12, cy: 12, r: 3), line(3, 3, 21, 21)]
        case .pin:
            return [
                line(12, 17, 12, 22),
                polygon([(5, 17), (19, 17), (16.5, 12), (16.5, 6), (18, 4), (6, 4), (7.5, 6), (7.5, 12)])
            ]
        case .gripHorizontal:
            return [
                line(4, 9, 20, 9),
                line(4, 15, 20, 15)
            ]
        case .lock:
            return [
                roundedRect(x: 4, y: 11, w: 16, h: 10, r: 2),
                arc(cx: 12, cy: 11, r: 5, startDeg: 180, endDeg: 360)
            ]
        case .copy:
            return [
                roundedRect(x: 8.5, y: 8.5, w: 12, h: 12, r: 2),
                polyline([(5.5, 15.5), (4.5, 15.5), (3.5, 14.5), (3.5, 5.5), (4.5, 4.5), (14.5, 4.5), (15.5, 5.5)])
            ]
        case .ellipsis:
            return [
                circle(cx: 5, cy: 12, r: 1.1),
                circle(cx: 12, cy: 12, r: 1.1),
                circle(cx: 19, cy: 12, r: 1.1)
            ]
        }
    }

    private static func speakerBody() -> Path {
        polygon([(11, 5), (6, 9), (2.5, 9), (2.5, 15), (6, 15), (11, 19)])
    }

    private static func line(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: x1, y: y1))
        p.addLine(to: CGPoint(x: x2, y: y2))
        return p
    }

    private static func polyline(_ pts: [(Double, Double)]) -> Path {
        var p = Path()
        for (i, pt) in pts.enumerated() {
            if i == 0 { p.move(to: CGPoint(x: pt.0, y: pt.1)) }
            else { p.addLine(to: CGPoint(x: pt.0, y: pt.1)) }
        }
        return p
    }

    private static func polygon(_ pts: [(Double, Double)]) -> Path {
        var p = polyline(pts)
        p.closeSubpath()
        return p
    }

    private static func circle(cx: Double, cy: Double, r: Double) -> Path {
        Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
    }

    private static func roundedRect(x: Double, y: Double, w: Double, h: Double, r: Double) -> Path {
        Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r)
    }

    private static func arc(cx: Double, cy: Double, r: Double, startDeg: Double, endDeg: Double) -> Path {
        var p = Path()
        p.addArc(center: CGPoint(x: cx, y: cy), radius: r,
                 startAngle: .degrees(startDeg), endAngle: .degrees(endDeg), clockwise: false)
        return p
    }
}
