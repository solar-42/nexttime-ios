import Foundation
import ImageIO
import XCTest

final class BrandAssetTests: XCTestCase {
    private var project: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    func testAvatarReleaseVersionMatchesProjectGeneratorAndNotes() throws {
        let generator = try String(contentsOf: project.appendingPathComponent("Tools/generate-project.py"), encoding: .utf8)
        let pbx = try String(contentsOf: project.appendingPathComponent("NextTime.xcodeproj/project.pbxproj"), encoding: .utf8)
        let notes = try String(contentsOf: project.appendingPathComponent("App/AppRelease.swift"), encoding: .utf8)
        let changelog = try String(contentsOf: project.appendingPathComponent("CHANGELOG.md"), encoding: .utf8)
        XCTAssertTrue(generator.contains("'MARKETING_VERSION':'1.1.0'"))
        XCTAssertTrue(generator.contains("'CURRENT_PROJECT_VERSION':'6'"))
        for bundle in ["cc.solar42.nexttime", "cc.solar42.nexttime.share"] {
            let configurations = pbx.split(separator: "\n").filter { $0.contains("PRODUCT_BUNDLE_IDENTIFIER = \(bundle);") }
            XCTAssertEqual(configurations.count, 2)
            for name in ["Debug", "Release"] {
                let settings = try XCTUnwrap(configurations.first { $0.contains("name = \(name);") })
                XCTAssertTrue(settings.contains("MARKETING_VERSION = 1.1.0;"))
                XCTAssertTrue(settings.contains("CURRENT_PROJECT_VERSION = 6;"))
                XCTAssertTrue(settings.contains("CODE_SIGN_ENTITLEMENTS = NextTime.entitlements;"))
            }
        }
        XCTAssertTrue(notes.contains("Section(\"1.1.0 · 构建 6\")"))
        XCTAssertTrue(changelog.contains("## 1.1.0（构建 6）"))
    }

    func testPublicPlaceholderAssetsAreDecodableAndHaveExpectedDimensions() throws {
        for (relative, size) in [("AppIcon.appiconset/AppIcon.png", 1024),
                                ("NextTimeBrand.imageset/NextTimeBrand.png", 1024),
                                ("Solar42Avatar.imageset/solar42.png", 512)] {
            let file = project.appendingPathComponent("App/Assets.xcassets/" + relative)
            let source = try XCTUnwrap(CGImageSourceCreateWithData(try Data(contentsOf: file) as CFData, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertEqual(image.width, size)
            XCTAssertEqual(image.height, size)
        }
    }
}
