import Foundation

struct InstalledApp: Hashable, Sendable {
    let name: String
    let path: String
}

/// The apps that the key editor offers.
enum InstalledApps {
    static var standardFolders: [URL] {
        [
            URL(filePath: "/Applications", directoryHint: .isDirectory),
            URL(filePath: "/System/Applications", directoryHint: .isDirectory),
            URL.homeDirectory.appending(path: "Applications", directoryHint: .isDirectory),
        ]
    }

    /// The apps in `folders` and in their direct subfolders, such as `Utilities`, sorted by name.
    static func list(in folders: [URL]) -> [InstalledApp] {
        var paths: Set<String> = []
        func add(_ folder: URL, depth: Int) {
            let entries = (try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
            // By name: `/Applications/Safari.app` is a link that is flagged as hidden.
            for entry in entries where !entry.lastPathComponent.hasPrefix(".") {
                if entry.pathExtension == "app" {
                    // Without the trailing slash that folders get.
                    paths.insert(entry.path(percentEncoded: false).trimmingSuffix("/"))
                } else if depth > 0, (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                    add(entry, depth: depth - 1)
                }
            }
        }
        for folder in folders {
            add(folder, depth: 1)
        }
        return paths.map { InstalledApp(name: name(atPath: $0), path: $0) }.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.path < $1.path : order == .orderedAscending
        }
    }

    /// The app's name as Finder shows it, without `.app`. Also for an app that is gone.
    static func name(atPath path: String) -> String {
        let name = FileManager.default.displayName(atPath: path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    /// Off the main actor, as it reads many folders.
    @concurrent static func load(from folders: [URL]) async -> [InstalledApp] {
        list(in: folders)
    }
}

private extension String {
    func trimmingSuffix(_ suffix: String) -> String {
        hasSuffix(suffix) ? String(dropLast(suffix.count)) : self
    }
}
