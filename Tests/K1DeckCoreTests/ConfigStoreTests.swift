import Foundation
import Testing
import K1DeckCore

/// Runs `body` with a store on a data folder that does not exist yet, then deletes everything.
private func withStore(_ body: (ConfigStore, URL) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "K1DeckTests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let directory = root.appending(path: "data")
    try body(ConfigStore(directory: directory), directory)
}

private func writeConfigFile(_ bytes: Data, in directory: URL) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try bytes.write(to: directory.appending(path: "config.json"))
}

/// A config that uses every kind of action.
private func filledConfig() throws -> DeckConfig {
    var config = DeckConfig.blank()
    config.setKey(0, KeyConfig(action: .openApp(path: "/Applications/Safari.app"), iconFile: "a.png"))
    config.setKey(1, KeyConfig(action: .media(.playPause)))
    config.setKey(2, KeyConfig(action: .website(try #require(URL(string: "https://example.com")))))
    config.setKey(3, KeyConfig(action: .hotkey(Hotkey(keyCode: 8, modifiers: .max, label: "Cmd C"))))
    config.addPage()
    config.addScene()
    config.renameScene(config.scenes[1].id, to: "Work")
    config.brightness = 80
    return config
}

@Test func savedConfigLoadsEqual() throws {
    try withStore { store, _ in
        let config = try filledConfig()
        try store.save(config)
        let result = try store.load()
        #expect(result == .loaded(config))
    }
}

@Test func savingAgainReplacesTheConfig() throws {
    try withStore { store, directory in
        try store.save(try filledConfig())
        let config = DeckConfig.blank()
        try store.save(config)
        let result = try store.load()
        #expect(result == .loaded(config))
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["config.json"])
    }
}

@Test func savingAnInvalidConfigThrowsAndKeepsTheFile() throws {
    try withStore { store, directory in
        try store.save(try filledConfig())
        let file = directory.appending(path: "config.json")
        let bytes = try Data(contentsOf: file)
        var invalid = DeckConfig.blank()
        invalid.currentScene = 1

        #expect(throws: ConfigStore.SaveError.invalidConfig) { try store.save(invalid) }

        #expect(try Data(contentsOf: file) == bytes)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["config.json"])
    }
}

@Test func savingAnInvalidConfigCreatesNothing() throws {
    try withStore { store, directory in
        var invalid = DeckConfig.blank()
        invalid.brightness = 101

        #expect(throws: ConfigStore.SaveError.invalidConfig) { try store.save(invalid) }

        #expect(!FileManager.default.fileExists(atPath: directory.path))
    }
}

@Test func savesReadableJSON() throws {
    try withStore { store, directory in
        try store.save(try filledConfig())

        let text = try String(contentsOf: directory.appending(path: "config.json"), encoding: .utf8)
        #expect(text.contains("\n  \"brightness\" : 80,\n  \"currentScene\" : 1,\n"))
        #expect(text.contains("\"/Applications/Safari.app\""))
    }
}

@Test func noFileIsMissing() throws {
    try withStore { store, directory in
        let result = try store.load()
        #expect(result == .missing)
        #expect(!FileManager.default.fileExists(atPath: directory.path))
    }
}

/// The saved form of a blank config after `edit`.
private func savedBytes(_ edit: (inout DeckConfig) -> Void) throws -> Data {
    var config = DeckConfig.blank()
    edit(&config)
    return try JSONEncoder().encode(config)
}

private let damagedFiles: [String: @Sendable () throws -> Data] = [
    "invalid JSON": { Data("{ \"version\": 1,".utf8) },
    "empty": { Data() },
    "5 keys": { try savedBytes { $0.scenes[0].pages[0].keys.removeLast() } },
    "current scene out of range": { try savedBytes { $0.currentScene = 1 } },
    "version 2": { try savedBytes { $0.version = 2 } },
]

@Test(arguments: damagedFiles.keys.sorted())
func damagedFileIsMovedAsideUnchanged(damage: String) throws {
    let makeBytes = try #require(damagedFiles[damage])
    let bytes = try makeBytes()
    try withStore { store, directory in
        try writeConfigFile(bytes, in: directory)

        let result = try store.load()

        guard case .recovered(let backup) = result else {
            Issue.record("expected .recovered, got \(result)")
            return
        }
        #expect(backup.lastPathComponent.wholeMatch(of: /config\.damaged-\d{8}T\d{6}Z(-\d+)?\.json/) != nil)
        #expect(backup.deletingLastPathComponent().standardizedFileURL.path == directory.standardizedFileURL.path)
        #expect(try Data(contentsOf: backup) == bytes)
        let afterwards = try store.load()
        #expect(afterwards == .missing)
    }
}

@Test func recoveriesInTheSameSecondKeepEveryOriginal() throws {
    try withStore { store, directory in
        let originals = (1...3).map { Data("damaged \($0)".utf8) }
        var backups: [URL] = []
        for bytes in originals {
            try writeConfigFile(bytes, in: directory)
            guard case .recovered(let backup) = try store.load() else {
                Issue.record("expected .recovered")
                return
            }
            backups.append(backup)
        }

        #expect(Set(backups).count == 3)
        #expect(try backups.map { try Data(contentsOf: $0) } == originals)
    }
}

@Test func unreadableFileThrowsAndStaysInPlace() throws {
    try withStore { store, directory in
        let config = try filledConfig()
        try store.save(config)
        let file = directory.appending(path: "config.json").path
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file)

        #expect(throws: CocoaError.self) { try store.load() }

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["config.json"])
        let result = try store.load()
        #expect(result == .loaded(config))
    }
}

@Test func addedIconOutlivesItsSource() throws {
    try withStore { store, directory in
        let source = directory.deletingLastPathComponent().appending(path: "Picture.PNG")
        try Data([1, 2, 3]).write(to: source)

        let file = try store.addIcon(from: source)
        try FileManager.default.removeItem(at: source)

        #expect(file.wholeMatch(of: /[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}\.png/) != nil)
        #expect(store.iconURL(file).path == directory.appending(path: "icons/\(file)").path)
        #expect(try Data(contentsOf: store.iconURL(file)) == Data([1, 2, 3]))
    }
}

@Test func addedIconCopiesWhatALinkPointsTo() throws {
    try withStore { store, directory in
        let target = directory.deletingLastPathComponent().appending(path: "target.jpg")
        let link = directory.deletingLastPathComponent().appending(path: "link.jpg")
        try Data([4, 5]).write(to: target)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        let file = try store.addIcon(from: link)
        try FileManager.default.removeItem(at: target)

        #expect(try Data(contentsOf: store.iconURL(file)) == Data([4, 5]))
    }
}

@Test func everyAddedIconGetsItsOwnName() throws {
    try withStore { store, directory in
        let source = directory.deletingLastPathComponent().appending(path: "picture")
        try Data([1]).write(to: source)

        let first = try store.addIcon(from: source)
        let second = try store.addIcon(from: source)

        #expect(first != second)
        #expect(!first.contains("."))
        var config = DeckConfig.blank()
        config.setKey(0, KeyConfig(iconFile: first))
        #expect(config.isValid())
    }
}
