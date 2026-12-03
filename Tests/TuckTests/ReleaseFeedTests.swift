import Foundation
import XCTest
@testable import TuckCore

final class ReleaseFeedTests: XCTestCase {
    func testSelectsNewestPublishedDownloadNumerically() throws {
        let feed = Data("""
        [
          {"tag_name":"v0.9.1","draft":false,"assets":[{"name":"Tuck.zip"}]},
          {"tag_name":"v0.10.0","draft":false,"assets":[{"name":"Tuck.dmg"}]},
          {"tag_name":"v0.11.0","draft":true,"assets":[{"name":"Tuck.dmg"}]},
          {"tag_name":"v0.12.0","draft":false,"assets":[{"name":"BuildInfo.plist"}]},
          {"tag_name":"v0.13.0-test","draft":false,"assets":[{"name":"Tuck.dmg"}]}
        ]
        """.utf8)
        let update = try XCTUnwrap(ReleaseFeed.newerDownload(in: feed, installed: "0.9.0"))
        XCTAssertEqual(update.version, "0.10.0")
        XCTAssertEqual(update.page.lastPathComponent, "v0.10.0")
        XCTAssertNil(try ReleaseFeed.newerDownload(in: feed, installed: "0.10.0"))
    }
}
