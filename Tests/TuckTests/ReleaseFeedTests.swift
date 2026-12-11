import Foundation
import XCTest
@testable import TuckCore

final class ReleaseFeedTests: XCTestCase {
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
