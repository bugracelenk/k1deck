import K1DeckCore

/// The config that the app starts with, and what to tell the user about it.
struct Startup: Equatable {
    var config: DeckConfig
    var notice: String?

    /// Throws only if the config file is there but cannot be read. Nothing may then be saved over it.
    static func load(from store: ConfigStore, importScenes: () throws -> StreamDockImport.Imported?) throws -> Startup {
        switch try store.load() {
        case .loaded(let config):
            return Startup(config: config, notice: nil)
        case .recovered(let backup):
            let notice = "Your settings file was damaged. A copy was kept as \(backup.lastPathComponent)."
            return Startup(config: .blank(), notice: notice)
        case .missing:
            // Not saved when there is nothing to import, so that a later launch looks again.
            let imported: StreamDockImport.Imported
            do {
                guard let found = try importScenes() else { return Startup(config: .blank(), notice: nil) }
                imported = found
            } catch {
                return Startup(config: .blank(), notice: "K1Deck could not import your StreamDock scenes.")
            }
            do {
                try store.save(imported.config)
            } catch {
                return Startup(config: imported.config, notice: "K1Deck could not save your settings.")
            }
            let notice = imported.isMissingIcons ? "Some icons could not be imported from StreamDock." : nil
            return Startup(config: imported.config, notice: notice)
        }
    }
}
