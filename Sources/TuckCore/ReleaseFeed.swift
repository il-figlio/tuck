import Foundation

public enum ReleaseFeed {
    public struct Download: Equatable {
        public let version: String
        public let page: URL
    }

    private struct Release: Decodable {
        struct Asset: Decodable { let name: String }
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
    }

    public static let downloadsPage = URL(string: "https://github.com/il-figlio/tuck/releases")!
    public static let endpoint = URL(string: "https://api.github.com/repos/il-figlio/tuck/releases?per_page=30")!

    private enum Failure: Error { case rateLimited, unavailable }

    public static func validate(_ response: HTTPURLResponse) throws {
        if response.statusCode == 429 || (response.statusCode == 403 && response.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0") {
            throw Failure.rateLimited
        }
        guard response.statusCode == 200 else { throw Failure.unavailable }
    }

    public static func failureMessage(_ error: Error) -> String {
        switch error {
        case URLError.notConnectedToInternet, URLError.networkConnectionLost:
            return "Check your internet connection and try again."
        case URLError.timedOut:
            return "GitHub took too long to respond. Try again in a moment."
        case Failure.rateLimited:
            return "GitHub has temporarily limited update checks. Try again later or view downloads directly."
        case is DecodingError:
            return "Tuck couldn’t read the release list. Check the downloads page for the latest version."
        default:
            return "Tuck couldn’t reach the public release list on GitHub. Try again later or view downloads directly."
        }
    }

    public static func newerDownload(in data: Data, installed: String) throws -> Download? {
        guard let current = version(installed) else { return nil }
        let releases = try JSONDecoder().decode([Release].self, from: data)
        let candidates = releases.compactMap { release -> (tag: String, parts: [Int])? in
            guard !release.draft, !release.prerelease,
                  release.assets.contains(where: { $0.name == "Tuck.dmg" || $0.name == "Tuck.zip" }),
                  let parts = version(release.tag_name), current.lexicographicallyPrecedes(parts)
            else { return nil }
            return (release.tag_name, parts)
        }
        guard let newest = candidates.max(by: { $0.parts.lexicographicallyPrecedes($1.parts) }) else { return nil }
        return Download(version: newest.parts.map(String.init).joined(separator: "."),
                        page: downloadsPage.appendingPathComponent("tag").appendingPathComponent(newest.tag))
    }

    private static func version(_ value: String) -> [Int]? {
        let tag = value.hasPrefix("v") ? value.dropFirst() : Substring(value)
        let parts = tag.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } })
        else { return nil }
        let numbers = parts.compactMap { Int($0) }
        return numbers.count == 3 ? numbers : nil
    }
}
