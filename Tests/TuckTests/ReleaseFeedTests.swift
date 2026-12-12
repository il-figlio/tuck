import Foundation
import XCTest
@testable import TuckCore

final class ReleaseFeedTests: XCTestCase {
    func testUpdateFailuresDistinguishConnectivityAndRateLimitsFromUnavailableReleases() throws {
        func response(_ status: Int, remaining: String = "4") -> HTTPURLResponse {
            HTTPURLResponse(url: ReleaseFeed.endpoint, statusCode: status, httpVersion: nil,
                            headerFields: ["X-RateLimit-Remaining": remaining])!
        }
        try ReleaseFeed.validate(response(200, remaining: "0"))
        for limited in [response(403, remaining: "0"), response(429)] {
            XCTAssertThrowsError(try ReleaseFeed.validate(limited)) { error in
                XCTAssertTrue(ReleaseFeed.failureMessage(error).contains("temporarily limited"))
            }
        }
        for status in [403, 404, 503] {
            XCTAssertThrowsError(try ReleaseFeed.validate(response(status))) { error in
                XCTAssertTrue(ReleaseFeed.failureMessage(error).contains("public release list"))
            }
        }
        XCTAssertTrue(ReleaseFeed.failureMessage(URLError(.notConnectedToInternet)).contains("internet connection"))
        XCTAssertTrue(ReleaseFeed.failureMessage(URLError(.timedOut)).contains("too long"))
        XCTAssertThrowsError(try ReleaseFeed.newerDownload(in: Data(), installed: "1.0.0")) { error in
            XCTAssertTrue(ReleaseFeed.failureMessage(error).contains("read the release list"))
        }
    }

    func testSelectsNewestPublishedDownloadNumerically() throws {
        let feed = Data("""
        [
          {"tag_name":"v0.9.1","draft":false,"prerelease":false,"assets":[{"name":"Tuck.zip"}]},
          {"tag_name":"v0.10.0","draft":false,"prerelease":false,"assets":[{"name":"Tuck.dmg"}]},
          {"tag_name":"v0.11.0","draft":true,"prerelease":false,"assets":[{"name":"Tuck.dmg"}]},
          {"tag_name":"v0.12.0","draft":false,"prerelease":false,"assets":[{"name":"BuildInfo.plist"}]},
          {"tag_name":"v0.13.0-test","draft":false,"prerelease":false,"assets":[{"name":"Tuck.dmg"}]},
          {"tag_name":"v0.14.0","draft":false,"prerelease":true,"assets":[{"name":"Tuck.zip"}]}
        ]
        """.utf8)
        let update = try XCTUnwrap(ReleaseFeed.newerDownload(in: feed, installed: "0.9.0"))
        XCTAssertEqual(update.version, "0.10.0")
        XCTAssertEqual(update.page.absoluteString, "https://github.com/il-figlio/tuck/releases/tag/v0.10.0")
        XCTAssertEqual(ReleaseFeed.endpoint.absoluteString, "https://api.github.com/repos/il-figlio/tuck/releases?per_page=30")
        XCTAssertNil(try ReleaseFeed.newerDownload(in: feed, installed: "0.10.0"))
    }
}
