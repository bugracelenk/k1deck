import K1DeckCore
import SwiftUI

/// The editor of the selected key.
struct KeyEditorCard: View {
    let model: PanelModel

    var body: some View {
        if let index = model.selectedKey, let key = model.key {
            VStack(alignment: .leading, spacing: 10) {
                Text("Key \(index + 1)").font(.headline)

                row("Does") {
                    Picker("Action", selection: Binding(
                        get: { model.shownKind }, set: { model.chooseKind($0) })
                    ) {
                        ForEach(ActionKind.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .accessibilityLabel("Action")
                }

                switch model.shownKind {
                case .none: EmptyView()
                case .openApp: row("App") { appMenu(key) }
                case .media: row("Media") { mediaPicker(key) }
                case .website: row("Address") { websiteField }
                case .hotkey: row("Keys") { hotkeyRecorder(key) }
                }

                row("Icon") { iconChooser(key) }
            }
            .card()
        }
    }

    private func row(_ name: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(name)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: 58, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
    }

    private func appMenu(_ key: KeyConfig) -> some View {
        let name = if case .openApp(let path) = key.action { InstalledApps.name(atPath: path) } else {
            "Choose an app"
        }
        return Menu(name) {
            ForEach(model.apps, id: \.self) { app in
                Button(app.name) { model.chooseApp(app.path) }
            }
            Divider()
            Button("Other...", action: model.chooseOtherApp)
        }
        .accessibilityLabel("App, \(name)")
    }

    private func mediaPicker(_ key: KeyConfig) -> some View {
        Picker("Media", selection: Binding(
            get: { if case .media(let command) = key.action { command } else { .playPause } },
            set: { model.chooseMedia($0) })
        ) {
            ForEach(MediaCommand.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .accessibilityLabel("Media command")
    }

    private var websiteField: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("example.com", text: Binding(get: { model.websiteText }, set: { model.editWebsite($0) }))
                .textFieldStyle(.roundedBorder)
                .onSubmit(model.commitWebsite)
                .accessibilityLabel("Web address")
            if model.websiteRefused {
                Text("Enter a web address").font(.caption).foregroundStyle(.red)
            }
        }
    }

    private func hotkeyRecorder(_ key: KeyConfig) -> some View {
        let label = if case .hotkey(let hotkey) = key.action { hotkey.label } else { "None" }
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                if model.recorder.isRecording {
                    Text("Press the keys, or Escape to cancel").foregroundStyle(.secondary)
                    Button("Cancel", action: model.recorder.stop)
                        .accessibilityLabel("Cancel recording")
                } else {
                    Text(label)
                    Button("Record", action: model.startRecording)
                        .accessibilityLabel("Record hotkey")
                }
            }
            .font(.callout)
            .buttonStyle(AccentButtonStyle())
            if model.recorder.needsModifier {
                Text("Add ⌃, ⌥, ⇧ or ⌘").font(.caption).foregroundStyle(.red)
            }
        }
    }

    private func iconChooser(_ key: KeyConfig) -> some View {
        let reset = key.action.kind == .openApp ? "Use app icon" : "Use default icon"
        return HStack(spacing: 12) {
            KeyPicture(icons: model.icons, source: model.iconSource(for: key), side: 36)
            Button("Choose...", action: model.chooseIcon)
                .accessibilityLabel("Choose icon")
            Button(reset, action: model.resetIcon)
                .disabled(!model.canResetIcon)
                .accessibilityLabel(reset)
        }
        .font(.callout)
        .buttonStyle(AccentButtonStyle())
    }
}
