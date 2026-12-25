import Foundation

/// The files in the app's data folder: `config.json` and the key icons in `icons/`.
public struct ConfigStore: Sendable {
    public enum LoadResult: Equatable, Sendable {
        case loaded(DeckConfig)
        case missing
        /// The file held no usable config and now lives at `backup`.
        case recovered(backup: URL)
    }

    public enum SaveError: Error, Equatable {
        /// `DeckConfig.isValid()` is false, so `load()` would move the file aside as damaged.
        case invalidConfig
    }

    private let directory: URL
    private let configFile: URL
    private let iconsDirectory: URL

    public init(directory: URL) {
        self.directory = directory
        configFile = directory.appending(path: "config.json")
        iconsDirectory = directory.appending(path: "icons", directoryHint: .isDirectory)
    }

    /// Throws if the file is there but cannot be read or moved aside, so that it is not taken for absent.
    public func load() throws -> LoadResult {
        let data: Data
        do {
            data = try Data(contentsOf: configFile)
        } catch CocoaError.fileReadNoSuchFile {
            return .missing
        }
        if let config = try? JSONDecoder().decode(DeckConfig.self, from: data), config.isValid() {
            return .loaded(config)
        }
        return .recovered(backup: try moveDamagedFileAside())
    }

    /// Throws `SaveError.invalidConfig` and writes nothing if the config is not valid.
    public func save(_ config: DeckConfig) throws {
        guard config.isValid() else { throw SaveError.invalidConfig }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(config)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: configFile, options: .atomic)
    }

    /// Copies an image into `icons/` and returns the file name for `KeyConfig.iconFile`.
    public func addIcon(from source: URL) throws -> String {
        let suffix = source.pathExtension.isEmpty ? "" : "." + source.pathExtension.lowercased()
        let file = UUID().uuidString + suffix
        try FileManager.default.createDirectory(at: iconsDirectory, withIntermediateDirectories: true)
        // Copying a symbolic link would copy the link, not the image.
        try FileManager.default.copyItem(at: source.resolvingSymlinksInPath(), to: iconURL(file))
        return file
    }

    public func iconURL(_ file: String) -> URL {
        iconsDirectory.appending(path: file)
    }

    /// Renames `config.json` to a name that no earlier backup has.
    private func moveDamagedFileAside() throws -> URL {
        let timestamp = Date.now.formatted(Date.ISO8601FormatStyle(dateSeparator: .omitted, timeSeparator: .omitted))
        var attempt = 1
        while true {
            let number = attempt == 1 ? "" : "-\(attempt)"
            let backup = directory.appending(path: "config.damaged-\(timestamp)\(number).json")
            do {
                // Fails rather than overwrites when `backup` exists.
                try FileManager.default.moveItem(at: configFile, to: backup)
                return backup
            } catch CocoaError.fileWriteFileExists {
                attempt += 1
            }
        }
    }
}
