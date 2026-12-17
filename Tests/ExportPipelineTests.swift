import XCTest
import CoreImage
@testable import PassCheck

/// The export pipeline is what the user pays for: without it the "export" is the untouched
/// camera photo. These tests assert the two properties the passport spec actually requires —
/// the output is square, and the head occupies the target share of it.
final class ExportPipelineTests: XCTestCase {

    /// A stand-in photo. Content is irrelevant; only geometry is under test.
    private func sourceImage(width: CGFloat, height: CGFloat) -> CIImage {
        CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
    }

    func testOutputIsASquareOfTheSpecifiedSize() throws {
        let source = sourceImage(width: 3024, height: 4032)   // typical iPhone portrait
        let result = try XCTUnwrap(
            ExportPipeline.makePassportImage(from: source, crownY: 0.20, chinY: 0.55))

        XCTAssertEqual(result.extent.width, ExportPipeline.outputSize)
        XCTAssertEqual(result.extent.height, ExportPipeline.outputSize)
    }

    /// `side × (1200 / side)` misses 1200 by one ulp for 32 of the possible crop sides between
    /// 600 and 2400 px; for the 18 that land just over (1101, 1117, 1131, …), Core Image's
    /// outward rounding of a fractional extent rendered 1201 × 1201, one pixel over the
    /// uploader's ceiling, and the `accuracy: 1` the size assertions carried was exactly wide
    /// enough to let it through. The extent is now pinned; this pins it in turn, on a side
    /// (1117) that reproduces the "over" case — the one that produced a wrong file.
    func testOutputIsExactlyTheOutputSizeOnASideThatDoesNotScaleCleanly() throws {
        let source = sourceImage(width: 1800, height: 2400)
        // head 0.25 → 0.5479 of 2400 px = 714.96 px; / 0.64 = 1117.1 → side 1117.
        let result = try XCTUnwrap(
            ExportPipeline.makePassportImage(from: source, crownY: 0.25, chinY: 0.5479))
        XCTAssertEqual(result.extent, CGRect(x: 0, y: 0,
                                             width: ExportPipeline.outputSize,
                                             height: ExportPipeline.outputSize))
        XCTAssertEqual(result.extent, result.extent.integral,
                       "a fractional extent would round out past 1200 px when rendered")
    }

    func testOutputSizeIsInsideTheAllowedPixelRange() throws {
        XCTAssertGreaterThanOrEqual(Int(ExportPipeline.outputSize), PassportRules.pixelMin)
        XCTAssertLessThanOrEqual(Int(ExportPipeline.outputSize), PassportRules.pixelMax)
    }

    func testHeadEndsUpAtTheTargetFractionOfTheFrame() throws {
        let height: CGFloat = 4000
        let source = sourceImage(width: 3000, height: height)
        let crownY: CGFloat = 0.25
        let chinY: CGFloat = 0.55

        let result = try XCTUnwrap(
            ExportPipeline.makePassportImage(from: source, crownY: crownY, chinY: chinY))

        // The crop side was chosen as headPixels / targetHeadFraction, then scaled to
        // outputSize — so in the output the head must span that same fraction.
        let headPixelsInSource = (chinY - crownY) * height
        let cropSide = headPixelsInSource / ExportPipeline.targetHeadFraction
        let headInOutput = headPixelsInSource * (ExportPipeline.outputSize / cropSide)
        let fraction = headInOutput / result.extent.height

        XCTAssertEqual(fraction, ExportPipeline.targetHeadFraction, accuracy: 0.01)
        XCTAssertTrue(PassportRules.headHeightInBand(Double(fraction) * 100),
                      "the framing target must land inside the compliant 50-69% band")
    }

    func testGuideOrderDoesNotMatter() throws {
        let source = sourceImage(width: 3000, height: 4000)
        let a = try XCTUnwrap(ExportPipeline.makePassportImage(from: source, crownY: 0.25, chinY: 0.55))
        let b = try XCTUnwrap(ExportPipeline.makePassportImage(from: source, crownY: 0.55, chinY: 0.25))
        XCTAssertEqual(a.extent, b.extent)
    }

    func testCropStaysInsideTheSourceEvenWhenTheHeadIsNearAnEdge() throws {
        let source = sourceImage(width: 2000, height: 2000)
        // Crown at the very top: naive maths would place the crop above the image.
        let result = try XCTUnwrap(
            ExportPipeline.makePassportImage(from: source, crownY: 0.0, chinY: 0.30))
        XCTAssertEqual(result.extent.width, ExportPipeline.outputSize)
        XCTAssertEqual(result.extent.height, ExportPipeline.outputSize)
    }

    /// This test used to assert the opposite, and in doing so pinned a defect in place.
    ///
    /// Guides on top of each other measure no head, and the pipeline answered with a centred
    /// square taken from the upper part of the frame — bearing no relation to where the head
    /// actually was — and returned it with no failure reason, so the export screen stamped it
    /// "Ready to export ✓ 1200 × 1200 px". "Never dead-end" is not a kindness when the way out
    /// is selling someone an arbitrary square as their passport photo.
    func testDegenerateGuidesAreRejectedRatherThanGuessedAt() {
        let source = sourceImage(width: 2000, height: 2000)
        let result = ExportPipeline.make(from: source, crownY: 0.4, chinY: 0.4)

        XCTAssertNil(result.image, "An unmeasurable head must not produce an export.")
        XCTAssertNotNil(result.reason, "And the screen must be able to say why.")
    }

    // MARK: - What the crop actually delivers

    /// The defect this file previously could not see. The crop side is clamped to the
    /// source's short edge when the ideal square does not fit, and nothing recomputed the
    /// head fraction that resulted — so a head-and-shoulders photo shipped at ~80% head
    /// height under a green seal, to be rejected for head size.
    ///
    /// 1800 × 2400 is the real worst case: every import is capped at 2400px on the long edge.
    func testHeadTooLargeForTheFrameIsRejectedRatherThanShippedOutOfBand() {
        let source = sourceImage(width: 1800, height: 2400)
        let result = ExportPipeline.make(from: source, crownY: 0.18, chinY: 0.78)

        XCTAssertNil(result.image, "80% head height is outside the 50–69% band and must not export.")
        XCTAssertEqual(result.reason?.contains("further") ?? false, true,
                       "The reason must tell the user what to do. Got: \(result.reason ?? "nil")")
    }

    /// The same clamp can push the square's bottom edge above the chin. A photo missing part
    /// of the chin is not a passport photo, however square it is.
    func testCropThatWouldCutTheChinIsRejected() {
        let source = sourceImage(width: 1800, height: 2400)
        XCTAssertNil(ExportPipeline.make(from: source, crownY: 0.05, chinY: 0.76).image)
    }

    /// The band's edge must still be usable — the fix must reject what is out of band, not
    /// everything the clamp touches. Here the clamp engages and the result lands at exactly
    /// the 69% limit.
    func testHeadAtTheTopOfTheBandStillExports() throws {
        let source = sourceImage(width: 1800, height: 2400)
        let result = try XCTUnwrap(
            ExportPipeline.makePassportImage(from: source, crownY: 0.20, chinY: 0.7175),
            "69% is inside the compliant band and must still be exportable")
        XCTAssertEqual(result.extent.width, ExportPipeline.outputSize)
    }

    /// The measurement itself, independent of any image: this is what was never computed.
    func testDeliveredGeometryIsMeasuredAgainstTheCropThatWillBeUsed() {
        // A 1800-wide square holding a head that spans 1440px: 80% of the square. The whole
        // head is inside the crop, so head fraction is the only thing wrong — which is the
        // failure this measurement exists to see.
        let clamped = ExportPipeline.delivered(
            cropRect: CGRect(x: 0, y: 0, width: 1800, height: 1800),
            crownPx: 100, chinPx: 1540)
        XCTAssertTrue(clamped.containsCrown)
        XCTAssertTrue(clamped.containsChin)
        XCTAssertEqual(clamped.headHeightPct, 80, accuracy: 0.01)
        XCTAssertFalse(clamped.isCompliant)

        // The same head in the square it actually needed: 1440 / 0.64 = 2250.
        let correct = ExportPipeline.delivered(
            cropRect: CGRect(x: 0, y: 0, width: 2250, height: 2250),
            crownPx: 100, chinPx: 1540)
        XCTAssertEqual(correct.headHeightPct, 64, accuracy: 0.01)
        XCTAssertTrue(correct.isCompliant)
    }

    /// A crop that stops short of the chin is not compliant even when the arithmetic on the
    /// head fraction alone would say it is.
    func testACropMissingTheChinIsNotCompliantEvenAtAPlausibleHeadFraction() {
        // 1200px of head in an 1800px square is 66.7% — inside the band. But the chin sits
        // at 1850 and the crop stops at 1800, so 50px of it is not in the photo.
        let cut = ExportPipeline.delivered(
            cropRect: CGRect(x: 0, y: 0, width: 1800, height: 1800),
            crownPx: 650, chinPx: 1850)
        XCTAssertTrue(PassportRules.headHeightInBand(cut.headHeightPct),
                      "the head fraction alone looks fine, which is the point")
        XCTAssertFalse(cut.containsChin)
        XCTAssertFalse(cut.isCompliant)
    }

    /// The scale step has no floor at 1:1, so a small crop is upscaled and then labelled
    /// "1200 x 1200" on screen. Below `pixelMin` that turns "this photo does not have enough
    /// detail to comply" into a number that looks compliant.
    func testCropWithoutEnoughRealDetailIsRejectedRatherThanUpscaled() {
        let source = sourceImage(width: 1800, height: 2400)
        // Head spanning 10% of the frame: the crop is 375px, well under the 600px minimum.
        let result = ExportPipeline.make(from: source, crownY: 0.30, chinY: 0.40)

        XCTAssertNil(result.image)
        XCTAssertEqual(result.reason?.contains("closer") ?? false, true,
                       "Got: \(result.reason ?? "nil")")
    }

    /// The floor must not reject an ordinary photo. A head spanning 16% of the frame is the
    /// smallest that still carries `pixelMin` real pixels, and it has to survive.
    func testASmallButSufficientCropStillExports() throws {
        let source = sourceImage(width: 1800, height: 2400)
        _ = try XCTUnwrap(ExportPipeline.makePassportImage(from: source, crownY: 0.30, chinY: 0.46))
    }

    /// The Adjust screen shows a prediction while the user drags. If it disagreed with the
    /// pipeline, the screen would promise something the export then refuses.
    func testPredictionMatchesWhatTheCropActuallyDelivers() {
        // Clamped: the ideal square does not fit, so the head comes out at 80%.
        XCTAssertEqual(
            ExportPipeline.predictedHeadHeightPct(sourceWidth: 1800, sourceHeight: 2400,
                                                  crownY: 0.18, chinY: 0.78),
            80, accuracy: 0.2)

        // Unclamped: the pipeline gets the square it asked for, so the head is at target.
        XCTAssertEqual(
            ExportPipeline.predictedHeadHeightPct(sourceWidth: 3000, sourceHeight: 4000,
                                                  crownY: 0.25, chinY: 0.55),
            Double(ExportPipeline.targetHeadFraction) * 100, accuracy: 0.2)
    }

    /// The user has to be told which way to move, not merely that something is wrong.
    func testRejectionTellsTheUserWhichWayToMove() {
        let tooBig = ExportPipeline.Delivered(headHeightPct: 80, containsCrown: true, containsChin: true)
        XCTAssertTrue(ExportPipeline.rejection(for: tooBig).contains("further"))

        let tooSmall = ExportPipeline.Delivered(headHeightPct: 30, containsCrown: true, containsChin: true)
        XCTAssertTrue(ExportPipeline.rejection(for: tooSmall).contains("closer"))
    }

    // MARK: - Resolution, predicted

    /// The Adjust screen's prediction and the export agree about resolution, so that screen
    /// can no longer show a green tick and Continue for a crop the export will refuse.
    func testDetailPredictionAgreesWithTheExport() {
        let cases: [(w: CGFloat, h: CGFloat, crown: CGFloat, chin: CGFloat)] = [
            (1800, 2400, 0.30, 0.55),   // ~938 px square: enough
            (1200, 1600, 0.40, 0.60),   // 500 px square: under the 600 px minimum
        ]
        for c in cases {
            let predicted = ExportPipeline.predictedHasEnoughDetail(
                sourceWidth: c.w, sourceHeight: c.h, crownY: c.crown, chinY: c.chin)
            let exported = ExportPipeline.make(from: sourceImage(width: c.w, height: c.h),
                                               crownY: c.crown, chinY: c.chin).image != nil
            XCTAssertEqual(predicted, exported, "\(c)")
        }
        XCTAssertTrue(ExportPipeline.predictedHasEnoughDetail(
            sourceWidth: 1800, sourceHeight: 2400, crownY: 0.30, chinY: 0.55))
        XCTAssertFalse(ExportPipeline.predictedHasEnoughDetail(
            sourceWidth: 1200, sourceHeight: 1600, crownY: 0.40, chinY: 0.60))
    }

    // MARK: - Horizontal placement

    /// The square is centred on the face, not on the photo. A face 9% left of centre passes
    /// "Face is centered", and used to come out about a sixth of the square off-centre.
    func testSquareIsCentredOnTheFaceNotOnThePhoto() {
        // 1800 × 2400 portrait, head from 30% to 55% of the height: a 600 px head, ~938 px square.
        let rect = ExportPipeline.squareCrop(sourceWidth: 1800, sourceHeight: 2400,
                                             crownY: 0.30, chinY: 0.55, centerX: 0.41)
        XCTAssertEqual(rect.midX, 0.41 * 1800, accuracy: 1.0,
                       "The face's midpoint is the square's midpoint.")
        XCTAssertEqual(rect.width, rect.height)
    }

    /// 0.5 is the old centred placement, so nothing without a detected face moves.
    func testCentreFallbackReproducesTheOldPlacement() {
        let w: CGFloat = 1800, h: CGFloat = 2400
        let rect = ExportPipeline.squareCrop(sourceWidth: w, sourceHeight: h,
                                             crownY: 0.30, chinY: 0.55)
        let side = 0.25 * h / ExportPipeline.targetHeadFraction
        XCTAssertEqual(rect.minX, (w - side) / 2, accuracy: 1.0)
    }

    /// A face near an edge still gets a square inside the photo — pushed in, never cut off.
    func testSquareNearAnEdgeIsClampedInsideThePhoto() {
        let left = ExportPipeline.squareCrop(sourceWidth: 1800, sourceHeight: 2400,
                                             crownY: 0.30, chinY: 0.55, centerX: 0.02)
        XCTAssertEqual(left.minX, 0)
        let right = ExportPipeline.squareCrop(sourceWidth: 1800, sourceHeight: 2400,
                                              crownY: 0.30, chinY: 0.55, centerX: 0.98)
        XCTAssertLessThanOrEqual(right.maxX, 1800)
    }

    /// A side ending in exactly .5 against the far edge used to round one pixel past it,
    /// and the export then refused its own crop as "not square". Found in review, 2026-09-22.
    func testSquareAgainstTheFarEdgeNeverOvershootsByARoundingPixel() throws {
        // Head from 25% to 50% of 2400 px: exactly 600 px, so the side is exactly 937.5.
        let rect = ExportPipeline.squareCrop(sourceWidth: 1800, sourceHeight: 2400,
                                             crownY: 0.25, chinY: 0.50, centerX: 0.95)
        XCTAssertLessThanOrEqual(rect.maxX, 1800)
        XCTAssertLessThanOrEqual(rect.maxY, 2400)
        XCTAssertEqual(rect.width, rect.height)
        _ = try XCTUnwrap(ExportPipeline.makePassportImage(
            from: sourceImage(width: 1800, height: 2400),
            crownY: 0.25, chinY: 0.50, centerX: 0.95),
            "The export must accept the square it placed itself.")
    }

    /// A non-finite centre falls back to the middle rather than producing a NaN rectangle.
    func testNonFiniteCentreFallsBackToTheMiddle() {
        let nan = ExportPipeline.squareCrop(sourceWidth: 1800, sourceHeight: 2400,
                                            crownY: 0.30, chinY: 0.55, centerX: .nan)
        let mid = ExportPipeline.squareCrop(sourceWidth: 1800, sourceHeight: 2400,
                                            crownY: 0.30, chinY: 0.55)
        XCTAssertEqual(nan, mid)
    }

    /// End to end: an off-centre face still renders to a compliant square.
    func testOffCentreFaceStillExportsASquare() throws {
        let img = try XCTUnwrap(ExportPipeline.makePassportImage(
            from: sourceImage(width: 1800, height: 2400),
            crownY: 0.30, chinY: 0.55, centerX: 0.35))
        XCTAssertEqual(img.extent.width, img.extent.height, accuracy: 0.5)
    }

    func testInfiniteExtentIsRejected() {
        XCTAssertNil(ExportPipeline.makePassportImage(
            from: CIImage(color: .gray), crownY: 0.2, chinY: 0.6),
                     "an image with infinite extent has no geometry to crop")
    }
}
