import Foundation
import XCTest

final class PrivacyManifestTests: XCTestCase {
    /// Also accepts the archived manifest so release verification checks shipped data.
    func testOwnAppPreferencesDeclareApprovedUserDefaultsReason() throws {
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = ProcessInfo.processInfo.environment["NEXTTIME_PRIVACY_MANIFEST"]
            .map { URL(fileURLWithPath: $0) }
            ?? project.appendingPathComponent("App/PrivacyInfo.xcprivacy")
        let manifest = try XCTUnwrap(PropertyListSerialization.propertyList(
            from: Data(contentsOf: file), format: nil) as? [String: Any])
        let declarations = try XCTUnwrap(manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        let preferences = declarations.filter {
            $0["NSPrivacyAccessedAPIType"] as? String == "NSPrivacyAccessedAPICategoryUserDefaults"
        }
        XCTAssertEqual(preferences.count, 1, "Declare the app preferences API exactly once")
        let declaration = try XCTUnwrap(preferences.first, "AppStorage and resetPreferences require a UserDefaults reason")
        XCTAssertEqual(declaration["NSPrivacyAccessedAPITypeReasons"] as? [String], ["CA92.1"],
                       "NextTime reads and writes only its own app preferences, not shared or managed defaults")
    }
}
