import Foundation
import XCTest
@testable import PsychoMode

final class FeatureDataSafetyTests: XCTestCase {
    func testLegacyModeConfigurationDecodesWithoutBrowserRules() throws {
        let data = Data(
            """
            {
              "id": "4D92E89A-817A-4D5D-8B10-6757A2CB74A8",
              "name": "Legacy mode",
              "allowedApplications": []
            }
            """.utf8
        )

        let mode = try JSONDecoder().decode(StudyMode.self, from: data)

        XCTAssertEqual(mode.name, "Legacy mode")
        XCTAssertTrue(mode.blockedDomains.isEmpty)
    }

    func testDomainRulesAcceptOnlyBareDomainsAndDeduplicateThem() {
        XCTAssertEqual(WebsiteRule.normalizedDomain("  YouTube.COM  "), "youtube.com")
        XCTAssertNil(WebsiteRule.normalizedDomain("https://youtube.com"))
        XCTAssertNil(WebsiteRule.normalizedDomain("youtube.com/watch"))
        XCTAssertNil(WebsiteRule.normalizedDomain("*.youtube.com"))
        XCTAssertNil(WebsiteRule.normalizedDomain("localhost"))
        XCTAssertNil(WebsiteRule.normalizedDomain("bad-.example.com"))
        XCTAssertEqual(
            WebsiteRule.normalizedDomains(["YouTube.com", "youtube.com", "reddit.com"]),
            ["reddit.com", "youtube.com"]
        )
    }

    func testBrowserExportContainsOnlyTheModeNameAndDomains() throws {
        let mode = StudyMode(
            id: UUID(),
            name: "Writing",
            allowedApplications: [],
            blockedDomains: ["youtube.com", "reddit.com"]
        )

        let data = try BrowserRuleExport.data(for: mode)
        let document = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(document["version"] as? Int, 1)
        XCTAssertEqual(document["modeName"] as? String, "Writing")
        XCTAssertEqual(document["domains"] as? [String], ["reddit.com", "youtube.com"])
        XCTAssertEqual(document.count, 3)
    }
}
