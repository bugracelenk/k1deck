import Foundation
@testable import K1DeckCore
import Testing
@testable import K1Deck

private let imported = DeckConfig(scenes: [DeckScene(name: "Imported")], currentScene: 0)
private struct ImportFailed: Error {}

@Test func loadedConfigIsUsedAndNothingIsImported() throws {
    try withTemporaryDirectory { root in
        let store = ConfigStore(directory: root)
        try store.save(imported)

        let startup = try Startup.load(from: store) {
            Issue.record("imported")
            return nil
        }

        #expect(startup == Startup(config: imported, notice: nil))
    }
}

@Test func missingConfigIsImportedAndSaved() throws {
    try withTemporaryDirectory { root in
        let store = ConfigStore(directory: root)

        let startup = try Startup.load(from: store) { imported }

        #expect(startup == Startup(config: imported, notice: nil))
        #expect(try store.load() == .loaded(imported))
    }
}

@Test(arguments: [false, true])
func blankConfigWhenThereIsNothingToImport(throwing: Bool) throws {
    try withTemporaryDirectory { root in
        let store = ConfigStore(directory: root)

        let startup = try Startup.load(from: store) {
            if throwing { throw ImportFailed() }
            return nil
        }

        #expect(startup.config.scenes.map(\.name) == ["Scene 1"])
        #expect(startup.notice == nil)
        #expect(try store.load() == .missing)
    }
}

@Test func damagedConfigGivesABlankOneAndSaysWhereTheCopyIs() throws {
    try withTemporaryDirectory { root in
        try Data("nonsense".utf8).write(to: root.appending(path: "config.json"))

        let startup = try Startup.load(from: ConfigStore(directory: root)) {
            Issue.record("imported")
            return nil
        }

        let backup = try #require(try FileManager.default.contentsOfDirectory(atPath: root.path).first)
        #expect(startup.config.scenes.map(\.name) == ["Scene 1"])
        #expect(startup.notice == "Your settings file was damaged. A copy was kept as \(backup).")
    }
}

@Test func unreadableConfigIsLeftAlone() throws {
    try withTemporaryDirectory { root in
        // A folder cannot be read as a file.
        let file = root.appending(path: "config.json")
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)

        #expect(throws: (any Error).self) {
            try Startup.load(from: ConfigStore(directory: root)) { imported }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["config.json"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: file.path).isEmpty)
    }
}
