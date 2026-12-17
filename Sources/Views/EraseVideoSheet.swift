import SwiftUI
import UIKit

/// Full-screen video editor: box or brush the fixed watermark once, then it is removed
/// from every frame and the clip is re-encoded with its audio and orientation intact.
struct EraseVideoSheet: View {
    let sourceURL: URL
    let poster: UIImage
    var onFinish: (VideoEraseResult) -> Void

    @EnvironmentObject private var store: StoreManager
    @EnvironmentObject private var quota: UsageQuotaManager
    @Environment(\.dismiss) private var dismiss

    @State private var modeIndex = 0
    @State private var region: EraseRegion = .empty
    @State private var strokes: [EraseStroke] = []
    @State private var redoStrokes: [EraseStroke] = []
    @State private var brushRadius: Double = 0.03
    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var tool: CanvasTool = .brush
    @State private var styleIndex = 0
    @State private var qualityIndex = 0

    @State private var isWorking = false
    @State private var progress: Double = 0
    @State private var statusText = ""
    @State private var errorMessage = ""
    @State private var showError = false
    @State private var showPaywall = false

    private var style: EraseStyle {
        let all = EraseStyle.allCases
        return all[min(styleIndex, all.count - 1)]
    }

    private var preset: CompressionPreset {
        let all = CompressionPreset.allCases
        return all[min(qualityIndex, all.count - 1)]
    }

    private var usesBox: Bool { modeIndex == 0 }

    private var hasArea: Bool {
        if usesBox { return region.normalised().isUsable }
        return strokes.contains(where: { $0.isUsable })
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                if usesBox {
                    RegionCanvas(image: poster, region: $region)
                        .padding(.horizontal, 14)
                        .frame(maxHeight: .infinity)
                } else {
                    MaskCanvas(
                        image: poster,
                        strokes: $strokes,
                        brushRadius: $brushRadius,
                        zoom: $zoom,
                        pan: $pan,
                        tool: tool
                    )
                    .padding(.horizontal, 14)
                    .frame(maxHeight: .infinity)
                }

                modePicker
                tools
                stylePicker
                actionBar
            }
            .padding(.bottom, 10)
            .background(SCTheme.background.ignoresSafeArea())
            .navigationTitle(L10n.t("Erase video watermark"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityLabel(L10n.t("Close"))
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(L10n.t("Reset")) {
                        region = .empty
                        strokes.removeAll()
                        redoStrokes.removeAll()
                    }
                    .font(.footnote.weight(.semibold))
                    .disabled(!hasArea)
                }
            }
            .overlay {
                if isWorking {
                    ProcessingOverlay(title: statusText, progress: progress)
                }
            }
            .alert(L10n.t("Something went wrong"), isPresented: $showError) {
                Button(L10n.t("OK"), role: .cancel) { }
            } message: {
                Text(errorMessage)
            }
            .sheet(isPresented: $showPaywall) {
                PaywallView()
            }
        }
    }

    // MARK: Controls

    private var modePicker: some View {
        VStack(spacing: 5) {
            SegmentedPills(
                titles: [L10n.t("Box"), L10n.t("Brush")],
                index: $modeIndex
            )
            Text(usesBox
                 ? L10n.t("Drag a box over the logo, date stamp or handle. Drag a corner to adjust it.")
                 : L10n.t("Paint over the mark. The same paint is applied to every frame."))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
    }

    private var tools: some View {
        VStack(spacing: 10) {
            if !usesBox {
                HStack(spacing: 10) {
                    ForEach(CanvasTool.allCases) { item in
                        Button {
                            withAnimation(.snappy(duration: 0.15)) { tool = item }
                        } label: {
                            Label(item.title, systemImage: item.systemImage)
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .foregroundStyle(tool == item ? .white : Color.secondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(tool == item
                                              ? AnyShapeStyle(SCTheme.brandGradient)
                                              : AnyShapeStyle(Color.primary.opacity(0.05)))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                    undoButtons
                }

                HStack(spacing: 10) {
                    Image(systemName: "circle.fill")
                        .font(.system(size: 6))
                        .foregroundStyle(.secondary)
                    Slider(value: $brushRadius, in: 0.008...0.12)
                        .tint(SCTheme.accent)
                    Image(systemName: "circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
            } else {
                HStack(spacing: 10) {
                    Text(L10n.t("Output"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    SegmentedPills(
                        titles: CompressionPreset.allCases.map { $0.badge },
                        index: $qualityIndex
                    )
                }
                .padding(.horizontal, 14)
            }
        }
    }

    private var undoButtons: some View {
        HStack(spacing: 8) {
            Button {
                if let last = strokes.popLast() { redoStrokes.append(last) }
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(strokes.isEmpty ? Color.secondary.opacity(0.4) : Color.primary)
                    .frame(width: 40, height: 34)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                    )
            }
            .buttonStyle(.plain)
            .disabled(strokes.isEmpty)
            .accessibilityLabel(L10n.t("Undo"))

            Button {
                if let restored = redoStrokes.popLast() { strokes.append(restored) }
            } label: {
                Image(systemName: "arrow.uturn.forward")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(redoStrokes.isEmpty ? Color.secondary.opacity(0.4) : Color.primary)
                    .frame(width: 40, height: 34)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                    )
            }
            .buttonStyle(.plain)
            .disabled(redoStrokes.isEmpty)
            .accessibilityLabel(L10n.t("Redo"))
        }
    }

    private var stylePicker: some View {
        VStack(spacing: 5) {
            SegmentedPills(
                titles: EraseStyle.allCases.map { $0.title },
                index: $styleIndex
            )
            Text(L10n.t("Each frame is re-encoded on this iPhone. A 1-minute clip usually takes under a minute."))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
    }

    private var actionBar: some View {
        VStack(spacing: 6) {
            Button {
                run()
            } label: {
                Label(L10n.t("Remove from every frame"), systemImage: style.systemImage)
            }
            .buttonStyle(PrimaryButtonStyle(enabled: hasArea && !isWorking))
            .disabled(!hasArea || isWorking)

            Text(store.isPro
                 ? L10n.t("Pro · unlimited runs")
                 : L10n.f("%ld of %ld free runs left today", quota.freeRemaining, UsageQuotaManager.dailyFreeLimit))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20)
    }

    // MARK: Run

    @MainActor
    private func run() {
        guard hasArea, !isWorking else { return }
        guard quota.consume(isPro: store.isPro) else {
            showPaywall = true
            return
        }

        let request = VideoEraseRequest(
            strokes: usesBox ? [] : strokes,
            region: usesBox ? region : nil,
            style: style,
            preset: preset
        )
        let wasPro = store.isPro
        isWorking = true
        progress = 0
        statusText = L10n.t("Reading video…")

        Task {
            do {
                let result = try await WatermarkVideoEraser.erase(
                    source: sourceURL,
                    request: request
                ) { value in
                    Task { @MainActor in
                        progress = max(progress, value)
                        statusText = value < 0.99
                            ? L10n.f("Erasing every frame… %ld%%", Int(value * 100))
                            : L10n.t("Finishing up…")
                    }
                }
                isWorking = false
                onFinish(result)
                dismiss()
            } catch {
                quota.refund(isPro: wasPro)
                isWorking = false
                errorMessage = error.localizedDescription
                showError = true
            }
        }
    }
}
