import CoreImage
import Vision

/// Checks whether the photo's background is plain and light, on-device.
///
/// This replaces a self-report ("Is the background a plain wall?") with a real measurement:
/// Vision segments the person, and we sample the pixels *outside* the person mask. A
/// passport background must be plain and near-white, so it is scored on four things: how
/// bright it is, how white it is, how evenly it is lit, and how much of it does not look
/// like the wall at all.
enum BackgroundAnalyzer {

    /// Which dimension decided the verdict.
    ///
    /// The caller needs this because the four are not equally trustworthy. Brightness and
    /// colour are means over the whole background and behave predictably. Whether the wall is
    /// *plain* leans on a person mask, on a threshold that is still uncalibrated against real
    /// photographs, and it cannot tell an object from the subject's own shadow. Presenting
    /// those two with the same authority was what left a user in an ordinary room unable to
    /// go on: the app was right that a shadow was there, and being right is not the same as
    /// being certain enough to stop someone.
    enum Reason {
        case plain
        case tooDark
        case tooColoured
        case notPlain
        case unevenLighting
        case couldNotMeasure
    }

    struct Result {
        let ok: Bool
        let message: String
        /// Mean background luminance, 0–1, for display/tuning. Nil when it couldn't run.
        let luminance: Double?
        let reason: Reason
        /// Share of background samples that did not look like the wall, 0–1. Only set when
        /// the statistic could be computed. The caller grades a `.notPlain` finding by this:
        /// a small share is advice, a large one is a verified failure.
        var outlierFraction: Double? = nil
        /// The same share, measured only inside `diagnosticRegion` — the square the export will
        /// keep. **Not used by the verdict.** It is a calibration read-out: whether the verdict
        /// should move from the whole frame to the delivered square is an open question that
        /// needs device photographs (a tighter region raises the share of samples on the soft
        /// edge of the person mask, and could fail every photo on a clean wall).
        var regionOutlierFraction: Double? = nil
        /// Whether a dimension that fails on its own authority failed — the wall too dark or
        /// too coloured, or a share of foreign samples at or above the hard tier — regardless
        /// of which message won the ranking below. The message is chosen by relative margin,
        /// and a "not plain" margin is measured against a 2% budget, so a few per cent of
        /// clutter outranked "too dark" at any darkness; the grade was then taken from the
        /// message, and a wall that was plainly too dark was downgraded to advice.
        var hardFailure: Bool = false
    }

    static func analyze(
        _ image: CIImage,
        cancellation: VisionRequestCancellation? = nil,
        diagnosticRegion: CGRect? = nil
    ) -> Result {
        let req = VNGeneratePersonSegmentationRequest()
        req.qualityLevel = .fast   // .balanced was slow enough to look frozen
        req.outputPixelFormat = kCVPixelFormatType_OneComponent8
        cancellation?.register(req)

        guard !Task.isCancelled else {
            return Result(ok: false, message: "Photo checking was cancelled.",
                          luminance: nil, reason: .couldNotMeasure)
        }

        let handler = VNImageRequestHandler(ciImage: image, orientation: .up, options: [:])
        guard (try? handler.perform([req])) != nil,
              let mask = req.results?.first?.pixelBuffer else {
            if Task.isCancelled {
                return Result(ok: false, message: "Photo checking was cancelled.",
                          luminance: nil, reason: .couldNotMeasure)
            }
            // Segmentation unavailable (older device / failure) — fall back to asking.
            return Result(ok: false, message: "Is the background a plain, light, shadow-free wall?",
                          luminance: nil, reason: .couldNotMeasure)
        }

        // One render, two grids: the whole frame decides the verdict; the optional region is
        // measured alongside it for calibration only.
        let regions = [fullFrame] + (diagnosticRegion.map { [$0] } ?? [])
        let measured = sampleBackground(image: image, mask: mask, regions: regions)
        guard let stats = measured.first ?? nil else {
            return Result(ok: false, message: "Is the background a plain, light, shadow-free wall?",
                          luminance: nil, reason: .couldNotMeasure)
        }

        var result = verdict(for: stats)
        if measured.count > 1, let regional = measured[1], regional.outlierFraction.isFinite {
            result.regionOutlierFraction = regional.outlierFraction
        }
        return result
    }

    /// The whole frame, as a unit rectangle in top-down fractions.
    static let fullFrame = CGRect(x: 0, y: 0, width: 1, height: 1)

    /// Where grid sample (`ix`, `iy`) of a `steps` × `steps` grid laid over `region` falls, as
    /// top-down fractions of the frame. Pure so the geometry is testable.
    static func samplePoint(ix: Int, iy: Int, steps: Int, in region: CGRect) -> (x: Double, y: Double) {
        let fx = Double(region.minX) + (Double(ix) + 0.5) / Double(steps) * Double(region.width)
        let fy = Double(region.minY) + (Double(iy) + 0.5) / Double(steps) * Double(region.height)
        return (fx, fy)
    }

    /// One background pixel. Kept as colour rather than reduced to luminance on the spot,
    /// because a curtain that is the same brightness as the wall but a different colour is
    /// invisible to luminance alone — and the mean saturation that used to be the only
    /// colour signal has exactly the averaging flaw this file exists to remove.
    struct Sample {
        let r: Double
        let g: Double
        let b: Double
        /// Where the sample sits in the frame, as top-down fractions. The grid always fills
        /// these in; synthetic samples in tests may leave them NaN, in which case the lighting
        /// trend below cannot be removed and the statistic falls back to the raw values.
        var x: Double = .nan
        var y: Double = .nan

        var luminance: Double { 0.299 * r + 0.587 * g + 0.114 * b }
        var saturation: Double {
            let mx = max(r, g, b), mn = min(r, g, b)
            return mx <= 0 ? 0 : (mx - mn) / mx
        }
    }

    /// Internal rather than private so the two decisions that actually reject a photo —
    /// how the samples are reduced to a statistic, and which message that statistic earns —
    /// can be tested without a camera. That is where the false pass of 2026-08-23 lived.
    struct Stats {
        let luminance: Double
        let saturation: Double
        /// Luminance spread across the whole background. Catches light falling off across
        /// the wall.
        let stdDev: Double
        /// Share of samples that do not look like the wall. Catches objects and cast
        /// shadows, which a spread measure averages away.
        let outlierFraction: Double
        /// The deviation a sample had to exceed to count. Reported for tuning; it adapts to
        /// how varied the wall itself is.
        let outlierThreshold: Double
    }

    /// The lower median: for an even count this is a value that actually occurs in the
    /// image, rather than the midpoint between the two central ones. That midpoint is
    /// exactly wrong for the case this statistic exists to catch — a background split half
    /// wall and half wardrobe puts the interpolated anchor in the empty space between them,
    /// leaving both halves equidistant from it and neither one an outlier.
    static func lowerMedian(_ values: [Double]) -> Double {
        // The only caller guards for emptiness, but this is internal and reachable from tests;
        // an empty input reports "could not measure" via NaN rather than trapping on index -1.
        guard !values.isEmpty else { return .nan }
        let sorted = values.sorted()
        return sorted[(sorted.count - 1) / 2]
    }

    /// Reduces the sampled background pixels to the statistics the verdict is made on.
    ///
    /// The wall is estimated robustly — the median luminance and the median of each colour
    /// channel — and a sample's deviation is the largest of its departures from those. A
    /// sample counts as "not the wall" when it exceeds a threshold that **scales with how
    /// varied the wall already is**: a multiple of the median deviation, floored so that a
    /// perfectly flat wall still has a usable band. That scaling is what separates a wall
    /// lit unevenly, where every sample drifts a little, from a wall with something on it,
    /// where most samples agree and a few do not.
    static func stats(samples: [Sample]) -> Stats {
        guard !samples.isEmpty else {
            return Stats(luminance: .nan, saturation: .nan, stdDev: .nan,
                         outlierFraction: .nan, outlierThreshold: .nan)
        }

        let n = Double(samples.count)
        let lums = samples.map { $0.luminance }
        let mean = lums.reduce(0, +) / n
        let variance = lums.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / n

        // Luminance with the lighting trend removed. A wall lit from one side is a smooth
        // ramp; the band used to scale with that ramp's own spread and so could widen far
        // enough to swallow a bed rail sitting in the middle of it — the adaptive band had a
        // floor but no ceiling. Fitting a plane to the samples that look like the wall and
        // measuring every sample against that plane leaves the ramp at zero while an object
        // still stands out by its full height. The spread statistic below stays on the raw
        // values on purpose: a steep ramp is still uneven lighting, and is reported as such.
        let detrended = detrend(lums, samples: samples)
        let medianL = lowerMedian(detrended)

        // Colour is compared as an offset from the sample's own luminance, so a grey ramp
        // leaves it untouched while a curtain of the wall's brightness but another colour
        // still shows. Channel values measured directly carried the ramp a second time.
        let chroma = samples.map { s -> (r: Double, g: Double, b: Double) in
            let l = s.luminance
            return (s.r - l, s.g - l, s.b - l)
        }
        let medianCr = lowerMedian(chroma.map { $0.r })
        let medianCg = lowerMedian(chroma.map { $0.g })
        let medianCb = lowerMedian(chroma.map { $0.b })

        let deviations = samples.indices.map { i in
            max(abs(detrended[i] - medianL),
                abs(chroma[i].r - medianCr), abs(chroma[i].g - medianCg), abs(chroma[i].b - medianCb))
        }
        let threshold = band(for: deviations)
        let outliers = deviations.reduce(into: 0) { count, d in
            if d > threshold { count += 1 }
        }

        return Stats(luminance: mean,
                     saturation: samples.reduce(0.0) { $0 + $1.saturation } / n,
                     stdDev: variance.squareRoot(),
                     outlierFraction: Double(outliers) / n,
                     outlierThreshold: threshold)
    }

    /// The deviation a sample must exceed to count as "not the wall": a multiple of the
    /// median deviation, floored so a flat wall keeps a usable band and capped so a varied
    /// one cannot stretch the band until nothing is an outlier any more.
    static func band(for deviations: [Double]) -> Double {
        let scaled = PassportRules.bgOutlierScale * lowerMedian(deviations)
        guard scaled.isFinite else { return PassportRules.bgOutlierFloor }
        return max(min(scaled, PassportRules.bgOutlierBandMax), PassportRules.bgOutlierFloor)
    }

    /// Luminance with a fitted lighting plane subtracted, or the input unchanged when the
    /// samples carry no positions or the fit is degenerate.
    ///
    /// The plane is fitted twice: first to the samples inside the raw median band — so that
    /// a wardrobe filling half the frame is not "explained" as a gradient — and again to the
    /// samples inside the residual band, which tightens the fit once the ramp is gone.
    static func detrend(_ lums: [Double], samples: [Sample]) -> [Double] {
        guard samples.count >= 3,
              samples.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return lums }

        let medianRaw = lowerMedian(lums)
        let rawDeviations = lums.map { abs($0 - medianRaw) }
        let rawBand = band(for: rawDeviations)
        let wallLike = lums.indices.filter { rawDeviations[$0] <= rawBand }
        guard let first = fitPlane(samples: samples, lums: lums, using: wallLike) else { return lums }

        var residuals = lums.indices.map { lums[$0] - first.value(at: samples[$0]) }
        let residualBand = band(for: residuals.map { abs($0) })
        let inliers = residuals.indices.filter { abs(residuals[$0]) <= residualBand }
        if let second = fitPlane(samples: samples, lums: lums, using: inliers) {
            residuals = lums.indices.map { lums[$0] - second.value(at: samples[$0]) }
        }
        return residuals
    }

    /// `luminance ≈ a + b·x + c·y`, least squares over the chosen samples.
    struct Plane {
        let a: Double
        let b: Double
        let c: Double
        func value(at s: Sample) -> Double { a + b * s.x + c * s.y }
    }

    /// Solves the 3 × 3 normal equations directly. A whisper of ridge regularisation keeps
    /// the system solvable when every sample shares a row or a column (a constant axis makes
    /// the plain system singular); it moves a well-conditioned fit by nothing measurable.
    static func fitPlane(samples: [Sample], lums: [Double], using indices: [Int]) -> Plane? {
        guard indices.count >= 3 else { return nil }
        var n = 0.0, sx = 0.0, sy = 0.0, sxx = 0.0, syy = 0.0, sxy = 0.0
        var sl = 0.0, sxl = 0.0, syl = 0.0
        for i in indices {
            let x = samples[i].x, y = samples[i].y, l = lums[i]
            n += 1; sx += x; sy += y; sxx += x * x; syy += y * y; sxy += x * y
            sl += l; sxl += x * l; syl += y * l
        }
        sxx += 1e-6; syy += 1e-6
        let det = n * (sxx * syy - sxy * sxy) - sx * (sx * syy - sxy * sy) + sy * (sx * sxy - sxx * sy)
        guard det.isFinite, abs(det) > 1e-12 else { return nil }
        let a = (sl * (sxx * syy - sxy * sxy) - sx * (sxl * syy - sxy * syl) + sy * (sxl * sxy - sxx * syl)) / det
        let b = (n * (sxl * syy - sxy * syl) - sl * (sx * syy - sxy * sy) + sy * (sx * syl - sxl * sy)) / det
        let c = (n * (sxx * syl - sxl * sxy) - sx * (sx * syl - sxl * sy) + sl * (sx * sxy - sxx * sy)) / det
        guard a.isFinite, b.isFinite, c.isFinite else { return nil }
        return Plane(a: a, b: b, c: c)
    }

    /// Turns the statistics into a pass/fail and the one line the user reads.
    ///
    /// The failing dimensions are ranked by how far past their own threshold they are,
    /// rather than by a fixed order. Under a fixed order, "too dark" was checked first and
    /// masked every other reason: a bright but cluttered wall was told to find more light,
    /// and the sentence about the wall not being plain could never be reached at all.
    static func verdict(for stats: Stats) -> Result {
        // A degenerate sample set produces NaN, and every comparison against NaN is false,
        // which would filter out all four failures and return a pass. It reports "could not
        // measure" instead. Note what the caller then does with that: VisionComplianceEngine
        // maps a nil luminance to a user-confirmed checkbox, not to a failure — the same
        // fallback used when segmentation is unavailable on an older device. So this is not
        // a hard fail, and this comment must not claim it is.
        guard stats.luminance.isFinite, stats.saturation.isFinite,
              stats.stdDev.isFinite, stats.outlierFraction.isFinite else {
            return Result(ok: false,
                          message: "Is the background a plain, light, shadow-free wall?",
                          luminance: nil, reason: .couldNotMeasure)
        }

        // Each margin is a fraction of its own threshold, so the four rank by relative
        // severity rather than by absolute units.
        let failures: [(margin: Double, message: String, reason: Reason)] = [
            ((PassportRules.bgLuminanceMin - stats.luminance) / PassportRules.bgLuminanceMin,
             "Background looks too dark — use a plain, light wall.", .tooDark),
            ((stats.saturation - PassportRules.bgSaturationMax) / PassportRules.bgSaturationMax,
             "Background has too much color — a plain white/off-white wall works best.", .tooColoured),
            ((stats.outlierFraction - PassportRules.bgOutlierFractionMax) / PassportRules.bgOutlierFractionMax,
             "Background isn't plain — something is behind you, or a shadow is on the wall.", .notPlain),
            ((stats.stdDev - PassportRules.bgUniformityMax) / PassportRules.bgUniformityMax,
             "Lighting on the wall is uneven — move to a flatter light.", .unevenLighting)
        ].filter { $0.margin > 0 }

        guard let worst = failures.max(by: { $0.margin < $1.margin }) else {
            return Result(ok: true, message: "Background looks plain and light.",
                          luminance: stats.luminance, reason: .plain,
                          outlierFraction: stats.outlierFraction)
        }
        // The grade is decided here, on every dimension, not read back off the message.
        let hard = stats.luminance < PassportRules.bgLuminanceMin
            || stats.saturation > PassportRules.bgSaturationMax
            || stats.outlierFraction >= PassportRules.bgOutlierFractionHard
        var result = Result(ok: false, message: worst.message,
                            luminance: stats.luminance, reason: worst.reason,
                            outlierFraction: stats.outlierFraction)
        result.hardFailure = hard
        return result
    }

    /// Samples a grid of points over each region and keeps those the mask marks as
    /// background. Returns one entry per region, nil where it could not be measured.
    /// The image is rendered once and shared by every region.
    private static func sampleBackground(image: CIImage, mask: CVPixelBuffer,
                                         regions: [CGRect]) -> [Stats?] {
        let unmeasured = [Stats?](repeating: nil, count: regions.count)
        let extent = image.extent
        guard !extent.isInfinite, extent.width >= 1, extent.height >= 1,
              let cg = ExportPipeline.sharedContext.createCGImage(image, from: extent),
              let data = cg.dataProvider?.data,
              let ptr = CFDataGetBytePtr(data) else { return unmeasured }

        let bpp = cg.bitsPerPixel / 8
        let bpr = cg.bytesPerRow
        let w = cg.width
        let h = cg.height
        guard bpp >= 3 else { return unmeasured }

        CVPixelBufferLockBaseAddress(mask, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        let mw = CVPixelBufferGetWidth(mask)
        let mh = CVPixelBufferGetHeight(mask)
        let mbpr = CVPixelBufferGetBytesPerRow(mask)
        guard let mbase = CVPixelBufferGetBaseAddress(mask) else { return unmeasured }
        let mptr = mbase.assumingMemoryBound(to: UInt8.self)

        let steps = 40
        // `ptr` points into `data`, and Swift does not promise `data` outlives its last named
        // use; in an optimised build it could be released while the grid is still reading.
        return withExtendedLifetime(data) { regions.map { region -> Stats? in
            var samples: [Sample] = []
            for iy in 0..<steps {
                for ix in 0..<steps {
                    let p = samplePoint(ix: ix, iy: iy, steps: steps, in: region)

                    // Person mask: high value = person. Sample only background (low mask value).
                    let my = min(mh - 1, max(0, Int(p.y * Double(mh))))
                    let mx = min(mw - 1, max(0, Int(p.x * Double(mw))))
                    if mptr[my * mbpr + mx] > 40 { continue }

                    let px = min(w - 1, max(0, Int(p.x * Double(w))))
                    let py = min(h - 1, max(0, Int(p.y * Double(h))))
                    let off = py * bpr + px * bpp
                    let r = Double(ptr[off]) / 255
                    let g = Double(ptr[off + 1]) / 255
                    let b = Double(ptr[off + 2]) / 255

                    samples.append(Sample(r: r, g: g, b: b, x: p.x, y: p.y))
                }
            }

            // A share-of-samples statistic is meaningless on a handful of points: at 20
            // samples a 2% budget rounds to "no outlier at all is tolerated", so one grid
            // point landing on the feathered edge of the person mask would condemn the photo.
            // Below this count the analyser reports that it could not measure, rather than
            // guessing.
            guard samples.count >= PassportRules.bgMinBackgroundSamples else { return nil }
            return stats(samples: samples)
        } }
    }
}
