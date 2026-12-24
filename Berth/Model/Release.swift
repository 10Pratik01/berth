import Foundation

/// Berth's published releases on GitHub, and the checks a download must pass before it is installed.
enum Release {
    static let latest = URL(string: "https://api.github.com/repos/10Pratik01/berth/releases/latest")!
    /// Only files attached to Berth's own releases are downloaded; GitHub then redirects to its file servers.
    static let downloads = "https://github.com/10Pratik01/berth/releases/download/"
    static let pages = "https://github.com/10Pratik01/berth/releases/"

    /// The parts of GitHub's answer Berth uses.
    struct Info: Decodable {
        struct Asset: Decodable { let name: String; let browser_download_url: URL; let size: Int }
        let tag_name: String
        let html_url: URL
        let assets: [Asset]
        let draft: Bool?
        let prerelease: Bool?

        var version: String { Release.version(tag_name) }
        /// The Berth.zip attached to this release, if it is one of Berth's own downloads.
        var zip: Asset? { assets.first { $0.name == "Berth.zip" && Release.isOwnDownload($0.browser_download_url) } }
    }

    /// "v1.5.0" -> "1.5.0"
    static func version(_ tag: String) -> String { tag.hasPrefix("v") ? String(tag.dropFirst()) : tag }

    /// Compares dotted version numbers part by part, so 1.10.0 is newer than 1.9.0. Anything unreadable is not newer.
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        func parts(_ text: String) -> [Int]? {
            let pieces = version(text).split(separator: ".").map { Int($0) }
            return pieces.isEmpty || pieces.contains(nil) ? nil : pieces.compactMap { $0 }
        }
        guard let new = parts(candidate), let old = parts(current) else { return false }
        for index in 0..<max(new.count, old.count) {
            let a = index < new.count ? new[index] : 0, b = index < old.count ? old[index] : 0
            if a != b { return a > b }
        }
        return false
    }

    static func isOwnDownload(_ url: URL) -> Bool { url.absoluteString.hasPrefix(downloads) && !url.absoluteString.contains("..") }
    static func isOwnPage(_ url: URL) -> Bool { url.absoluteString.hasPrefix(pages) }
}
