import SwiftUI
import CoreImage
import UIKit

/// Screen 5 — assisted crop (the honest answer to R-A: Vision has no crown landmark, so the
/// user drags crown & chin guides and we measure head-height from THOSE lines). See UX_SPEC §5.
///
/// The guides report positions as fractions of the **photo**, not of the container. The photo
/// is drawn with `.scaledToFit()`, so it is letterboxed whenever its aspect ratio differs from
/// the container's — measuring against the container would make every reading wrong by an
/// amount that varies with the photo. `imageRect(in:)` is what keeps the two in agreement.
struct AssistedCropView: View {
    let image: CIImage?
    /// Optional face-derived starting positions (top-down fractions). When present the
    /// guides open already placed on the head, so the user confirms instead of placing
    /// from scratch — the step people found confusing.
    var suggestedCrownY: Double? = nil
    var suggestedChinY: Double? = nil
    /// Reports crown and chin as fractions of image height, measured top-down.
    var onRecheck: (CGFloat, CGFloat) -> Void
    /// Back to the camera, when the framing cannot produce a compliant crop.
    var onRetake: () -> Void = {}

    @State private var crownY: CGFloat = 0.18
    @State private var chinY: CGFloat = 0.78
    /// Nothing is measured until the guides are placed. When we have a face-based suggestion
    /// they count as placed immediately; otherwise the user must drag first.
    @State private var hasAdjusted = false
    /// The suggestion is applied once. `.task` runs again every time this screen reappears —
    /// Back from Export, say — and used to snap the lines back onto Vision's guess, throwing
    /// away whatever the user had dragged them to.
    @State private var seeded = false
    @State private var rendered: UIImage?

    var body: some View {
        VStack(spacing: 16) {
            Text(hasAdjusted
                 ? "We placed the lines for you — nudge them if they're off"
                 : "Drag the lines to the top of your head and your chin")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            GeometryReader { geo in
                let frame = imageRect(in: geo.size)
                ZStack {
                    if let ui = rendered {
                        Image(uiImage: ui).resizable().scaledToFit()
                    } else {
                        RoundedRectangle(cornerRadius: 8).fill(Color.gray.opacity(0.15))
                            .overlay(Text("No photo").foregroundStyle(.secondary))
                    }
                    guide(color: .blue, label: "Crown", frac: $crownY, frame: frame)
                    guide(color: .green, label: "Chin", frac: $chinY, frame: frame)
                }
                .coordinateSpace(name: "crop")
            }
            .frame(maxHeight: 360)

            if guidesCollapsed {
                // Both lines on one spot is a placement problem, not a distance problem. The
                // "too far — retake from closer" branch below used to catch it, which was the
                // wrong advice; the export itself rejects it as unusable guides.
                Text("Line up your head")
                    .font(.headline).foregroundStyle(.secondary)
                Text("The two lines are on top of each other — drag the top one to the top of your head and the bottom one to your chin.")
                    .font(.caption).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else if lacksDetail {
                Label("Not enough detail", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline).foregroundStyle(.orange)
                Text("At this framing the photo would come out smaller than the \(PassportRules.pixelMin) × \(PassportRules.pixelMin) px minimum. Move closer to the camera and retake.")
                    .font(.caption).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else if hasAdjusted, let pct = predictedHeadHeightPct {
                // This used to claim "Head will be sized correctly" unconditionally, on the
                // stated grounds that the export re-frames the head "in-range by
                // construction". That is only true while the ideal square fits inside the
                // photo; past that the square is clamped to the short edge and the head comes
                // out larger than the band allows. The screen now asks the export what it
                // would actually deliver, so the user learns here rather than at the end.
                if PassportRules.headHeightInBand(pct) {
                    Label("Head will be sized correctly", systemImage: "checkmark.circle.fill")
                        .font(.headline).foregroundStyle(.green)
                    Text("We'll crop so your head fills the required 50–69% of the photo.")
                        .font(.caption).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                } else if pct > PassportRules.headHeightMaxPct {
                    Label("You're too close to the camera", systemImage: "exclamationmark.triangle.fill")
                        .font(.headline).foregroundStyle(.orange)
                    Text("At this framing your head would fill \(Int(pct.rounded()))% of the photo, above the 69% allowed. Retake from further away.")
                        .font(.caption).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                } else {
                    Label("You're too far from the camera", systemImage: "exclamationmark.triangle.fill")
                        .font(.headline).foregroundStyle(.orange)
                    Text("At this framing your head would fill only \(Int(pct.rounded()))% of the photo, below the 50% required. Retake from closer.")
                        .font(.caption).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            } else {
                Text("Line up your head")
                    .font(.headline).foregroundStyle(.secondary)
                Text("Put the top line at the top of your head and the bottom line at your chin.")
                    .font(.caption).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            Spacer()

            if cannotExport {
                // The screen above already says "retake from further away" (or closer), and
                // the export would refuse this framing — ExportPipeline rejects a head outside
                // the band. Continue used to stay the only button anyway, and led straight to
                // a "Couldn't prepare the photo" screen. The way forward is the prominent one.
                Button(action: onRetake) {
                    Text("Retake photo").font(.headline).frame(maxWidth: .infinity).padding()
                }
                .buttonStyle(.borderedProminent)
                Text("If the lines aren't on your head, drag them — Continue comes back once the head fits.")
                    .font(.caption).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else {
                Button {
                    onRecheck(min(crownY, chinY), max(crownY, chinY))
                } label: {
                    Text("Continue").font(.headline).frame(maxWidth: .infinity).padding()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!hasAdjusted || guidesCollapsed)
            }
        }
        .padding()
        .navigationTitle("Adjust")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if rendered == nil { rendered = Self.render(image) }
            // Start on the detected head position when we have one — the first time only.
            guard !seeded else { return }
            seeded = true
            if let c = suggestedCrownY, let ch = suggestedChinY, ch > c {
                crownY = CGFloat(c)
                chinY = CGFloat(ch)
                hasAdjusted = true
            }
        }
        .onDisappear {
            rendered = nil
        }
    }

    /// Both guides on (almost) the same line. Same threshold as the export's own
    /// "the crown and chin lines are on top of each other" rejection.
    private var guidesCollapsed: Bool {
        hasAdjusted && abs(chinY - crownY) <= 0.02
    }

    /// The crop at these guides would come out under `PassportRules.pixelMin` real pixels.
    private var lacksDetail: Bool {
        guard hasAdjusted, !guidesCollapsed, let extent = image?.extent,
              !extent.isInfinite, extent.width > 0, extent.height > 0 else { return false }
        return !ExportPipeline.predictedHasEnoughDetail(sourceWidth: extent.width,
                                                        sourceHeight: extent.height,
                                                        crownY: crownY, chinY: chinY)
    }

    /// The guides are placed and the export would refuse this framing — head outside the
    /// 50–69% band, or too few real pixels. Nil prediction (no usable image extent) is not
    /// treated as refusable — the export screen still has its own failure path for that.
    /// Collapsed guides are not either: dragging them apart is the fix, not a retake.
    private var cannotExport: Bool {
        guard hasAdjusted, !guidesCollapsed, let pct = predictedHeadHeightPct else { return false }
        return lacksDetail || !PassportRules.headHeightInBand(pct)
    }

    /// What the export would deliver at the current guide positions.
    ///
    /// The pair this replaces measured `|chinY - crownY|`, which is the head as a share of the
    /// **source frame**. The 50–69% band is defined on the **exported square**, so that value
    /// answered a different question — and nothing used it anyway.
    private var predictedHeadHeightPct: Double? {
        guard let extent = image?.extent,
              !extent.isInfinite, extent.width > 0, extent.height > 0 else { return nil }
        return ExportPipeline.predictedHeadHeightPct(sourceWidth: extent.width,
                                                     sourceHeight: extent.height,
                                                     crownY: crownY, chinY: chinY)
    }

    /// Where the photo is actually drawn inside the container, under `.scaledToFit()`.
    private func imageRect(in size: CGSize) -> CGRect {
        guard let ui = rendered, ui.size.width > 0, ui.size.height > 0 else {
            return CGRect(origin: .zero, size: size)
        }
        let scale = min(size.width / ui.size.width, size.height / ui.size.height)
        let drawn = CGSize(width: ui.size.width * scale, height: ui.size.height * scale)
        return CGRect(x: (size.width - drawn.width) / 2,
                      y: (size.height - drawn.height) / 2,
                      width: drawn.width, height: drawn.height)
    }

    private func guide(color: Color, label: String, frac: Binding<CGFloat>, frame: CGRect) -> some View {
        ZStack {
            Rectangle().fill(color).frame(height: 2)
            HStack {
                Text(label).font(.caption2.bold())
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(color).foregroundStyle(.white).clipShape(Capsule())
                Spacer()
                Circle().fill(color).frame(width: 24, height: 24)
                    .overlay(Image(systemName: "arrow.up.and.down").font(.caption2).foregroundStyle(.white))
            }
        }
        .frame(width: frame.width)
        .position(x: frame.midX, y: frame.minY + frac.wrappedValue * frame.height)
        .gesture(
            DragGesture(coordinateSpace: .named("crop"))
                .onChanged { value in
                    guard frame.height > 0 else { return }
                    let f = (value.location.y - frame.minY) / frame.height
                    frac.wrappedValue = min(max(f, 0), 1)
                    hasAdjusted = true
                }
        )
        // VoiceOver cannot perform a drag, so expose the same control as an adjustable value.
        .accessibilityElement()
        .accessibilityLabel("\(label) guide")
        .accessibilityValue("\(Int(frac.wrappedValue * 100)) percent from the top")
        .accessibilityAdjustableAction { direction in
            let step: CGFloat = 0.01
            switch direction {
            case .increment: frac.wrappedValue = min(frac.wrappedValue + step, 1)
            case .decrement: frac.wrappedValue = max(frac.wrappedValue - step, 0)
            @unknown default: return
            }
            hasAdjusted = true
        }
    }

    /// Rendered once — as a computed property this rebuilt a full-resolution bitmap on
    /// every drag frame, which is exactly when the screen needs to stay responsive.
    private static func render(_ image: CIImage?) -> UIImage? {
        ExportPipeline.renderUIImage(image)
    }
}

#Preview {
    NavigationStack { AssistedCropView(image: nil, onRecheck: { _, _ in }) }
}
