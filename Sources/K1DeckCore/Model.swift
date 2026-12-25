import Foundation

public enum MediaCommand: String, CaseIterable, Codable, Sendable {
    case playPause, next, previous, mute, volumeUp, volumeDown
}

public struct Hotkey: Codable, Equatable, Sendable {
    public var keyCode: UInt16
    public var modifiers: UInt64
    /// How the hotkey is shown to the user.
    public var label: String

    public init(keyCode: UInt16, modifiers: UInt64, label: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.label = label
    }
}

/// What pressing an LCD key does.
public enum KeyAction: Codable, Equatable, Sendable {
    case none
    case openApp(path: String)
    case media(MediaCommand)
    case website(URL)
    case hotkey(Hotkey)
}

public struct KeyConfig: Codable, Equatable, Sendable {
    public var action: KeyAction
    /// A file name in the data folder's `icons/`.
    public var iconFile: String?

    public init(action: KeyAction = .none, iconFile: String? = nil) {
        self.action = action
        self.iconFile = iconFile
    }
}

/// What the 6 LCD keys show at one time.
public struct Page: Codable, Equatable, Sendable {
    public static let keyCount = 6

    public let id: UUID
    /// Always `keyCount` of them, in the order of `DeviceEvent.key`.
    public var keys: [KeyConfig]

    public init(id: UUID = UUID(), keys: [KeyConfig] = Array(repeating: KeyConfig(), count: Page.keyCount)) {
        self.id = id
        self.keys = keys
    }
}

/// A named set of pages.
public struct DeckScene: Codable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var pages: [Page]
    /// Index into `pages`.
    public var currentPage: Int

    public init(id: UUID = UUID(), name: String, pages: [Page] = [Page()], currentPage: Int = 0) {
        self.id = id
        self.name = name
        self.pages = pages
        self.currentPage = currentPage
    }
}

/// Everything the user has set up. The editing methods keep scenes, pages and selection consistent.
public struct DeckConfig: Codable, Equatable, Sendable {
    public var version = 1
    public var scenes: [DeckScene]
    /// Index into `scenes`.
    public var currentScene: Int
    public var brightness = 25

    /// The config of a first launch.
    public static func blank() -> DeckConfig {
        DeckConfig(scenes: [DeckScene(name: "Scene 1")], currentScene: 0)
    }

    /// The current page of the current scene.
    public var page: Page {
        let scene = scenes[currentScene]
        return scene.pages[scene.currentPage]
    }

    /// Moves `step` scenes on, or back when negative, wrapping around.
    public mutating func turnScene(by step: Int) {
        currentScene = Self.wrapped(currentScene, by: step, count: scenes.count)
    }

    /// Like `turnScene(by:)`, for the pages of the current scene.
    public mutating func turnPage(by step: Int) {
        let scene = scenes[currentScene]
        scenes[currentScene].currentPage = Self.wrapped(scene.currentPage, by: step, count: scene.pages.count)
    }

    /// Appends a scene with one blank page and selects it.
    public mutating func addScene() {
        let names = Set(scenes.map(\.name))
        var number = 1
        while names.contains("Scene \(number)") { number += 1 }
        scenes.append(DeckScene(name: "Scene \(number)"))
        currentScene = scenes.count - 1
    }

    /// Keeps the old name if the new one is blank.
    public mutating func renameScene(_ id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = scenes.firstIndex(where: { $0.id == id }) else { return }
        scenes[index].name = name
    }

    /// False if nothing was deleted: there is no such scene, or it is the only one.
    public mutating func deleteScene(_ id: UUID) -> Bool {
        guard scenes.count > 1, let index = scenes.firstIndex(where: { $0.id == id }) else { return false }
        scenes.remove(at: index)
        if index < currentScene || currentScene == scenes.count {
            currentScene -= 1
        }
        return true
    }

    /// Inserts a blank page after the current one and selects it.
    public mutating func addPage() {
        let index = scenes[currentScene].currentPage + 1
        scenes[currentScene].pages.insert(Page(), at: index)
        scenes[currentScene].currentPage = index
    }

    /// Removes the current page. False if it is the scene's only one.
    public mutating func removePage() -> Bool {
        let scene = scenes[currentScene]
        guard scene.pages.count > 1 else { return false }
        scenes[currentScene].pages.remove(at: scene.currentPage)
        scenes[currentScene].currentPage = min(scene.currentPage, scene.pages.count - 2)
        return true
    }

    /// Sets a key (0...5) of the current page. Other indices are ignored.
    public mutating func setKey(_ index: Int, _ key: KeyConfig) {
        guard page.keys.indices.contains(index) else { return }
        scenes[currentScene].pages[scenes[currentScene].currentPage].keys[index] = key
    }

    /// Whether a config read from disk is safe to use.
    public func isValid() -> Bool {
        let pages = scenes.flatMap(\.pages)
        return version == 1
            // An index in range also means there is at least one scene, and one page per scene.
            && scenes.indices.contains(currentScene)
            && scenes.allSatisfy { $0.pages.indices.contains($0.currentPage) }
            && pages.allSatisfy { $0.keys.count == Page.keyCount && $0.keys.allSatisfy(Self.isValid) }
            && (0...100).contains(brightness)
            && Set(scenes.map(\.id)).count == scenes.count
            && Set(pages.map(\.id)).count == pages.count
    }

    private static func isValid(_ key: KeyConfig) -> Bool {
        // A plain name cannot point outside the icons folder.
        if let file = key.iconFile, ["", ".", ".."].contains(file) || file.contains("/") {
            return false
        }
        if case .website(let url) = key.action {
            return ["http", "https"].contains(url.scheme?.lowercased())
        }
        return true
    }

    private static func wrapped(_ index: Int, by step: Int, count: Int) -> Int {
        // Reducing the step first keeps the sum from overflowing.
        (index + step % count + count) % count
    }
}
