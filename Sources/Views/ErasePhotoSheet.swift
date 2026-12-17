import PhotosUI
import SwiftUI
import UIKit

/// Full-screen photo editor: paint over the watermark, pick how to fill it, run the
/// engine. Everything happens here on the phone.
struct ErasePhotoSheet: View {
    let sourceURL: URL
    let sourceImage: UIImage
    var onFinish: (ImageEraseResult) -> Void

    @EnvironmentObject private var store: StoreManager
    @EnvironmentObject private var quota: UsageQuotaManager
    @Environment(\.dismiss) private var dismiss

    @State private var strokes: [EraseStroke] = []
    @State private var redoStrokes: [EraseStroke] = []
    @State private var brushRadius: Double = 0.035
    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var tool: CanvasTool = .brush
    @State private var styleIndex = 0
    @State private var showingOriginal = false

    @State private var isWorking = false
    @State private var errorMessage = ""
    @State private var showError = false
    @State private var showPaywall = false

    private var style: EraseStyle {
        let all = EraseStyle.allCases
        return all[min(styleIndex, all.count - 1)]
    }

    private var canErase: Bool {
        strokes.contains(where: { $0.isUsable }) && !isWorking
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                MaskCanvas(
                    image: sourceImage,
                    strokes: $strokes,
                    brushRadius: $brushRadius,
                    zoom: $zoom,
                    pan: $pan,
                    tool: tool,
                    showingOriginal: showingOriginal
                )
                .padding(.horizontal, 14)
                .frame(maxHeight: .infinity)

                tools
                stylePicker
                actionBar
            }
            .padding(.bottom, 10)
            .background(SCTheme.background.ignoresSafeArea())
            .navigationTitle(L10n.t("Erase"))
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
                        strokes.removeAll()
                        redoStrokes.removeAll()
                    }
                    .font(.footnote.weight(.semibold))
                    .disabled(strokes.isEmpty)
                }
            }
            .overlay {
                if isWorking {
                    ProcessingOverlay(title: L10n.t("Erasing…"), progress: 0.5)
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

    // MARK: Tools

    private var tools: some View {
        VStack(spacing: 10) {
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

                Button {
                    if let last = strokes.popLast() {
                        redoStrokes.append(last)
                    }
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
                    if let restored = redoStrokes.popLast() {
                        strokes.append(restored)
                    }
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

            HStack(spacing: 10) {
                Image(systemName: "circle.fill")
                    .font(.system(size: 6))
                    .foregroundStyle(.secondary)
                Slider(value: $brushRadius, in: 0.008...0.12)
                    .tint(SCTheme.accent)
                Image(systemName: "circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                Label(L10n.t("Compare"), systemImage: "rectangle.on.rectangle.angled")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(SCTheme.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(SCTheme.accent.opacity(0.12))
                    )
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { _ in showingOriginal = true }
                            .onEnded { _ in showingOriginal = false }
                    )
            }
            .padding(.horizontal, 14)
        }
    }

    // MARK: Style

    private var stylePicker: some View {
        VStack(spacing: 6) {
            SegmentedPills(
                titles: EraseStyle.allCases.map { $0.title },
                index: $styleIndex
            )
            Text(style.detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
    }

    // MARK: Action

    private var actionBar: some View {
        VStack(spacing: 6) {
            Button {
                run()
            } label: {
                Label(L10n.t("Erase watermark"), systemImage: style.systemImage)
            }
            .buttonStyle(PrimaryButtonStyle(enabled: canErase))
            .disabled(!canErase)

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
        guard canErase else { return }
        guard quota.consume(isPro: store.isPro) else {
            showPaywall = true
            return
        }

        let request = ImageEraseRequest(strokes: strokes, regions: [], style: style)
        let wasPro = store.isPro
        isWorking = true

        Task {
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try ImageEraser.erase(url: sourceURL, request: request)
                }.value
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
