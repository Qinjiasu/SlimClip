import Foundation

// MARK: - Mask geometry
//
// Everything here works in *normalised* image coordinates (0…1 on both axes), so the
// same stroke that was painted on a 400 pt preview lands in the right place on a
// 4032 px photo or on every frame of a 1080p video.

/// One point of a brush stroke, as a fraction of the image width / height.
struct ErasePoint: Equatable {
    var x: Double
    var y: Double

    init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }

    /// Keeps a point inside the image, so a finger that slides off the canvas cannot
    /// drag the mask outside the picture.
    func clamped() -> ErasePoint {
        ErasePoint(min(1, max(0, x)), min(1, max(0, y)))
    }
}

/// One continuous finger stroke. `radius` is a fraction of the shorter image edge.
struct EraseStroke: Identifiable, Equatable {
    let id: UUID
    var points: [ErasePoint]
    var radius: Double

    init(id: UUID = UUID(), points: [ErasePoint] = [], radius: Double = 0.035) {
        self.id = id
        self.points = points
        self.radius = radius
    }

    var isUsable: Bool {
        !points.isEmpty && radius > 0
    }
}

/// A rectangle the user dragged over the preview (used for the video watermark box).
struct EraseRegion: Equatable {
    var minX: Double
    var minY: Double
    var maxX: Double
    var maxY: Double

    init(minX: Double, minY: Double, maxX: Double, maxY: Double) {
        self.minX = minX
        self.minY = minY
        self.maxX = maxX
        self.maxY = maxY
    }

    static let empty = EraseRegion(minX: 0, minY: 0, maxX: 0, maxY: 0)

    /// Ordered, clamped and never smaller than a square of `margin`.
    func normalised(margin: Double = 0.006) -> EraseRegion {
        var x0 = min(max(0, minX), 1)
        var x1 = min(max(0, maxX), 1)
        var y0 = min(max(0, minY), 1)
        var y1 = min(max(0, maxY), 1)
        if x1 < x0 { swap(&x0, &x1) }
        if y1 < y0 { swap(&y0, &y1) }
        if x1 - x0 < margin {
            let mid = (x0 + x1) / 2
            x0 = max(0, mid - margin / 2)
            x1 = min(1, mid + margin / 2)
        }
        if y1 - y0 < margin {
            let mid = (y0 + y1) / 2
            y0 = max(0, mid - margin / 2)
            y1 = min(1, mid + margin / 2)
        }
        return EraseRegion(minX: x0, minY: y0, maxX: x1, maxY: y1)
    }

    var isUsable: Bool {
        maxX - minX > 0.004 && maxY - minY > 0.004
    }

    var width: Double { max(0, maxX - minX) }
    var height: Double { max(0, maxY - minY) }
    var center: ErasePoint { ErasePoint((minX + maxX) / 2, (minY + maxY) / 2) }
}

/// How the picked pixels are replaced.
enum EraseStyle: String, CaseIterable, Identifiable {
    case smart
    case blur
    case mosaic

    var id: String { rawValue }

    var title: String {
        switch self {
        case .smart: return L10n.t("Smart fill")
        case .blur: return L10n.t("Blur")
        case .mosaic: return L10n.t("Mosaic")
        }
    }

    var detail: String {
        switch self {
        case .smart: return L10n.t("Rebuilds the background from what surrounds the mark. Best for skies, walls and gradients.")
        case .blur: return L10n.t("Softens the area with its own colours. Fast and safe on busy photos.")
        case .mosaic: return L10n.t("Covers the mark with matching blocks. The classic way to hide a face or a plate.")
        }
    }

    var systemImage: String {
        switch self {
        case .smart: return "wand.and.stars"
        case .blur: return "drop.fill"
        case .mosaic: return "square.grid.3x3.fill"
        }
    }
}

// MARK: - Engine
//
// A self-contained, offline inpainting engine. It only ever touches memory: no model
// download, no network call, no dependency outside Foundation.
//
// Pipeline for `smart`:
//   1. paint the mask from the strokes / box, grow it a couple of pixels and feather
//      the outer edge, so the whole mark is covered and the join is soft;
//   2. crop a working rectangle around the mark (with context for the fill to read);
//   3. multi-scale diffusion: shrink the crop to a tiny image, solve the hole there
//      where everything is local, then refine downwards — this is what rebuilds
//      gradients and smooth backgrounds exactly;
//   4. two rounds of a shift-map texture pass: for every tile of the hole find the
//      nearby patch whose *known* edge pixels match best and copy it in with a window
//      blend. It only runs where the surroundings actually have texture;
//   5. one seam-smoothing sweep, then composite the filled pixels back through the
//      feathered mask so nothing outside it changes.
//
// `blur` and `mosaic` skip 3–5 and fill from the surrounding colours directly.
enum EraseCore {

    struct Options {
        var style: EraseStyle = .smart
        /// Copy surrounding texture into the hole. Off for video frames, where speed wins.
        var texture: Bool = true
        /// Grow + feather the mask edge. Always on for photos; video keeps it too.
        var feather: Bool = true

        init(style: EraseStyle = .smart, texture: Bool = true, feather: Bool = true) {
            self.style = style
            self.texture = texture
            self.feather = feather
        }
    }

    /// How far the feather grows the painted area, in pixels.
    private static let featherGrow = 2

    // MARK: Mask

    static func renderMask(
        width: Int,
        height: Int,
        strokes: [EraseStroke],
        regions: [EraseRegion],
        feather: Bool = true
    ) -> [UInt8] {
        guard width > 0, height > 0 else { return [] }
        var mask = [UInt8](repeating: 0, count: width * height)
        let shortSide = Double(min(width, height))

        for stroke in strokes where stroke.isUsable {
            let radius = max(1.0, stroke.radius * shortSide)
            let points = stroke.points
            if points.count == 1 {
                stamp(&mask, width, height, points[0].x * Double(width), points[0].y * Double(height), radius)
                continue
            }
            for index in 0..<(points.count - 1) {
                let ax = points[index].x * Double(width)
                let ay = points[index].y * Double(height)
                let bx = points[index + 1].x * Double(width)
                let by = points[index + 1].y * Double(height)
                let distance = ((bx - ax) * (bx - ax) + (by - ay) * (by - ay)).squareRoot()
                let steps = max(1, Int((distance / max(1.0, radius * 0.4)).rounded(.up)))
                for step in 0...steps {
                    let t = Double(step) / Double(steps)
                    stamp(&mask, width, height, ax + (bx - ax) * t, ay + (by - ay) * t, radius)
                }
            }
        }

        for region in regions {
            let box = region.normalised()
            guard box.isUsable else { continue }
            let x0 = max(0, Int((box.minX * Double(width)).rounded()))
            let x1 = min(width - 1, Int((box.maxX * Double(width)).rounded()))
            let y0 = max(0, Int((box.minY * Double(height)).rounded()))
            let y1 = min(height - 1, Int((box.maxY * Double(height)).rounded()))
            guard x1 >= x0, y1 >= y0 else { continue }
            for y in y0...y1 {
                let base = y * width
                for x in x0...x1 {
                    mask[base + x] = 255
                }
            }
        }

        if feather {
            dilate(&mask, width: width, height: height, radius: featherGrow)
            boxBlurMask(&mask, width: width, height: height, radius: 1)
        }
        return mask
    }

    static func isEmpty(mask: [UInt8]) -> Bool {
        for value in mask where value != 0 { return false }
        return true
    }

    /// Tight box around the painted pixels, in pixels of the buffer the mask was built for.
    static func bounds(of mask: [UInt8], width: Int, height: Int) -> (x0: Int, y0: Int, x1: Int, y1: Int)? {
        guard mask.count == width * height, let box = maskBounds(mask, width: width, height: height) else {
            return nil
        }
        return (box.x0, box.y0, box.x1, box.y1)
    }

    private static func stamp(_ mask: inout [UInt8], _ width: Int, _ height: Int, _ cx: Double, _ cy: Double, _ radius: Double) {
        let r2 = radius * radius
        let x0 = max(0, Int((cx - radius).rounded(.down)))
        let x1 = min(width - 1, Int((cx + radius).rounded(.up)))
        let y0 = max(0, Int((cy - radius).rounded(.down)))
        let y1 = min(height - 1, Int((cy + radius).rounded(.up)))
        guard x1 >= x0, y1 >= y0 else { return }
        for y in y0...y1 {
            let dy = Double(y) - cy
            let base = y * width
            for x in x0...x1 {
                let dx = Double(x) - cx
                if dx * dx + dy * dy <= r2 {
                    mask[base + x] = 255
                }
            }
        }
    }

    /// Grows the painted area outwards so the feather ramp sits *outside* the mark.
    /// Without this the soft edge would eat into the stroke and leave a ghost of the
    /// watermark showing through.
    private static func dilate(_ mask: inout [UInt8], width: Int, height: Int, radius: Int) {
        guard radius > 0 else { return }
        let source = mask
        for y in 0..<height {
            for x in 0..<width {
                if source[y * width + x] != 0 { continue }
                var found = false
                var dy = -radius
                while dy <= radius && !found {
                    let yy = y + dy
                    if yy >= 0 && yy < height {
                        var dx = -radius
                        while dx <= radius {
                            let xx = x + dx
                            if xx >= 0 && xx < width && source[yy * width + xx] != 0 {
                                found = true
                                break
                            }
                            dx += 1
                        }
                    }
                    dy += 1
                }
                if found {
                    mask[y * width + x] = 255
                }
            }
        }
    }

    /// One box average over the mask snapshot; a 3×3 radius keeps the stroke at 255 and
    /// ramps only its outer ring.
    private static func boxBlurMask(_ mask: inout [UInt8], width: Int, height: Int, radius: Int) {
        let source = mask
        for y in 0..<height {
            for x in 0..<width {
                var total = 0
                var count = 0
                var dy = -radius
                while dy <= radius {
                    let yy = y + dy
                    if yy >= 0 && yy < height {
                        var dx = -radius
                        while dx <= radius {
                            let xx = x + dx
                            if xx >= 0 && xx < width {
                                total += Int(source[yy * width + xx])
                                count += 1
                            }
                            dx += 1
                        }
                    }
                    dy += 1
                }
                mask[y * width + x] = UInt8(total / max(1, count))
            }
        }
    }

    // MARK: Fill

    /// Returns a new BGRA buffer with the masked pixels rebuilt. Pixels outside the mask
    /// are copied through unchanged.
    static func fill(pixels: [UInt8], width: Int, height: Int, mask: [UInt8], options: Options) -> [UInt8] {
        guard width > 0, height > 0, pixels.count >= width * height * 4, mask.count == width * height else {
            return pixels
        }
        guard let bounds = maskBounds(mask, width: width, height: height) else { return pixels }

        // Working rectangle: the mark plus enough surrounding context to read from.
        let span = max(bounds.x1 - bounds.x0 + 1, bounds.y1 - bounds.y0 + 1)
        let context = Int(min(max(32.0, Double(span) * 1.2), Double(max(width, height))))
        let rx0 = max(0, bounds.x0 - context)
        let ry0 = max(0, bounds.y0 - context)
        let rx1 = min(width - 1, bounds.x1 + context)
        let ry1 = min(height - 1, bounds.y1 + context)
        let cw = rx1 - rx0 + 1
        let ch = ry1 - ry0 + 1
        guard cw > 0, ch > 0 else { return pixels }

        var work = [UInt8](repeating: 0, count: cw * ch * 4)
        for y in 0..<ch {
            let srcStart = ((ry0 + y) * width + rx0) * 4
            let dstStart = y * cw * 4
            work.replaceSubrange(dstStart..<(dstStart + cw * 4), with: pixels[srcStart..<(srcStart + cw * 4)])
        }
        var m = [UInt8](repeating: 0, count: cw * ch)
        for y in 0..<ch {
            let srcStart = (ry0 + y) * width + rx0
            let dstStart = y * cw
            m.replaceSubrange(dstStart..<(dstStart + cw), with: mask[srcStart..<(srcStart + cw)])
        }

        let filled: [UInt8]
        switch options.style {
        case .blur:
            filled = blurFill(work, m, cw, ch)
        case .mosaic:
            filled = mosaicFill(work, m, cw, ch)
        case .smart:
            var result = pyramidFill(work, m, cw, ch)
            if options.texture {
                let first = patchPass(estimate: result, source: work, mask: m, width: cw, height: ch, trustIn: nil)
                result = first.pixels
                var valid = [UInt8](repeating: 0, count: cw * ch)
                for index in 0..<(cw * ch) {
                    if m[index] == 0 || first.trust[index] >= 0.35 {
                        valid[index] = 1
                    }
                }
                let second = patchPass(estimate: result, source: result, mask: m, width: cw, height: ch, trustIn: valid)
                result = second.pixels
                result = seamSmooth(result, m, cw, ch, iterations: 1)
            }
            filled = result
        }

        var out = pixels
        for y in 0..<ch {
            for x in 0..<cw {
                let mi = y * cw + x
                let alpha = Int(m[mi])
                if alpha == 0 { continue }
                let fi = mi * 4
                let di = ((ry0 + y) * width + (rx0 + x)) * 4
                if alpha >= 255 {
                    out[di] = filled[fi]
                    out[di + 1] = filled[fi + 1]
                    out[di + 2] = filled[fi + 2]
                } else {
                    let inverse = 255 - alpha
                    out[di] = UInt8((Int(filled[fi]) * alpha + Int(out[di]) * inverse) / 255)
                    out[di + 1] = UInt8((Int(filled[fi + 1]) * alpha + Int(out[di + 1]) * inverse) / 255)
                    out[di + 2] = UInt8((Int(filled[fi + 2]) * alpha + Int(out[di + 2]) * inverse) / 255)
                }
            }
        }
        return out
    }

    // MARK: Bounds

    private struct Bounds {
        let x0: Int
        let y0: Int
        let x1: Int
        let y1: Int
    }

    private static func maskBounds(_ mask: [UInt8], width: Int, height: Int) -> Bounds? {
        var x0 = width
        var y0 = height
        var x1 = -1
        var y1 = -1
        for y in 0..<height {
            let base = y * width
            for x in 0..<width where mask[base + x] != 0 {
                if x < x0 { x0 = x }
                if x > x1 { x1 = x }
                if y < y0 { y0 = y }
                if y > y1 { y1 = y }
            }
        }
        guard x1 >= 0 else { return nil }
        return Bounds(x0: x0, y0: y0, x1: x1, y1: y1)
    }

    // MARK: Diffusion (multi-scale)

    private static func knownMean(_ pixels: [UInt8], _ mask: [UInt8], _ width: Int, _ height: Int) -> (Double, Double, Double) {
        var r = 0.0
        var g = 0.0
        var b = 0.0
        var count = 0
        for index in 0..<(width * height) where mask[index] == 0 {
            let offset = index * 4
            b += Double(pixels[offset])
            g += Double(pixels[offset + 1])
            r += Double(pixels[offset + 2])
            count += 1
        }
        guard count > 0 else { return (128, 128, 128) }
        return (b / Double(count), g / Double(count), r / Double(count))
    }

    private struct Level {
        var pixels: [UInt8]
        var mask: [UInt8]
        var width: Int
        var height: Int
    }

    private static func downsample(_ pixels: [UInt8], _ mask: [UInt8], _ width: Int, _ height: Int) -> Level {
        let nw = max(1, width / 2)
        let nh = max(1, height / 2)
        var out = [UInt8](repeating: 0, count: nw * nh * 4)
        var mout = [UInt8](repeating: 0, count: nw * nh)
        for y in 0..<nh {
            for x in 0..<nw {
                var sums = (0, 0, 0)
                var count = 0
                var anyUnknown = false
                for dy in 0..<2 {
                    let sy = min(height - 1, y * 2 + dy)
                    for dx in 0..<2 {
                        let sx = min(width - 1, x * 2 + dx)
                        let index = sy * width + sx
                        if (mask[index]) != 0 {
                            anyUnknown = true
                            continue
                        }
                        let offset = index * 4
                        sums.0 += Int(pixels[offset])
                        sums.1 += Int(pixels[offset + 1])
                        sums.2 += Int(pixels[offset + 2])
                        count += 1
                    }
                }
                let di = (y * nw + x) * 4
                if count > 0 {
                    out[di] = UInt8(Int((Double(sums.0) / Double(count)).rounded()))
                    out[di + 1] = UInt8(Int((Double(sums.1) / Double(count)).rounded()))
                    out[di + 2] = UInt8(Int((Double(sums.2) / Double(count)).rounded()))
                }
                out[di + 3] = 255
                mout[y * nw + x] = anyUnknown ? 255 : 0
            }
        }
        return Level(pixels: out, mask: mout, width: nw, height: nh)
    }

    /// Fills the hole by solving it on a tiny copy of the crop first, then refining the
    /// solution downwards. Returns three float planes (B, G, R) at full crop size.
    private static func pyramidEstimate(_ pixels: [UInt8], _ mask: [UInt8], _ width: Int, _ height: Int) -> [Double] {
        var levels: [Level] = []
        var current = Level(pixels: pixels, mask: mask, width: width, height: height)
        var cw = width
        var ch = height
        while levels.count < 6 && min(cw, ch) > 8 {
            levels.append(current)
            current = downsample(current.pixels, current.mask, current.width, current.height)
            cw = current.width
            ch = current.height
        }
        levels.append(current)

        // Coarsest level: everything is local here, so plain relaxation converges fast.
        let level = levels[levels.count - 1]
        let mean = knownMean(level.pixels, level.mask, level.width, level.height)
        var planes = [Double](repeating: 0, count: level.width * level.height * 3)
        var known = [Bool](repeating: false, count: level.width * level.height)
        for index in 0..<(level.width * level.height) {
            let offset = index * 4
            if level.mask[index] != 0 {
                planes[index * 3] = mean.0
                planes[index * 3 + 1] = mean.1
                planes[index * 3 + 2] = mean.2
            } else {
                planes[index * 3] = Double(level.pixels[offset])
                planes[index * 3 + 1] = Double(level.pixels[offset + 1])
                planes[index * 3 + 2] = Double(level.pixels[offset + 2])
                known[index] = true
            }
        }
        relax(&planes, &known, level.width, level.height, iterations: 60, epsilon: 0.01)

        // Down through the finer levels.
        var coarse = level
        if levels.count >= 2 {
            for depth in stride(from: levels.count - 2, through: 0, by: -1) {
                let fine = levels[depth]
                var newPlanes = [Double](repeating: 0, count: fine.width * fine.height * 3)
                var newKnown = [Bool](repeating: false, count: fine.width * fine.height)
                for index in 0..<(fine.width * fine.height) {
                    let offset = index * 4
                    if fine.mask[index] != 0 {
                        let x = index % fine.width
                        let y = index / fine.width
                        let fx = (Double(x) + 0.5) / 2.0 - 0.5
                        let fy = (Double(y) + 0.5) / 2.0 - 0.5
                        let cx0 = max(0, min(coarse.width - 1, Int(fx.rounded(.down))))
                        let cy0 = max(0, min(coarse.height - 1, Int(fy.rounded(.down))))
                        let cx1 = min(coarse.width - 1, cx0 + 1)
                        let cy1 = min(coarse.height - 1, cy0 + 1)
                        let tx = max(0, min(1, fx - Double(cx0)))
                        let ty = max(0, min(1, fy - Double(cy0)))
                        for channel in 0..<3 {
                            let a = planes[(cy0 * coarse.width + cx0) * 3 + channel] * (1 - tx)
                                + planes[(cy0 * coarse.width + cx1) * 3 + channel] * tx
                            let b = planes[(cy1 * coarse.width + cx0) * 3 + channel] * (1 - tx)
                                + planes[(cy1 * coarse.width + cx1) * 3 + channel] * tx
                            newPlanes[index * 3 + channel] = a * (1 - ty) + b * ty
                        }
                    } else {
                        newPlanes[index * 3] = Double(fine.pixels[offset])
                        newPlanes[index * 3 + 1] = Double(fine.pixels[offset + 1])
                        newPlanes[index * 3 + 2] = Double(fine.pixels[offset + 2])
                        newKnown[index] = true
                    }
                }
                planes = newPlanes
                known = newKnown
                coarse = fine
                relax(&planes, &known, fine.width, fine.height, iterations: 10, epsilon: 0)
            }
        }
        return planes
    }

    /// Jacobi relaxation of the unknown pixels towards their neighbours; known pixels
    /// are pinned. Known neighbours count double, which keeps edges crisp.
    private static func relax(_ planes: inout [Double], _ known: inout [Bool], _ width: Int, _ height: Int, iterations: Int, epsilon: Double) {
        guard width > 2, height > 2 else { return }
        var source = [Double](repeating: 0, count: width * height)
        for _ in 0..<iterations {
            var change = 0.0
            for channel in 0..<3 {
                for index in 0..<(width * height) {
                    source[index] = planes[index * 3 + channel]
                }
                for y in 0..<height {
                    for x in 0..<width {
                        let index = y * width + x
                        if known[index] { continue }
                        var total = 0.0
                        var weight = 0.0
                        if x > 0 {
                            let j = index - 1
                            let w = known[j] ? 2.0 : 1.0
                            total += source[j] * w
                            weight += w
                        }
                        if x < width - 1 {
                            let j = index + 1
                            let w = known[j] ? 2.0 : 1.0
                            total += source[j] * w
                            weight += w
                        }
                        if y > 0 {
                            let j = index - width
                            let w = known[j] ? 2.0 : 1.0
                            total += source[j] * w
                            weight += w
                        }
                        if y < height - 1 {
                            let j = index + width
                            let w = known[j] ? 2.0 : 1.0
                            total += source[j] * w
                            weight += w
                        }
                        if weight > 0 {
                            let value = total / weight
                            change += abs(value - source[index])
                            planes[index * 3 + channel] = value
                        }
                    }
                }
            }
            if epsilon > 0 && change / Double(max(1, width * height)) < epsilon {
                break
            }
        }
    }

    private static func pyramidFill(_ pixels: [UInt8], _ mask: [UInt8], _ width: Int, _ height: Int) -> [UInt8] {
        let planes = pyramidEstimate(pixels, mask, width, height)
        var out = pixels
        for index in 0..<(width * height) where mask[index] != 0 {
            let offset = index * 4
            out[offset] = clampByte(planes[index * 3])
            out[offset + 1] = clampByte(planes[index * 3 + 1])
            out[offset + 2] = clampByte(planes[index * 3 + 2])
        }
        return out
    }

    private static func clampByte(_ value: Double) -> UInt8 {
        UInt8(max(0, min(255, value.rounded())))
    }

    // MARK: Texture (shift map)

    /// Mean absolute high-frequency energy of the untouched pixels: how textured the
    /// surroundings are. Smooth areas skip the texture pass entirely.
    private static func localContrast(_ pixels: [UInt8], _ mask: [UInt8], _ width: Int, _ height: Int) -> Double {
        guard width > 2, height > 2 else { return 0 }
        var total = 0.0
        var count = 0
        for y in 1..<(height - 1) {
            let base = y * width
            for x in 1..<(width - 1) {
                let index = base + x
                if mask[index] != 0 { continue }
                let offset = index * 4
                var sums = (0, 0, 0)
                for dy in [-1, 1] {
                    for dx in [-1, 1] {
                        let q = ((y + dy) * width + (x + dx)) * 4
                        sums.0 += Int(pixels[q])
                        sums.1 += Int(pixels[q + 1])
                        sums.2 += Int(pixels[q + 2])
                    }
                }
                total += abs(Double(pixels[offset]) - Double(sums.0) / 4.0)
                total += abs(Double(pixels[offset + 1]) - Double(sums.1) / 4.0)
                total += abs(Double(pixels[offset + 2]) - Double(sums.2) / 4.0)
                count += 3
            }
        }
        guard count > 0 else { return 0 }
        return total / Double(count)
    }

    private struct PatchResult {
        let pixels: [UInt8]
        /// Per-pixel accumulated confidence, used as the source mask for round two.
        let trust: [Double]
    }

    /// Copies matching patches from around the hole into it, window-blended so there are
    /// no visible tile borders. `trustIn` marks pixels that may be used as a source;
    /// nil means "everything outside the mask".
    private static func patchPass(
        estimate: [UInt8],
        source: [UInt8],
        mask: [UInt8],
        width: Int,
        height: Int,
        trustIn: [UInt8]?,
        tile: Int = 12,
        stride: Int = 8
    ) -> PatchResult {
        var valid = [UInt8](repeating: 0, count: width * height)
        if let trustIn, trustIn.count == width * height {
            valid = trustIn
        } else {
            for index in 0..<(width * height) where mask[index] == 0 {
                valid[index] = 1
            }
        }

        let contrast = localContrast(source, mask, width, height)
        var trust = [Double](repeating: 0, count: width * height)
        guard contrast >= 8.0 else {
            return PatchResult(pixels: estimate, trust: trust)
        }
        let tau = max(12.0, 1.6 * contrast)

        var offsets: [(Int, Int)] = []
        for distance in [tile, tile + 4, 2 * tile, 2 * tile + 6, 3 * tile, 4 * tile, 6 * tile] {
            for k in 0..<16 {
                let angle = 2 * Double.pi * Double(k) / 16.0
                offsets.append((
                    Int((cos(angle) * Double(distance)).rounded()),
                    Int((sin(angle) * Double(distance)).rounded())
                ))
            }
        }

        var acc = [Double](repeating: 0, count: width * height * 3)
        var weight = [Double](repeating: 0, count: width * height)

        var ty = 0
        while ty < height {
            var tx = 0
            while tx < width {
                let tx1 = min(width, tx + tile)
                let ty1 = min(height, ty + tile)
                let tw = tx1 - tx
                let th = ty1 - ty
                guard tw > 0, th > 0 else { tx += stride; continue }

                var unknown = 0
                var knownCount = 0
                for y in ty..<ty1 {
                    let base = y * width
                    for x in tx..<tx1 {
                        if mask[base + x] != 0 {
                            unknown += 1
                        } else {
                            knownCount += 1
                        }
                    }
                }
                guard unknown > 0 else { tx += stride; continue }

                var bestOffset: (Int, Int)?
                var bestScore = Double.greatestFiniteMagnitude
                for (ox, oy) in offsets {
                    let sx0 = tx + ox
                    let sy0 = ty + oy
                    if sx0 < 0 || sy0 < 0 || sx0 + tw > width || sy0 + th > height { continue }
                    var usable = 0
                    for y in sy0..<(sy0 + th) {
                        let base = y * width
                        for x in sx0..<(sx0 + tw) where valid[base + x] != 0 {
                            usable += 1
                        }
                    }
                    if usable < (tw * th) / 2 { continue }

                    var score = 0.0
                    var n = 0
                    for y in ty..<ty1 {
                        let dbase = y * width
                        let sbase = (sy0 + (y - ty)) * width + sx0
                        for x in tx..<tx1 {
                            let di = dbase + x
                            if mask[di] != 0 { continue }
                            let si = (sbase + (x - tx)) * 4
                            let o = di * 4
                            score += abs(Double(source[si]) - Double(source[o]))
                            score += abs(Double(source[si + 1]) - Double(source[o + 1]))
                            score += abs(Double(source[si + 2]) - Double(source[o + 2]))
                            n += 3
                        }
                    }
                    if n == 0 {
                        for y in ty..<ty1 {
                            let dbase = y * width
                            let sbase = (sy0 + (y - ty)) * width + sx0
                            for x in tx..<tx1 {
                                let di = dbase + x
                                let si = (sbase + (x - tx)) * 4
                                let o = di * 4
                                score += abs(Double(source[si]) - Double(estimate[o]))
                                score += abs(Double(source[si + 1]) - Double(estimate[o + 1]))
                                score += abs(Double(source[si + 2]) - Double(estimate[o + 2]))
                                n += 3
                            }
                        }
                    }
                    if n == 0 { continue }
                    score /= Double(n)
                    if score < bestScore {
                        bestScore = score
                        bestOffset = (ox, oy)
                    }
                }

                if let (ox, oy) = bestOffset {
                    var confidence = knownCount > 0
                        ? 1.0 - bestScore / tau
                        : 0.45 * (1.0 - bestScore / (2.0 * tau))
                    if confidence < 0 { confidence = 0 }
                    if confidence > 0.0005 {
                        for y in ty..<ty1 {
                            let dbase = y * width
                            let sbase = (oy + (y - ty)) * width + ox
                            let wy = pow(sin(Double.pi * (Double(y - ty) + 0.5) / Double(th)), 2)
                            for x in tx..<tx1 {
                                let di = dbase + x
                                if mask[di] == 0 { continue }
                                if valid[sbase + (x - tx)] == 0 { continue }
                                let wx = pow(sin(Double.pi * (Double(x - tx) + 0.5) / Double(tw)), 2)
                                let w = wx * wy * confidence
                                let si = (sbase + (x - tx)) * 4
                                acc[di * 3] += Double(source[si]) * w
                                acc[di * 3 + 1] += Double(source[si + 1]) * w
                                acc[di * 3 + 2] += Double(source[si + 2]) * w
                                weight[di] += w
                            }
                        }
                    }
                }
                tx += stride
            }
            ty += stride
        }

        var out = estimate
        for index in 0..<(width * height) where mask[index] != 0 && weight[index] > 0.0005 {
            let offset = index * 4
            var share = weight[index]
            if share > 0.95 { share = 0.95 }
            for channel in 0..<3 {
                let value = Double(estimate[offset + channel]) * (1 - share)
                    + (acc[index * 3 + channel] / weight[index]) * share
                out[offset + channel] = clampByte(value)
            }
            trust[index] = weight[index]
        }
        return PatchResult(pixels: out, trust: trust)
    }

    /// Softens the 1-pixel seams a window blend can leave.
    private static func seamSmooth(_ pixels: [UInt8], _ mask: [UInt8], _ width: Int, _ height: Int, iterations: Int) -> [UInt8] {
        var current = pixels
        guard width > 2, height > 2 else { return current }
        for _ in 0..<iterations {
            var next = current
            for y in 0..<height {
                for x in 0..<width {
                    let index = y * width + x
                    if mask[index] == 0 { continue }
                    var sums = (0, 0, 0)
                    var count = 0
                    for dy in -1...1 {
                        let yy = y + dy
                        if yy < 0 || yy >= height { continue }
                        for dx in -1...1 {
                            let xx = x + dx
                            if xx < 0 || xx >= width { continue }
                            let q = (yy * width + xx) * 4
                            sums.0 += Int(current[q])
                            sums.1 += Int(current[q + 1])
                            sums.2 += Int(current[q + 2])
                            count += 1
                        }
                    }
                    if count > 0 {
                        let o = index * 4
                        next[o] = UInt8(sums.0 / count)
                        next[o + 1] = UInt8(sums.1 / count)
                        next[o + 2] = UInt8(sums.2 / count)
                    }
                }
            }
            current = next
        }
        return current
    }

    // MARK: Blur / mosaic

    private static func blurFill(_ pixels: [UInt8], _ mask: [UInt8], _ width: Int, _ height: Int) -> [UInt8] {
        var current = pixels
        let mean = knownMean(pixels, mask, width, height)
        for index in 0..<(width * height) where mask[index] != 0 {
            let offset = index * 4
            current[offset] = UInt8(max(0, min(255, mean.0.rounded())))
            current[offset + 1] = UInt8(max(0, min(255, mean.1.rounded())))
            current[offset + 2] = UInt8(max(0, min(255, mean.2.rounded())))
        }
        for radius in [1, 2, 4, 8, 16] {
            var next = current
            let step = max(1, radius / 2)
            for y in 0..<height {
                for x in 0..<width {
                    let index = y * width + x
                    if mask[index] == 0 { continue }
                    var sums = (0, 0, 0)
                    var count = 0
                    var dy = -radius
                    while dy <= radius {
                        let yy = y + dy
                        if yy >= 0 && yy < height {
                            var dx = -radius
                            while dx <= radius {
                                let xx = x + dx
                                if xx >= 0 && xx < width {
                                    let q = (yy * width + xx) * 4
                                    sums.0 += Int(current[q])
                                    sums.1 += Int(current[q + 1])
                                    sums.2 += Int(current[q + 2])
                                    count += 1
                                }
                                dx += step
                            }
                        }
                        dy += step
                    }
                    if count > 0 {
                        let o = index * 4
                        next[o] = UInt8(sums.0 / count)
                        next[o + 1] = UInt8(sums.1 / count)
                        next[o + 2] = UInt8(sums.2 / count)
                    }
                }
            }
            current = next
        }
        return current
    }

    private static func mosaicFill(_ pixels: [UInt8], _ mask: [UInt8], _ width: Int, _ height: Int, block: Int = 10) -> [UInt8] {
        var out = pixels
        var by = 0
        while by < height {
            var bx = 0
            while bx < width {
                let bx1 = min(width, bx + block)
                let by1 = min(height, by + block)

                var hasUnknown = false
                for y in by..<by1 {
                    for x in bx..<bx1 where mask[y * width + x] != 0 {
                        hasUnknown = true
                        break
                    }
                    if hasUnknown { break }
                }
                if !hasUnknown {
                    bx += block
                    continue
                }

                var best: (Double, Double, Double)?
                var bestScore = Double.greatestFiniteMagnitude
                for distance in [block * 2, block * 3, block * 5, block * 8] {
                    for k in 0..<12 {
                        let angle = 2 * Double.pi * Double(k) / 12.0
                        let ox = Int((cos(angle) * Double(distance) / Double(block)).rounded()) * block
                        let oy = Int((sin(angle) * Double(distance) / Double(block)).rounded()) * block
                        let sx = bx + ox
                        let sy = by + oy
                        if sx < 0 || sy < 0 || sx + block > width || sy + block > height { continue }
                        var sums = (0, 0, 0)
                        var count = 0
                        var clean = true
                        for y in sy..<min(height, sy + block) {
                            for x in sx..<min(width, sx + block) {
                                if mask[y * width + x] != 0 {
                                    clean = false
                                } else {
                                    let o = (y * width + x) * 4
                                    sums.0 += Int(pixels[o])
                                    sums.1 += Int(pixels[o + 1])
                                    sums.2 += Int(pixels[o + 2])
                                    count += 1
                                }
                            }
                        }
                        if count == 0 || !clean { continue }
                        let mean = (Double(sums.0) / Double(count),
                                    Double(sums.1) / Double(count),
                                    Double(sums.2) / Double(count))
                        let reference = (by * width + bx) * 4
                        let score = abs(mean.0 - Double(pixels[reference]))
                        if score < bestScore {
                            bestScore = score
                            best = mean
                        }
                    }
                }

                if let best {
                    for y in by..<by1 {
                        for x in bx..<bx1 where mask[y * width + x] != 0 {
                            let o = (y * width + x) * 4
                            out[o] = clampByte(best.0)
                            out[o + 1] = clampByte(best.1)
                            out[o + 2] = clampByte(best.2)
                        }
                    }
                }
                bx += block
            }
            by += block
        }
        return out
    }
}
