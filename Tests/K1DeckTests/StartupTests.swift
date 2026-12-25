import Foundation
@testable import K1DeckCore
import Testing
@testable import K1Deck

private let imported = DeckConfig(scenes: [DeckScene(name: "Imported")], currentScene: 0)
private let complete = StreamDockImport.Imported(config: imported)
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

        let startup = try Startup.load(from: store) { complete }

        #expect(startup == Startup(config: imported, notice: nil))
        #expect(try store.load() == .loaded(imported))
    }
}

@Test func blankConfigWhenThereIsNothingToImport() throws {
    try withTemporaryDirectory { root in
        let store = ConfigStore(directory: root)

        let startup = try Startup.load(from: store) { nil }

        #expect(startup.config.scenes.map(\.name) == ["Scene 1"])
        #expect(startup.notice == nil)
        #expect(try store.load() == .missing)
    }
}

@Test func failedImportGivesABlankConfigAndSaysSo() throws {
    try withTemporaryDirectory { root in
        let store = ConfigStore(directory: root)

        let startup = try Startup.load(from: store) { throw ImportFailed() }

        #expect(startup.config.scenes.map(\.name) == ["Scene 1"])
        #expect(startup.notice == "K1Deck could not import your StreamDock scenes.")
        // So that a later launch looks again.
        #expect(try store.load() == .missing)
    }
}

@Test func importWithoutSomeIconsIsUsedAndSaysSo() throws {
    try withTemporaryDirectory { root in
        let store = ConfigStore(directory: root)

        let startup = try Startup.load(from: store) {
            StreamDockImport.Imported(config: imported, isMissingIcons: true)
        }

        #expect(startup == Startup(config: imported, notice: "Some icons could not be imported from StreamDock."))
        #expect(try store.load() == .loaded(imported))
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
            try Startup.load(from: ConfigStore(directory: root)) { complete }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["config.json"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: file.path).isEmpty)
    }
}
