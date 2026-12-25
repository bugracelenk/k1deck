import Foundation
import Testing
@testable import K1Deck

@Test func appsOfAllFoldersAreListedByNameWithoutLookingInside() throws {
    try withTemporaryDirectory { root in
        let first = root.appending(path: "first")
        let second = root.appending(path: "second")
        for path in [
            "first/Zed.app", "first/Utilities/Terminal.app", "first/Zed.app/Contents/Helper.app",
            "first/.Hidden.app", "first/a/b/TooDeep.app", "second/alpha.app", "second/notes.txt",
        ] {
            try FileManager.default.createDirectory(at: root.appending(path: path), withIntermediateDirectories: true)
        }
        try FileManager.default.createSymbolicLink(
            at: second.appending(path: "Linked.app"), withDestinationURL: first.appending(path: "Zed.app"))

        // As Safari's link in the Applications folder is.
        var flagged = second.appending(path: "Flagged.app")
        try FileManager.default.createDirectory(at: flagged, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isHidden = true
        try flagged.setResourceValues(values)

        let apps = InstalledApps.list(in: [first, second, root.appending(path: "absent")])

        #expect(apps.map(\.name) == ["alpha", "Flagged", "Linked", "Terminal", "Zed"])
        #expect(apps.last?.path.hasSuffix("first/Zed.app") == true)
    }
}
