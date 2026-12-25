import K1DeckCore

/// The config that the app starts with, and what to tell the user about it.
struct Startup: Equatable {
    var config: DeckConfig
    var notice: String?

    /// Throws only if the config file is there but cannot be read. Nothing may then be saved over it.
    static func load(from store: ConfigStore, importScenes: () throws -> DeckConfig?) throws -> Startup {
        switch try store.load() {
        case .loaded(let config):
            return Startup(config: config, notice: nil)
        case .recovered(let backup):
            let notice = "Your settings file was damaged. A copy was kept as \(backup.lastPathComponent)."
            return Startup(config: .blank(), notice: notice)
        case .missing:
            // Not saved when there is nothing to import, so that a later launch looks again.
            guard let imported = (try? importScenes()) ?? nil else { return Startup(config: .blank(), notice: nil) }
            do {
                try store.save(imported)
            } catch {
                return Startup(config: imported, notice: "K1Deck could not save your settings.")
            }
            return Startup(config: imported, notice: nil)
        }
    }
}
