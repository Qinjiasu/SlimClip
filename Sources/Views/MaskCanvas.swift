import SwiftUI
import UIKit

/// Where an aspect-fit image actually sits inside a box. Everything that maps a finger
/// position to an image position goes through this, so the mask the user paints lands on
/// the pixels the engine works on.
enum AspectFit {
    static func rect(imageSize: CGSize, in container: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0,
              container.width > 0, container.height > 0 else {
            return CGRect(origin: .zero, size: container)
        }
        let scale = min(container.width / imageSize.width, container.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(
            x: (container.width - size.width) / 2,
            y: (container.height - size.height) / 2,
            width: size.width,
            height: size.height
        )
    }
}

/// The photo canvas: the picture, the strokes painted over it, and the gestures that
/// turn a finger into normalised mask geometry.
///
/// Drawing and moving are separate modes on purpose — a drag that both paints and pans is
/// how watermark tools end up putting marks in the wrong place.
struct MaskCanvas: View {
    let image: UIImage
    @Binding var strokes: [EraseStroke]
    @Binding var brushRadius: Double
    @Binding var zoom: CGFloat
    @Binding var pan: CGSize
    let tool: CanvasTool
    /// Long-press-and-hold comparison with the original.
    var showingOriginal: Bool = false

    @State private var liveStroke: EraseStroke?
    @State private var panStart: CGSize?

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let fit = AspectFit.rect(imageSize: image.size, in: size)

            ZStack {
                // The picture and the paint, scaled and shifted by pinch / move.
                ZStack {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: size.width, height: size.height)

                    if !showingOriginal {
                        Canvas { context, canvasSize in
                            let canvasFit = AspectFit.rect(imageSize: image.size, in: canvasSize)
                            for stroke in strokes {
                                draw(stroke, in: &context, fit: canvasFit)
                            }
                            if let liveStroke {
                                draw(liveStroke, in: &context, fit: canvasFit)
                            }
                        }
                        .frame(width: size.width, height: size.height)
                        .allowsHitTesting(false)
                    }
                }
                .scaleEffect(zoom)
                .offset(pan)
                .frame(width: size.width, height: size.height)

                // A touch layer that is *not* transformed, so a finger position is always
                // reported in the same space the image rectangle was measured in.
                Color.clear
                    .contentShape(Rectangle())
                    .frame(width: size.width, height: size.height)
                    .gesture(gesture(fit: fit, container: size))
                    .simultaneousGesture(
                        MagnificationGesture()
                            .onChanged { value in
                                zoom = min(4, max(1, value))
                                if zoom == 1 { pan = .zero }
                            }
                    )
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(SCTheme.hairline.opacity(0.5), lineWidth: 0.5)
        )
        .overlay(alignment: .topTrailing) {
            if zoom > 1.01 {
                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        zoom = 1
                        pan = .zero
                    }
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(.black.opacity(0.45)))
                }
                .buttonStyle(.plain)
                .padding(10)
            }
        }
    }

    // MARK: Gestures

    private func gesture(fit: CGRect, container: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                if tool == .move {
                    if panStart == nil { panStart = pan }
                    let start = panStart ?? .zero
                    pan = CGSize(
                        width: start.width + value.translation.width,
                        height: start.height + value.translation.height
                    )
                    return
                }
                let point = normalise(value.location, fit: fit, container: container)
                if liveStroke == nil {
                    liveStroke = EraseStroke(points: [point], radius: brushRadius)
                } else {
                    liveStroke?.points.append(point)
                }
            }
            .onEnded { _ in
                panStart = nil
                if tool == .move { return }
                if let stroke = liveStroke, stroke.isUsable {
                    strokes.append(stroke)
                }
                liveStroke = nil
            }
    }

    /// Finger position (in the untransformed container) to normalised image coordinates.
    private func normalise(_ location: CGPoint, fit: CGRect, container: CGSize) -> ErasePoint {
        let centre = CGPoint(x: container.width / 2, y: container.height / 2)
        let content = CGPoint(
            x: (location.x - centre.x - pan.width) / zoom + centre.x,
            y: (location.y - centre.y - pan.height) / zoom + centre.y
        )
        guard fit.width > 0, fit.height > 0 else { return ErasePoint(0, 0) }
        return ErasePoint(
            Double((content.x - fit.minX) / fit.width),
            Double((content.y - fit.minY) / fit.height)
        ).clamped()
    }

    // MARK: Drawing

    private func point(_ point: ErasePoint, fit: CGRect) -> CGPoint {
        CGPoint(x: fit.minX + point.x * fit.width, y: fit.minY + point.y * fit.height)
    }

    private func draw(_ stroke: EraseStroke, in context: inout GraphicsContext, fit: CGRect) {
        let radius = max(1, stroke.radius * Double(min(fit.width, fit.height)))
        guard !stroke.points.isEmpty else { return }
        let tint = SCTheme.accent.opacity(0.42)

        if stroke.points.count == 1 {
            let centre = point(stroke.points[0], fit: fit)
            let rect = CGRect(
                x: centre.x - radius,
                y: centre.y - radius,
                width: radius * 2,
                height: radius * 2
            )
            context.fill(Path(ellipseIn: rect), with: .color(tint))
            return
        }

        var path = Path()
        path.move(to: point(stroke.points[0], fit: fit))
        for item in stroke.points.dropFirst() {
            path.addLine(to: point(item, fit: fit))
        }
        context.stroke(
            path,
            with: .color(tint),
            style: StrokeStyle(lineWidth: radius * 2, lineCap: .round, lineJoin: .round)
        )
    }
}

enum CanvasTool: String, CaseIterable, Identifiable {
    case brush
    case move

    var id: String { rawValue }

    var title: String {
        switch self {
        case .brush: return L10n.t("Brush")
        case .move: return L10n.t("Move")
        }
    }

    var systemImage: String {
        switch self {
        case .brush: return "paintbrush.pointed.fill"
        case .move: return "hand.draw.fill"
        }
    }
}

/// The video canvas: the poster frame plus a box the user drags over the watermark.
///
/// Drag inside the box to move it, drag a corner to resize it, drag on empty space to
/// start a new box.
struct RegionCanvas: View {
    let image: UIImage
    @Binding var region: EraseRegion

    @State private var dragMode: DragMode = .none
    @State private var startRegion: EraseRegion?

    private enum DragMode: Equatable {
        case none
        case move
        case corner(Int)
        case create
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let fit = AspectFit.rect(imageSize: image.size, in: size)

            ZStack {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size.width, height: size.height)

                if region.isUsable {
                    let box = rect(region, fit: fit)
                    Rectangle()
                        .fill(SCTheme.accent.opacity(0.22))
                        .overlay(
                            Rectangle()
                                .strokeBorder(SCTheme.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        )
                        .frame(width: box.width, height: box.height)
                        .position(x: box.midX, y: box.midY)
                        .allowsHitTesting(false)

                    ForEach(0..<4, id: \.self) { corner in
                        Circle()
                            .fill(.white)
                            .overlay(Circle().strokeBorder(SCTheme.accent, lineWidth: 2))
                            .frame(width: 20, height: 20)
                            .position(cornerPoint(corner, box: box))
                            .allowsHitTesting(false)
                    }
                }
            }
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
            .gesture(drag(fit: fit, container: size))
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(SCTheme.hairline.opacity(0.5), lineWidth: 0.5)
        )
    }

    private func drag(fit: CGRect, container: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                let location = normalise(value.location, fit: fit)
                let origin = normalise(value.startLocation, fit: fit)

                if dragMode == .none {
                    dragMode = decideMode(at: origin)
                    startRegion = region
                }

                switch dragMode {
                case .move:
                    guard let startRegion else { return }
                    let dx = location.x - origin.x
                    let dy = location.y - origin.y
                    region = moved(startRegion, dx: dx, dy: dy)
                case .corner(let corner):
                    guard let startRegion else { return }
                    region = resized(startRegion, corner: corner, to: location)
                case .create:
                    let x0 = min(origin.x, location.x)
                    let x1 = max(origin.x, location.x)
                    let y0 = min(origin.y, location.y)
                    let y1 = max(origin.y, location.y)
                    region = EraseRegion(minX: x0, minY: y0, maxX: x1, maxY: y1)
                case .none:
                    break
                }
            }
            .onEnded { _ in
                dragMode = .none
                startRegion = nil
                region = region.normalised()
            }
    }

    private func decideMode(at point: ErasePoint) -> DragMode {
        guard region.isUsable else { return .create }
        let box = region.normalised()
        let tolerance = 0.045
        let corners = [
            ErasePoint(box.minX, box.minY),
            ErasePoint(box.maxX, box.minY),
            ErasePoint(box.minX, box.maxY),
            ErasePoint(box.maxX, box.maxY)
        ]
        for (index, corner) in corners.enumerated() {
            if abs(corner.x - point.x) < tolerance && abs(corner.y - point.y) < tolerance {
                return .corner(index)
            }
        }
        if point.x > box.minX, point.x < box.maxX, point.y > box.minY, point.y < box.maxY {
            return .move
        }
        return .create
    }

    private func moved(_ region: EraseRegion, dx: Double, dy: Double) -> EraseRegion {
        let box = region.normalised()
        let clampedX = min(max(0, box.minX + dx), 1 - (box.maxX - box.minX))
        let clampedY = min(max(0, box.minY + dy), 1 - (box.maxY - box.minY))
        return EraseRegion(
            minX: clampedX,
            minY: clampedY,
            maxX: clampedX + (box.maxX - box.minX),
            maxY: clampedY + (box.maxY - box.minY)
        )
    }

    private func resized(_ region: EraseRegion, corner: Int, to point: ErasePoint) -> EraseRegion {
        var box = region.normalised()
        switch corner {
        case 0:
            box.minX = min(point.x, box.maxX - 0.01)
            box.minY = min(point.y, box.maxY - 0.01)
        case 1:
            box.maxX = max(point.x, box.minX + 0.01)
            box.minY = min(point.y, box.maxY - 0.01)
        case 2:
            box.minX = min(point.x, box.maxX - 0.01)
            box.maxY = max(point.y, box.minY + 0.01)
        default:
            box.maxX = max(point.x, box.minX + 0.01)
            box.maxY = max(point.y, box.minY + 0.01)
        }
        return box
    }

    private func normalise(_ location: CGPoint, fit: CGRect) -> ErasePoint {
        guard fit.width > 0, fit.height > 0 else { return ErasePoint(0, 0) }
        return ErasePoint(
            Double((location.x - fit.minX) / fit.width),
            Double((location.y - fit.minY) / fit.height)
        ).clamped()
    }

    private func rect(_ region: EraseRegion, fit: CGRect) -> CGRect {
        let box = region.normalised()
        return CGRect(
            x: fit.minX + box.minX * fit.width,
            y: fit.minY + box.minY * fit.height,
            width: max(2, box.width * fit.width),
            height: max(2, box.height * fit.height)
        )
    }

    private func cornerPoint(_ corner: Int, box: CGRect) -> CGPoint {
        switch corner {
        case 0: return CGPoint(x: box.minX, y: box.minY)
        case 1: return CGPoint(x: box.maxX, y: box.minY)
        case 2: return CGPoint(x: box.minX, y: box.maxY)
        default: return CGPoint(x: box.maxX, y: box.maxY)
        }
    }
}
