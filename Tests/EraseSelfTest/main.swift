// Standalone self-test for SlimClip's erase engine (1.1.0).
//
// It is not part of the iOS target (project.yml only builds Sources/ and Resources/).
// `EraseCore` only imports Foundation, so this runs anywhere a Swift toolchain exists:
//
//   xcrun swiftc -O -o /tmp/erase-selftest \
//     Tests/EraseSelfTest/main.swift \
//     Sources/Support/L10n.swift Sources/Services/EraseCore.swift
//   /tmp/erase-selftest
//
// It builds synthetic pictures whose true content is known (a sky gradient, a hill, a
// fine checkerboard, noise), paints a mask over a region, runs the same engine the app
// uses and checks the three things that matter for a watermark remover:
//   * the filled pixels come back close to the truth (no white ghost, no flat blob),
//   * the edge against the untouched pixels does not step (no visible seam),
//   * pixels outside the mask are byte-for-byte untouched.
//
// The numbers below were tuned against a reference implementation of the same algorithm;
// they are regression limits, not ideals.

import Foundation

setvbuf(stdout, nil, _IONBF, 0)

var failures: [String] = []

func check(_ condition: Bool, _ message: String) {
    if condition {
        print("  ok   \(message)")
    } else {
        print("  FAIL \(message)")
        failures.append(message)
    }
}

// MARK: - Synthetic pictures (BGRA)

func makeGradient(_ width: Int, _ height: Int) -> [UInt8] {
    var pixels = [UInt8](repeating: 255, count: width * height * 4)
    for y in 0..<height {
        let t = Double(y) / Double(max(1, height - 1))
        let r = 120 + (230 - 120) * t
        let g = 170 + (220 - 170) * t
        let b = 220 + (200 - 220) * t
        for x in 0..<width {
            let offset = (y * width + x) * 4
            pixels[offset] = UInt8(b.rounded())
            pixels[offset + 1] = UInt8(g.rounded())
            pixels[offset + 2] = UInt8(r.rounded())
        }
    }
    return pixels
}

func makeSkyAndHill(_ width: Int, _ height: Int) -> [UInt8] {
    var pixels = makeGradient(width, height)
    for y in 0..<height {
        for x in 0..<width {
            let hill = Int(20 * sin(Double(x) / 18.0))
            if y > Int(Double(height) * 0.62) + hill {
                let offset = (y * width + x) * 4
                pixels[offset] = 60
                pixels[offset + 1] = 110
                pixels[offset + 2] = 70
            }
        }
    }
    return pixels
}

func makeChecker(_ width: Int, _ height: Int, cell: Int = 6) -> [UInt8] {
    var pixels = [UInt8](repeating: 255, count: width * height * 4)
    for y in 0..<height {
        for x in 0..<width {
            let on = ((x / cell) + (y / cell)) % 2 == 0
            let value: UInt8 = on ? 220 : 60
            let offset = (y * width + x) * 4
            pixels[offset] = value
            pixels[offset + 1] = value
            pixels[offset + 2] = value
        }
    }
    return pixels
}

func makeNoise(_ width: Int, _ height: Int, seed: UInt64 = 7) -> [UInt8] {
    var generator = SplitMix64(seed: seed)
    var pixels = [UInt8](repeating: 255, count: width * height * 4)
    for y in 0..<height {
        for x in 0..<width {
            let base = 90 + 30 * sin(Double(x) / 9.0) * cos(Double(y) / 11.0)
            let jitter = Double(generator.next() % 37) - 18
            let value = UInt8(max(0, min(255, (base + jitter).rounded())))
            let offset = (y * width + x) * 4
            pixels[offset] = value
            pixels[offset + 1] = value
            pixels[offset + 2] = value
        }
    }
    return pixels
}

/// Small deterministic generator so the noise case is identical on every run.
struct SplitMix64 {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

// MARK: - Damage + measurements

/// Paints a flat white block under every fully masked pixel, the way a watermark would sit
/// there, so "leave it alone" cannot pass.
func damaged(_ truth: [UInt8], mask: [UInt8]) -> [UInt8] {
    var out = truth
    for index in 0..<mask.count where mask[index] >= 250 {
        let offset = index * 4
        out[offset] = 255
        out[offset + 1] = 255
        out[offset + 2] = 255
    }
    return out
}

func rmse(_ lhs: [UInt8], _ rhs: [UInt8], mask: [UInt8], full: Bool) -> Double {
    var total = 0.0
    var count = 0
    for index in 0..<mask.count {
        let inside = mask[index] >= 250
        if inside != full { continue }
        let offset = index * 4
        for channel in 0..<3 {
            let delta = Double(lhs[offset + channel]) - Double(rhs[offset + channel])
            total += delta * delta
        }
        count += 3
    }
    guard count > 0 else { return 0 }
    return (total / Double(count)).squareRoot()
}

/// How much the step across the mask edge changed compared with the original picture.
func seamError(_ out: [UInt8], _ truth: [UInt8], mask: [UInt8], width: Int, height: Int) -> Int {
    var worst = 0
    for y in 0..<height {
        for x in 0..<width {
            let index = y * width + x
            if mask[index] < 250 { continue }
            for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let nx = x + dx
                let ny = y + dy
                if nx < 0 || nx >= width || ny < 0 || ny >= height { continue }
                let neighbour = ny * width + nx
                if mask[neighbour] > 60 { continue }
                let a = index * 4
                let b = neighbour * 4
                for channel in 0..<3 {
                    let stepOut = abs(Int(out[a + channel]) - Int(out[b + channel]))
                    let stepTruth = abs(Int(truth[a + channel]) - Int(truth[b + channel]))
                    worst = max(worst, stepOut - stepTruth)
                }
            }
        }
    }
    return worst
}

func untouchedCount(_ out: [UInt8], _ truth: [UInt8], mask: [UInt8]) -> Int {
    var changed = 0
    for index in 0..<mask.count where mask[index] == 0 {
        let offset = index * 4
        if out[offset] != truth[offset] || out[offset + 1] != truth[offset + 1] || out[offset + 2] != truth[offset + 2] {
            changed += 1
        }
    }
    return changed
}

func standardDeviation(_ pixels: [UInt8], mask: [UInt8]) -> Double {
    var values: [Double] = []
    for index in 0..<mask.count where mask[index] >= 250 {
        values.append(Double(pixels[index * 4]))
    }
    guard !values.isEmpty else { return 0 }
    let mean = values.reduce(0, +) / Double(values.count)
    let variance = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count)
    return variance.squareRoot()
}

// MARK: - Cases

func runCase(
    _ name: String,
    truth: [UInt8],
    width: Int,
    height: Int,
    strokes: [EraseStroke],
    regions: [EraseRegion],
    style: EraseStyle,
    texture: Bool,
    rmseLimit: Double,
    seamLimit: Int
) -> [UInt8] {
    print("[\(name)] \(width)×\(height) style=\(style.rawValue) texture=\(texture)")
    let mask = EraseCore.renderMask(width: width, height: height, strokes: strokes, regions: regions)
    let input = damaged(truth, mask: mask)
    let started = Date()
    let out = EraseCore.fill(
        pixels: input,
        width: width,
        height: height,
        mask: mask,
        options: EraseCore.Options(style: style, texture: texture, feather: true)
    )
    let seconds = Date().timeIntervalSince(started)

    let error = rmse(out, truth, mask: mask, full: true)
    let baseline = rmse(input, truth, mask: mask, full: true)
    let seam = seamError(out, truth, mask: mask, width: width, height: height)
    print(String(format: "       rmse=%.2f  baseline=%.2f  seam=%d  %.3fs", error, baseline, seam, seconds))

    check(baseline > 1, "the damage really covered the masked pixels")
    check(error <= rmseLimit, "rmse \(String(format: "%.2f", error)) <= \(rmseLimit)")
    check(error < baseline * 0.5, "result is at least twice as close as the damaged input")
    check(seam <= seamLimit, "no step at the mask edge (seam \(seam) <= \(seamLimit))")
    check(untouchedCount(out, truth, mask: mask) == 0, "every pixel outside the mask is untouched")
    return out
}

let width = 200
let height = 140
let smallStrokes: [EraseStroke] = []
let rect = EraseRegion(minX: 0.30, minY: 0.26, maxX: 0.50, maxY: 0.44)

// 1. Sky gradient — the everyday case: a channel logo on a smooth background.
_ = runCase(
    "gradient",
    truth: makeGradient(width, height),
    width: width,
    height: height,
    strokes: smallStrokes,
    regions: [rect],
    style: .smart,
    texture: true,
    rmseLimit: 8,
    seamLimit: 12
)

// 2. Sky with a hard hill edge crossing the mask.
_ = runCase(
    "sky+hill",
    truth: makeSkyAndHill(width, height),
    width: width,
    height: height,
    strokes: [],
    regions: [EraseRegion(minX: 0.28, minY: 0.3, maxX: 0.62, maxY: 0.62)],
    style: .smart,
    texture: true,
    rmseLimit: 14,
    seamLimit: 12
)

// 3. A brush stroke instead of a box, the way a logo is usually painted over.
let brushStroke = EraseStroke(
    points: [ErasePoint(0.22, 0.28), ErasePoint(0.36, 0.30), ErasePoint(0.52, 0.28)],
    radius: 0.05
)
_ = runCase(
    "brush/gradient",
    truth: makeGradient(width, height),
    width: width,
    height: height,
    strokes: [brushStroke],
    regions: [],
    style: .smart,
    texture: true,
    rmseLimit: 6,
    seamLimit: 8
)

// 4. Fine checkerboard: the texture pass must put structure back, not a grey smear.
let checker = makeChecker(width, height)
let checkerMask = EraseCore.renderMask(
    width: width,
    height: height,
    strokes: [],
    regions: [EraseRegion(minX: 0.36, minY: 0.36, maxX: 0.56, maxY: 0.58)]
)
let checkerOut = EraseCore.fill(
    pixels: damaged(checker, mask: checkerMask),
    width: width,
    height: height,
    mask: checkerMask,
    options: EraseCore.Options(style: .smart, texture: true, feather: true)
)
let checkerFlat = EraseCore.fill(
    pixels: damaged(checker, mask: checkerMask),
    width: width,
    height: height,
    mask: checkerMask,
    options: EraseCore.Options(style: .smart, texture: false, feather: true)
)
let textured = standardDeviation(checkerOut, mask: checkerMask)
let flat = standardDeviation(checkerFlat, mask: checkerMask)
print(String(format: "[checker] texture std=%.1f vs diffusion std=%.1f (source ≈80)", textured, flat))
check(textured > flat * 1.8, "the texture pass restores structure a pure fill loses")
check(untouchedCount(checkerOut, checker, mask: checkerMask) == 0, "checker: outside the mask is untouched")

// 5. Noise, the hardest realistic background.
_ = runCase(
    "noise",
    truth: makeNoise(width, height),
    width: width,
    height: height,
    strokes: [],
    regions: [EraseRegion(minX: 0.30, minY: 0.30, maxX: 0.60, maxY: 0.55)],
    style: .smart,
    texture: true,
    rmseLimit: 45,
    seamLimit: 45
)

// 6. Blur and mosaic styles.
for style in [EraseStyle.blur, .mosaic] {
    let truth = makeSkyAndHill(width, height)
    let mask = EraseCore.renderMask(
        width: width,
        height: height,
        strokes: [],
        regions: [EraseRegion(minX: 0.30, minY: 0.20, maxX: 0.55, maxY: 0.38)]
    )
    let out = EraseCore.fill(
        pixels: truth,
        width: width,
        height: height,
        mask: mask,
        options: EraseCore.Options(style: style, texture: false, feather: true)
    )
    print("[\(style.rawValue)]")
    check(untouchedCount(out, truth, mask: mask) == 0, "\(style.rawValue): outside the mask is untouched")
    check(seamError(out, truth, mask: mask, width: width, height: height) <= 40,
          "\(style.rawValue): no harsh seam at the edge")
}

// 7. Mask geometry: a stroke covers its path, a box covers its box, nothing else.
let geometryMask = EraseCore.renderMask(
    width: 100,
    height: 80,
    strokes: [EraseStroke(points: [ErasePoint(0.1, 0.5), ErasePoint(0.9, 0.5)], radius: 0.05)],
    regions: []
)
print("[geometry]")
check(geometryMask[40 * 100 + 50] == 255, "stroke centre is masked")
check(geometryMask[40 * 100 + 10] == 255, "stroke start is masked")
check(geometryMask[5 * 100 + 5] == 0, "far corner stays clear")

let boxMask = EraseCore.renderMask(
    width: 100,
    height: 80,
    strokes: [],
    regions: [EraseRegion(minX: 0.2, minY: 0.25, maxX: 0.6, maxY: 0.75)]
)
check(boxMask[40 * 100 + 40] == 255, "box interior is masked")
check(boxMask[5 * 100 + 90] == 0, "outside the box stays clear")

// 8. An empty mask must be a no-op.
let gradient = makeGradient(width, height)
let emptyMask = [UInt8](repeating: 0, count: width * height)
let noop = EraseCore.fill(
    pixels: gradient,
    width: width,
    height: height,
    mask: emptyMask,
    options: EraseCore.Options()
)
print("[no-op]")
check(noop == gradient, "empty mask returns the input untouched")

// 9. Duration of one video frame's worth of work (the video path uses texture: false).
let frameWidth = 480
let frameHeight = 240
let frameTruth = makeGradient(frameWidth, frameHeight)
let frameMask = EraseCore.renderMask(
    width: frameWidth,
    height: frameHeight,
    strokes: [],
    regions: [EraseRegion(minX: 0.35, minY: 0.30, maxX: 0.62, maxY: 0.55)]
)
let frameStart = Date()
_ = EraseCore.fill(
    pixels: frameTruth,
    width: frameWidth,
    height: frameHeight,
    mask: frameMask,
    options: EraseCore.Options(style: .smart, texture: false, feather: true)
)
let frameSeconds = Date().timeIntervalSince(frameStart)
print(String(format: "[speed] 480×240 video-style frame in %.1f ms", frameSeconds * 1000))
check(frameSeconds < 0.5, "one video frame stays well under half a second")

print("")
if failures.isEmpty {
    print("ALL ERASE CHECKS PASSED")
    exit(0)
}
print("\(failures.count) FAILURE(S)")
for failure in failures {
    print("  - \(failure)")
}
exit(1)
