import Foundation

/// Makes a config from two scenes of the StreamDock app. StreamDock's files are only read.
public enum StreamDockImport {
    /// In the order of the config's scenes.
    private static let sceneNames = ["Scenes 1", "Music Console"]

    /// What an import made.
    public struct Imported: Equatable, Sendable {
        public var config: DeckConfig
        /// Keys lack icons that they have in StreamDock, as those could not be copied.
        public var isMissingIcons: Bool

        public init(config: DeckConfig, isMissingIcons: Bool = false) {
            self.config = config
            self.isMissingIcons = isMissingIcons
        }
    }

    /// StreamDock has profiles, but neither scene could be read from them.
    public struct NoScenes: Error {}

    /// A K1 Pro scene as StreamDock stores it, in a `.sdProfile` folder.
    private struct Profile {
        let folder: URL
        let name: String
        /// The keys and knobs, by "column,row". Their form differs from action to action.
        let actions: [String: Any]
        /// When the manifest was last changed.
        let changed: Date
    }

    /// Copies the scenes' icons into `store` but does not save the config. Nil if StreamDock has no profiles,
    /// and throws `NoScenes` if it has some but neither scene can be made from them.
    public static func run(profiles: URL, store: ConfigStore) throws -> Imported? {
        let folders = try profileFolders(in: profiles)
        guard !folders.isEmpty else { return nil }
        let found = k1Profiles(in: folders)
        var isMissingIcons = false
        let scenes = sceneNames.compactMap { name -> DeckScene? in
            let namesakes = found.filter { $0.name == name }
            guard let profile = namesakes.max(by: { $0.changed < $1.changed }) else { return nil }
            let keys = (0..<Page.keyCount).map { key($0, of: profile, store: store, iconFailed: &isMissingIcons) }
            return DeckScene(name: name, pages: [Page(keys: keys)])
        }
        guard !scenes.isEmpty else { throw NoScenes() }
        return Imported(config: DeckConfig(scenes: scenes, currentScene: 0), isMissingIcons: isMissingIcons)
    }

    /// The profiles in `directory`, for any device.
    private static func profileFolders(in directory: URL) throws -> [URL] {
        do {
            return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "sdProfile" }
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
    }

    /// The K1 Pro profiles among `folders`. Those with an unreadable or damaged manifest are left out.
    private static func k1Profiles(in folders: [URL]) -> [Profile] {
        folders.compactMap { folder in
            let file = folder.appending(path: "manifest.json")
            guard let data = try? Data(contentsOf: file),
                  let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  manifest["DeviceUUID"] as? String == "K1ProUS",
                  let name = manifest["Name"] as? String,
                  let actions = manifest["Actions"] as? [String: Any] else { return nil }
            let changed = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            return Profile(folder: folder, name: name, actions: actions, changed: changed ?? .distantPast)
        }
    }

    /// The key at `index` of `Page.keys`. Blank if K1Deck cannot do what it does in StreamDock.
    private static func key(
        _ index: Int, of profile: Profile, store: ConfigStore, iconFailed: inout Bool
    ) -> KeyConfig {
        // 2 rows of 3. StreamDock's other positions are the knobs.
        guard let entry = profile.actions["\(index % 3),\(index / 3)"] as? [String: Any],
              let action = action(of: entry) else { return KeyConfig() }
        var icon: String?
        if let file = image(of: entry, in: profile.folder) {
            do {
                icon = try store.addIcon(from: file)
            } catch {
                iconFailed = true
            }
        }
        return KeyConfig(action: action, iconFile: icon)
    }

    /// Nil if the action is not one that is imported, or lacks what it needs.
    private static func action(of entry: [String: Any]) -> KeyAction? {
        switch entry["UUID"] as? String {
        case "com.hotspot.streamdock.system.openApps": appPath(of: entry).map { .openApp(path: $0) }
        case "com.hotspot.streamdock.touchbar.nexttrack": .media(.next)
        case "com.hotspot.streamdock.touchbar.previoustrack": .media(.previous)
        case "com.hotspot.streamdock.touchbar.mute": .media(.mute)
        case "com.hotspot.streamdock.touchbar.playpause": .media(.playPause)
        default: nil
        }
    }

    /// `Settings.applications[Settings.appId].path` of an `openApps` entry.
    private static func appPath(of entry: [String: Any]) -> String? {
        guard let settings = entry["Settings"] as? [String: Any],
              let applications = settings["applications"] as? [Any],
              let appId = settings["appId"] as? Int,
              applications.indices.contains(appId),
              let application = applications[appId] as? [String: Any] else { return nil }
        return application["path"] as? String
    }

    /// The file of `States[State].Image`. Nil if that is not a file in the profile's `Images/`.
    private static func image(of entry: [String: Any], in folder: URL) -> URL? {
        guard let states = entry["States"] as? [Any],
              let state = entry["State"] as? Int,
              states.indices.contains(state),
              let name = (states[state] as? [String: Any])?["Image"] as? String,
              // A plain name cannot point outside `Images/`. Built-in images are paths.
              !name.contains("/") else { return nil }
        let file = folder.appending(path: "Images").appending(path: name)
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory)
        return exists && !isDirectory.boolValue ? file : nil
    }
}
