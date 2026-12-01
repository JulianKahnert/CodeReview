import Foundation

extension URL {
    /// One spelling per file-system location: symlinks resolved, no trailing slash — so a panel's
    /// URL, a resumed bookmark's and a path string read off disk all key the same folder.
    package var canonicalPath: String {
        (resolvingSymlinksInPath().path(percentEncoded: false) as NSString).standardizingPath
    }
}
