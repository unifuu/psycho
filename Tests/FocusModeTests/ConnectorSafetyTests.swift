import AppKit
import Foundation
import XCTest
@testable import FocusMode

final class ConnectorSafetyTests: XCTestCase {
    func testMiniWindowPlacementUsesTheTopRightOfTheVisibleScreen() {
        let origin = PsychoWindowPlacement.topRightOrigin(
            windowFrameSize: NSSize(width: 248, height: 80),
            in: NSRect(x: 0, y: 0, width: 1_440, height: 900)
        )

        XCTAssertEqual(origin.x, 1_180, accuracy: 0.001)
        XCTAssertEqual(origin.y, 808, accuracy: 0.001)
    }

    func testRestoredDashboardOriginStaysVisibleAfterScreenChanges() {
        let origin = PsychoWindowPlacement.visibleOrigin(
            for: NSPoint(x: -900, y: 2_000),
            windowFrameSize: NSSize(width: 420, height: 524),
            in: NSRect(x: 0, y: 0, width: 1_440, height: 900)
        )

        XCTAssertEqual(origin.x, 12, accuracy: 0.001)
        XCTAssertEqual(origin.y, 364, accuracy: 0.001)
    }

    func testDashboardFallbackOriginIsCenteredOnTheVisibleScreen() {
        let origin = PsychoWindowPlacement.centeredOrigin(
            windowFrameSize: NSSize(width: 420, height: 524),
            in: NSRect(x: 0, y: 0, width: 1_440, height: 900)
        )

        XCTAssertEqual(origin.x, 510, accuracy: 0.001)
        XCTAssertEqual(origin.y, 188, accuracy: 0.001)
    }

    func testOnlySelectedAppleAppsAreEligibleForFocusRestrictions() {
        XCTAssertTrue(ApplicationRestrictionPolicy.isEligibleForFocusMode(bundleIdentifier: "com.apple.Safari"))
        XCTAssertTrue(ApplicationRestrictionPolicy.isEligibleForFocusMode(bundleIdentifier: "com.apple.Music"))
        XCTAssertTrue(ApplicationRestrictionPolicy.isEligibleForFocusMode(bundleIdentifier: "com.apple.iCal"))
        XCTAssertTrue(ApplicationRestrictionPolicy.isEligibleForFocusMode(bundleIdentifier: "com.apple.Notes"))
        XCTAssertTrue(ApplicationRestrictionPolicy.isEligibleForFocusMode(bundleIdentifier: "com.apple.reminders"))
        XCTAssertFalse(ApplicationRestrictionPolicy.isEligibleForFocusMode(bundleIdentifier: "com.apple.finder"))
        XCTAssertFalse(ApplicationRestrictionPolicy.isEligibleForFocusMode(bundleIdentifier: "com.apple.dock"))
        XCTAssertTrue(ApplicationRestrictionPolicy.isEligibleForFocusMode(bundleIdentifier: "com.openai.codex"))
    }

    func testHugeContentLengthIsRejectedWithoutOverflow() {
        let request = "POST /v1/sessions HTTP/1.1\r\nContent-Length: 9223372036854775807\r\n\r\n"

        XCTAssertNil(HTTPRequest(data: Data(request.utf8)))
    }

    func testRequestParserNormalizesHeadersAndBody() {
        let body = #"{"mode_id":"4D92E89A-817A-4D5D-8B10-6757A2CB74A8","duration_minutes":60}"#
        let request = "POST /v1/sessions HTTP/1.1\r\nAuthorization: Bearer test\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)"

        let parsed = HTTPRequest(data: Data(request.utf8))

        XCTAssertEqual(parsed?.method, "POST")
        XCTAssertEqual(parsed?.path, "/v1/sessions")
        XCTAssertEqual(parsed?.headers["authorization"], "Bearer test")
        XCTAssertEqual(String(data: parsed?.body ?? Data(), encoding: .utf8), body)
    }

    func testMCPDurationRequiresAnIntegerAndRejectsBoolean() {
        XCTAssertEqual(ConnectorRequestValidation.integer(NSNumber(value: 60)), 60)
        XCTAssertNil(ConnectorRequestValidation.integer(NSNumber(value: 5.5)))
        XCTAssertNil(ConnectorRequestValidation.integer(NSNumber(value: true)))
        XCTAssertNil(ConnectorRequestValidation.integer("60"))
    }

    func testMCPRejectsOriginsAndUnknownProtocolVersions() {
        XCTAssertTrue(ConnectorRequestValidation.acceptsMCPOrigin([:]))
        XCTAssertFalse(ConnectorRequestValidation.acceptsMCPOrigin(["origin": "https://untrusted.example"]))
        XCTAssertTrue(ConnectorRequestValidation.isSupportedMCPVersion("2025-06-18"))
        XCTAssertFalse(ConnectorRequestValidation.isSupportedMCPVersion("2025-03-26"))
    }

    func testBearerTokenRequiresTheExpectedAuthorizationForm() {
        XCTAssertEqual(ConnectorRequestValidation.bearerToken(["authorization": "Bearer token-value"]), "token-value")
        XCTAssertNil(ConnectorRequestValidation.bearerToken([:]))
        XCTAssertNil(ConnectorRequestValidation.bearerToken(["authorization": "Basic token-value"]))
        XCTAssertNil(ConnectorRequestValidation.bearerToken(["authorization": "Bearer "]))
    }

    func testOpenAPIDocumentUsesTheServingOriginAndDescribesResponses() async throws {
        let data = await MainActor.run { ConnectorSpecification.openAPIData }
        let document = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let servers = try XCTUnwrap(document["servers"] as? [[String: Any]])
        let firstServer = try XCTUnwrap(servers.first)
        let components = try XCTUnwrap(document["components"] as? [String: Any])
        let schemas = try XCTUnwrap(components["schemas"] as? [String: Any])

        XCTAssertEqual(firstServer["url"] as? String, "/")
        XCTAssertNotNil(schemas["ModesResponse"])
        XCTAssertNotNil(schemas["SessionResponse"])
        XCTAssertNotNil(schemas["ErrorResponse"])
    }

    func testConnectorStatusDocumentProvidesSafeDiscoveryLinks() async throws {
        let data = await MainActor.run { ConnectorSpecification.statusData }
        let document = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: String])

        XCTAssertEqual(document["status"], "ready")
        XCTAssertEqual(document["openapi"], "/openapi.json")
        XCTAssertEqual(document["mcp"], "/mcp")
        XCTAssertNil(document["token"])
    }

    func testConnectorResponsesDoNotEncodeAllowlistsOrCalendarData() throws {
        let modes = AgentControlResult.modes([
            AgentModeSummary(id: UUID(uuidString: "4D92E89A-817A-4D5D-8B10-6757A2CB74A8")!, name: "Japanese Study")
        ])
        let session = AgentControlResult.session(
            AgentSessionStatus(
                isActive: true,
                activeModeID: UUID(uuidString: "4D92E89A-817A-4D5D-8B10-6757A2CB74A8"),
                activeModeName: "Japanese Study",
                remainingSeconds: 3_600,
                restrictionsPaused: false
            )
        )

        let encoded = String(data: try JSONEncoder().encode([modes, session]), encoding: .utf8) ?? ""

        XCTAssertFalse(encoded.contains("allowedApplications"))
        XCTAssertFalse(encoded.localizedCaseInsensitiveContains("calendar"))
        XCTAssertFalse(encoded.contains("bundleIdentifier"))
    }
}
