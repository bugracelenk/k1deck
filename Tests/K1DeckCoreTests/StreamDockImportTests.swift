import Foundation
import Testing
import K1DeckCore

/// A made-up StreamDock profiles folder and a K1Deck data folder, both temporary.
private struct Folders {
    let profiles: URL
    let data: URL
    let store: ConfigStore

    init(in root: URL) {
        profiles = root.appending(path: "profiles")
        data = root.appending(path: "data")
        store = ConfigStore(directory: data)
    }

    /// Adds `<id>.sdProfile`. Each of `images` becomes a file in `Images/` that holds its own name.
    @discardableResult
    func addProfile(
        _ id: String,
        name: String,
        device: String = "K1ProUS",
        actions: [String: Any],
        images: [String] = []
    ) throws -> URL {
        let folder = profiles.appending(path: "\(id).sdProfile")
        let imagesFolder = folder.appending(path: "Images")
        try FileManager.default.createDirectory(at: imagesFolder, withIntermediateDirectories: true)
        let manifest: [String: Any] = ["Name": name, "DeviceUUID": device, "Actions": actions]
        try JSONSerialization.data(withJSONObject: manifest).write(to: folder.appending(path: "manifest.json"))
        for image in images {
            try Data(image.utf8).write(to: imagesFolder.appending(path: image))
        }
        return folder
    }

    func importScenes() throws -> StreamDockImport.Imported? {
        try StreamDockImport.run(profiles: profiles, store: store)
    }

    func run() throws -> DeckConfig? {
        try importScenes()?.config
    }

    /// What the icon of `key` holds. For a copied image that is its name in the profile.
    func icon(of key: KeyConfig) throws -> String? {
        try key.iconFile.map { try String(contentsOf: store.iconURL($0), encoding: .utf8) }
    }

    var copiedIcons: [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: data.appending(path: "icons").path)) ?? []
    }
}

private func withFolders(_ body: (Folders) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "K1DeckTests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try body(Folders(in: root))
}

/// An entry of a manifest's `Actions`. `type` is the identifier without its `com.hotspot.streamdock.` start.
private func entry(_ type: String, image: String, settings: Any = [String: Any]()) -> [String: Any] {
    ["UUID": "com.hotspot.streamdock.\(type)", "Settings": settings, "State": 0, "States": [["Image": image]]]
}

private func openApp(_ path: String, image: String) -> [String: Any] {
    let applications = [["name": "Other", "path": "/Applications/Other.app"], ["name": "Chosen", "path": path]]
    return entry("system.openApps", image: image, settings: ["appId": 1, "applications": applications])
}

private let appNames = ["WhatsApp", "Spotify", "iTerm", "Telegram", "Chrome", "Docker"]

private func addScenes1(to folders: Folders) throws {
    var actions: [String: Any] = [:]
    // "column,row", in the order of the grid's keys.
    for (position, name) in zip(["0,0", "1,0", "2,0", "0,1", "1,1", "2,1"], appNames) {
        actions[position] = openApp("/Applications/\(name).app", image: "\(name).png")
    }
    actions["3,0"] = entry("profile.rotate", image: "knob.png")
    actions["4,1"] = entry("page.change", image: "knob.png")
    try folders.addProfile(
        "A", name: "Scenes 1", actions: actions,
        images: appNames.map { "\($0).png" } + ["knob.png"]
    )
}

private func addMusicConsole(to folders: Folders) throws {
    let actions: [String: Any] = [
        "0,0": entry("touchbar.nexttrack", image: "next.gif"),
        "1,0": entry("touchbar.mute", image: "mute.gif"),
        "2,0": entry("touchbar.playpause", image: "play.gif"),
        "0,1": entry("system.multimedia", image: "multimedia.gif"),
        "1,1": entry("touchbar.previoustrack", image: "previous.gif"),
        "2,1": entry("system.open", image: "open.gif"),
        "3,1": entry("system.volume", image: "open.gif"),
    ]
    try folders.addProfile(
        "B", name: "Music Console", actions: actions,
        images: ["next.gif", "mute.gif", "play.gif", "multimedia.gif", "previous.gif", "open.gif"]
    )
}

@Test func importsTheGridOfTheSpec() throws {
    try withFolders { folders in
        // Added in the other order, so that the order of the scenes does not come from the folders.
        try addMusicConsole(to: folders)
        try addScenes1(to: folders)
        try folders.addProfile("C", name: "Keyboard", actions: ["0,0": entry("touchbar.mute", image: "a.png")])
        try folders.addProfile(
            "D", name: "Scenes 1", device: "Another",
            actions: ["0,0": entry("touchbar.mute", image: "a.png")]
        )

        let imported = try #require(try folders.importScenes())
        let config = imported.config

        #expect(!imported.isMissingIcons)
        #expect(config.isValid())
        #expect(config.scenes.map(\.name) == ["Scenes 1", "Music Console"])
        #expect(config.scenes.map(\.pages.count) == [1, 1])
        #expect(config.currentScene == 0)
        #expect(config.brightness == DeckConfig.blank().brightness)

        let apps = config.scenes[0].pages[0].keys
        #expect(apps.map(\.action) == appNames.map { .openApp(path: "/Applications/\($0).app") })
        #expect(try apps.map { try folders.icon(of: $0) } == appNames.map { "\($0).png" })

        let music = config.scenes[1].pages[0].keys
        #expect(music.map(\.action) == [
            .media(.next), .media(.mute), .media(.playPause),
            .none, .media(.previous), .none,
        ])
        #expect(try music.map { try folders.icon(of: $0) } == [
            "next.gif", "mute.gif", "play.gif",
            nil, "previous.gif", nil,
        ])

        #expect(folders.copiedIcons.count == 10)
        let saved = try folders.store.load()
        #expect(saved == .missing)
    }
}

@Test func noProfilesFolderGivesNil() throws {
    try withFolders { folders in
        let config = try folders.run()
        #expect(config == nil)
    }
}

@Test func profilesFolderWithoutProfilesGivesNil() throws {
    try withFolders { folders in
        try FileManager.default.createDirectory(at: folders.profiles, withIntermediateDirectories: true)
        try Data().write(to: folders.profiles.appending(path: "notes.txt"))

        let config = try folders.run()

        #expect(config == nil)
    }
}

@Test func profilesWithoutEitherSceneFailTheImport() throws {
    try withFolders { folders in
        let actions = ["0,0": entry("touchbar.mute", image: "a.png")]
        try folders.addProfile("A", name: "Keyboard", actions: actions, images: ["a.png"])
        try folders.addProfile("B", name: "Scenes 1", device: "Another", actions: actions, images: ["a.png"])

        #expect(throws: StreamDockImport.NoScenes.self) { try folders.run() }
        #expect(folders.copiedIcons.isEmpty)
    }
}

@Test(arguments: ["Scenes 1", "Music Console"])
func oneSceneIsEnough(name: String) throws {
    try withFolders { folders in
        try folders.addProfile("A", name: name, actions: ["0,0": entry("touchbar.mute", image: "a.png")])

        let config = try #require(try folders.run())

        #expect(config.scenes.map(\.name) == [name])
        #expect(config.currentScene == 0)
    }
}

@Test(arguments: ["A", "B"])
func mostRecentlyChangedOfARepeatedNameWins(newest: String) throws {
    try withFolders { folders in
        for id in ["A", "B"] {
            let folder = try folders.addProfile(
                id, name: "Scenes 1",
                actions: ["0,0": openApp("/Applications/\(id).app", image: "a.png")],
                images: ["a.png"]
            )
            let changed = Date(timeIntervalSince1970: id == newest ? 2_000 : 1_000)
            try FileManager.default.setAttributes(
                [.modificationDate: changed], ofItemAtPath: folder.appending(path: "manifest.json").path
            )
        }

        let config = try #require(try folders.run())

        #expect(config.scenes.count == 1)
        #expect(config.page.keys[0].action == .openApp(path: "/Applications/\(newest).app"))
        #expect(folders.copiedIcons.count == 1)
    }
}

/// `openApp` with other `Settings`.
private func openApp(settings: Any) -> [String: Any] {
    entry("system.openApps", image: "a.png", settings: settings)
}

private let application = ["path": "/Applications/A.app"]

private let brokenActions: [String: @Sendable () -> Any] = [
    "not an object": { "text" },
    "null": { NSNull() },
    "no UUID": { ["State": 0, "States": [["Image": "a.png"]]] },
    "UUID a number": { ["UUID": 5] },
    "no Settings": {
        ["UUID": "com.hotspot.streamdock.system.openApps", "State": 0, "States": [["Image": "a.png"]]]
    },
    "Settings a list": { openApp(settings: [1]) },
    "no appId": { openApp(settings: ["applications": [application]]) },
    "appId a string": { openApp(settings: ["appId": "0", "applications": [application]]) },
    "appId past the end": { openApp(settings: ["appId": 1, "applications": [application]]) },
    "appId negative": { openApp(settings: ["appId": -1, "applications": [application]]) },
    "no applications": { openApp(settings: ["appId": 0]) },
    "applications an object": { openApp(settings: ["appId": 0, "applications": application]) },
    "application a string": { openApp(settings: ["appId": 0, "applications": ["A"]]) },
    "no path": { openApp(settings: ["appId": 0, "applications": [["name": "A"]]]) },
    "path a number": { openApp(settings: ["appId": 0, "applications": [["path": 5]]]) },
]

@Test(arguments: brokenActions.keys.sorted())
func unexpectedShapeBlanksOnlyThatKey(shape: String) throws {
    let makeAction = try #require(brokenActions[shape])
    try withFolders { folders in
        try folders.addProfile(
            "A", name: "Scenes 1",
            actions: ["0,0": makeAction(), "1,0": entry("touchbar.mute", image: "a.png")],
            images: ["a.png"]
        )

        let config = try #require(try folders.run())

        #expect(config.page.keys[0] == KeyConfig())
        #expect(config.page.keys[1].action == .media(.mute))
        #expect(folders.copiedIcons.count == 1)
    }
}

/// What to put over the `State` and `States` of a good entry. Nil removes the field.
private let missingIcons: [String: @Sendable () -> [String: Any?]] = [
    "no State": { ["State": nil] },
    "State a string": { ["State": "0"] },
    "State past the end": { ["State": 1] },
    "State negative": { ["State": -1] },
    "no States": { ["States": nil] },
    "States empty": { ["States": [Any]()] },
    "States an object": { ["States": ["Image": "a.png"]] },
    "state a string": { ["States": ["a.png"]] },
    "no Image": { ["States": [["Title": "A"]]] },
    "Image a number": { ["States": [["Image": 5]]] },
    "Image empty": { ["States": [["Image": ""]]] },
    "Image a folder": { ["States": [["Image": ".."]]] },
    "Image built in": { ["States": [["Image": "Images/btn_launch"]]] },
    "Image not in the profile": { ["States": [["Image": "b.png"]]] },
]

@Test(arguments: missingIcons.keys.sorted())
func keyWithoutAUsableImageKeepsItsAction(problem: String) throws {
    let makeChanges = try #require(missingIcons[problem])
    try withFolders { folders in
        var action = entry("touchbar.mute", image: "a.png")
        for (field, value) in makeChanges() {
            action[field] = value
        }
        try folders.addProfile("A", name: "Scenes 1", actions: ["0,0": action], images: ["a.png"])

        let imported = try #require(try folders.importScenes())

        // Nothing was there to copy.
        #expect(!imported.isMissingIcons)
        #expect(imported.config.page.keys[0] == KeyConfig(action: .media(.mute)))
        #expect(folders.copiedIcons.isEmpty)
    }
}

@Test func iconIsThatOfTheCurrentState() throws {
    try withFolders { folders in
        var action = entry("touchbar.mute", image: "off.png")
        action["States"] = [["Image": "off.png"], ["Image": "on.png"]]
        action["State"] = 1
        try folders.addProfile("A", name: "Scenes 1", actions: ["0,0": action], images: ["off.png", "on.png"])

        let config = try #require(try folders.run())

        #expect(try folders.icon(of: config.page.keys[0]) == "on.png")
    }
}

@Test func imageOutsideTheImagesFolderIsNotCopied() throws {
    try withFolders { folders in
        let folder = try folders.addProfile(
            "A", name: "Scenes 1", actions: ["0,0": entry("touchbar.mute", image: "../secret.png")]
        )
        try Data("secret".utf8).write(to: folder.appending(path: "secret.png"))

        let config = try #require(try folders.run())

        #expect(config.page.keys[0] == KeyConfig(action: .media(.mute)))
        #expect(folders.copiedIcons.isEmpty)
    }
}

@Test func failedIconCopyKeepsTheKey() throws {
    try withFolders { folders in
        try addScenes1(to: folders)
        // A file where the icons folder should be makes every copy fail.
        try FileManager.default.createDirectory(at: folders.data, withIntermediateDirectories: true)
        try Data().write(to: folders.data.appending(path: "icons"))

        let imported = try #require(try folders.importScenes())

        #expect(imported.isMissingIcons)
        #expect(imported.config.page.keys
            == appNames.map { KeyConfig(action: .openApp(path: "/Applications/\($0).app")) })
    }
}

private let damagedManifests: [String: String?] = [
    "invalid JSON": "{ \"Name\": \"Scenes 1\",",
    "a list": "[]",
    "no Actions": "{ \"Name\": \"Scenes 1\", \"DeviceUUID\": \"K1ProUS\" }",
    "no file": nil,
]

@Test(arguments: damagedManifests.keys.sorted())
func damagedManifestDoesNotStopTheOtherScene(damage: String) throws {
    let text = try #require(damagedManifests[damage])
    try withFolders { folders in
        try addMusicConsole(to: folders)
        let folder = folders.profiles.appending(path: "A.sdProfile")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let text {
            try Data(text.utf8).write(to: folder.appending(path: "manifest.json"))
        }

        let config = try #require(try folders.run())

        #expect(config.scenes.map(\.name) == ["Music Console"])
    }
}

@Test(arguments: damagedManifests.keys.sorted())
func onlyADamagedManifestFailsTheImport(damage: String) throws {
    let text = try #require(damagedManifests[damage])
    try withFolders { folders in
        let folder = folders.profiles.appending(path: "A.sdProfile")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let text {
            try Data(text.utf8).write(to: folder.appending(path: "manifest.json"))
        }

        #expect(throws: StreamDockImport.NoScenes.self) { try folders.run() }
    }
}

/// Every file and folder under `folder`, with its contents and time of last change.
private func snapshot(of folder: URL) throws -> [String: String] {
    var result: [String: String] = [:]
    for path in try FileManager.default.subpathsOfDirectory(atPath: folder.path) {
        let item = folder.appending(path: path)
        let changed = try FileManager.default.attributesOfItem(atPath: item.path)[.modificationDate] as? Date
        let contents = (try? Data(contentsOf: item))?.base64EncodedString() ?? "folder"
        result[path] = "\(contents) \(changed?.timeIntervalSince1970 ?? 0)"
    }
    return result
}

@Test func streamDockFilesStayAsTheyWere() throws {
    try withFolders { folders in
        try addScenes1(to: folders)
        try addMusicConsole(to: folders)
        let before = try snapshot(of: folders.profiles)

        _ = try folders.run()

        #expect(try snapshot(of: folders.profiles) == before)
    }
}
