import Foundation
import XCTest
@testable import PassCheck

/// The privacy manifest is a resource, so nothing but a test can prove it reached the app
/// bundle, and nothing but a test can prove it still says what App Store Connect says.
final class PrivacyManifestTests: XCTestCase {
    private func manifest() throws -> [String: Any] {
        let url = try XCTUnwrap(Bundle(for: Store.self).url(forResource: "PrivacyInfo",
                                                             withExtension: "xcprivacy"),
                                "PrivacyInfo.xcprivacy is not in the app bundle — XcodeGen did not treat it as a resource")
        let data = try Data(contentsOf: url)
        let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        return try XCTUnwrap(plist as? [String: Any], "the manifest is not a dictionary plist")
    }

    func testTheManifestIsInTheAppBundle() throws {
        _ = try manifest()
    }

    func testTheManifestDeclaresNoTrackingAndNoCollectedData() throws {
        let m = try manifest()
        XCTAssertEqual(m["NSPrivacyTracking"] as? Bool, false)
        XCTAssertEqual((m["NSPrivacyTrackingDomains"] as? [Any])?.count, 0)
        XCTAssertEqual((m["NSPrivacyCollectedDataTypes"] as? [Any])?.count, 0)
        XCTAssertEqual((m["NSPrivacyAccessedAPITypes"] as? [Any])?.count, 0)
    }
}
