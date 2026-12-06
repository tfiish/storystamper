import Foundation

enum AppInfo {
    /// Shown in the sidebar footer. Read from the bundle when running as an
    /// installed app; `swift run` produces a bare executable with no
    /// Info.plist, so keep `developmentVersion` in step with Support/Info.plist.
    static let displayName = "Story Stamper"
    static let developmentVersion = "2.4.6"
    static let repositoryURL = URL(string: "https://github.com/tfiish/storystamper")
    /// The repository as a link reads in a sentence: the URL without its
    /// scheme. Derived, so the text and its destination cannot disagree.
    static let repositoryLabel = repositoryURL.map { ($0.host() ?? "") + $0.path() }

    static var version: String {
        let bundled = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        return bundled ?? developmentVersion
    }
}
