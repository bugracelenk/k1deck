import K1DeckCore
import SwiftUI

/// The panel's content, scrolling where the screen is too low for it. The glass behind it is the window's.
struct PanelRoot: View {
    let model: PanelModel
    let onHeight: (CGFloat) -> Void

    @Environment(\.accessibilityReduceTransparency) private var reducesTransparency

    var body: some View {
        ScrollView {
            PanelContent(model: model)
                .onGeometryChange(for: CGFloat.self, of: \.size.height, action: onHeight)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: PanelStyle.width)
        .background {
            if reducesTransparency {
                Color(nsColor: .windowBackgroundColor)
            }
        }
        .clipShape(.rect(cornerRadius: PanelStyle.cornerRadius, style: .continuous))
        // Also when a knob turns.
        .onChange(of: model.controller.config.page.id) { model.visiblePageChanged() }
    }
}

struct PanelContent: View {
    let model: PanelModel

    var body: some View {
        VStack(spacing: PanelStyle.spacing) {
            SceneCard(model: model)
            MessageCards(model: model)
            KeysCard(model: model)
            if model.selectedKey != nil {
                KeyEditorCard(model: model)
            }
            BrightnessCard(controller: model.controller)
            Footer(model: model)
        }
        .padding(14)
    }
}

// MARK: - Scene and status

private struct SceneCard: View {
    let model: PanelModel

    @FocusState private var isNameFocused: Bool

    private var config: DeckConfig { model.controller.config }
    private var scene: DeckScene { config.scenes[config.currentScene] }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                if model.isRenaming {
                    nameField
                } else {
                    sceneMenu
                }
                Spacer()
                Button(action: model.addScene) { Image(systemName: "plus") }
                    .accessibilityLabel("Add scene")
                    .help("Add scene")
                Button(action: model.beginRename) { Image(systemName: "pencil") }
                    .accessibilityLabel("Rename scene")
                    .help("Rename scene")
                Button(action: model.askDeleteScene) { Image(systemName: "trash") }
                    .accessibilityLabel("Delete scene")
                    .help("Delete scene")
                    .disabled(config.scenes.count == 1)
            }
            .buttonStyle(AccentButtonStyle())

            if case .deleteScene = model.confirmation {
                ConfirmationRow(
                    question: "Delete this scene?", answer: "Delete",
                    confirm: model.confirm, cancel: model.cancelConfirmation)
            }

            HStack(spacing: 6) {
                Circle()
                    .fill(model.controller.status == .connected ? Color.green : Color.secondary)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Text(status)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .card()
    }

    private var status: String {
        switch model.controller.status {
        case .connected: "K1 Pro connected"
        case .notConnected, .streamDockRunning, .needsInputMonitoring: "Not connected"
        case .failed(let message): message
        }
    }

    private var sceneMenu: some View {
        Menu {
            ForEach(config.scenes, id: \.id) { other in
                Toggle(other.name, isOn: Binding(
                    get: { other.id == scene.id }, set: { _ in model.selectScene(other.id) }))
            }
        } label: {
            HStack(spacing: 4) {
                Text(scene.name).font(.title3.bold()).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(.secondary)
            }
            .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel("Scene, \(scene.name)")
    }

    private var nameField: some View {
        TextField("Scene name", text: Binding(get: { model.renameText }, set: { model.renameText = $0 }))
            .textFieldStyle(.roundedBorder)
            .focused($isNameFocused)
            .onSubmit(model.commitRename)
            .onAppear { isNameFocused = true }
            .accessibilityLabel("Scene name")
    }
}

// MARK: - Things to tell the user

private struct MessageCards: View {
    let model: PanelModel

    private var controller: DeckController { model.controller }

    var body: some View {
        if let notice = controller.notice {
            HStack(alignment: .top) {
                message(notice)
                Spacer()
                Button { controller.notice = nil } label: { Image(systemName: "xmark") }
                    .buttonStyle(AccentButtonStyle())
                    .accessibilityLabel("Dismiss message")
            }
            .card()
        }
        if controller.status == .streamDockRunning {
            VStack(alignment: .leading, spacing: 6) {
                message("StreamDock is using the keyboard.")
                Button("Quit StreamDock", action: model.quitStreamDock)
                    .buttonStyle(AccentButtonStyle())
                    .accessibilityLabel("Quit StreamDock")
                if model.streamDockDidNotQuit {
                    Text("StreamDock did not quit. Please quit it yourself.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .card()
        }
        if controller.status != .connected,
           !model.inputMonitoringGranted || controller.status == .needsInputMonitoring {
            permission(
                "Allow Input Monitoring so K1Deck can use the keyboard's keys.",
                label: "Open Input Monitoring settings", open: model.openInputMonitoringSettings)
        }
        if controller.needsAccessibility {
            permission(
                "Allow Accessibility so K1Deck can send media keys and hotkeys.",
                label: "Open Accessibility settings", open: model.openAccessibilitySettings)
        }
    }

    private func message(_ text: String) -> some View {
        Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
    }

    private func permission(_ text: String, label: String, open: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            message(text)
            Button("Open Settings", action: open)
                .buttonStyle(AccentButtonStyle())
                .accessibilityLabel(label)
        }
        .card()
    }
}

// MARK: - Keys and pages

private struct KeysCard: View {
    let model: PanelModel

    private var scene: DeckScene { model.controller.config.scenes[model.controller.config.currentScene] }

    var body: some View {
        VStack(spacing: 10) {
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                // As the keys are laid out on the keyboard.
                ForEach(0..<2, id: \.self) { row in
                    GridRow {
                        ForEach(0..<3, id: \.self) { column in
                            KeyTile(model: model, index: row * 3 + column)
                        }
                    }
                }
            }

            HStack(spacing: 10) {
                Text("Page").font(.callout.bold())
                Button { model.turnPage(by: -1) } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel("Previous page")
                    .disabled(scene.pages.count == 1)
                Text("\(scene.currentPage + 1) of \(scene.pages.count)")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                Button { model.turnPage(by: 1) } label: { Image(systemName: "chevron.right") }
                    .accessibilityLabel("Next page")
                    .disabled(scene.pages.count == 1)
                Spacer()
                Button(action: model.addPage) { Image(systemName: "plus") }
                    .accessibilityLabel("Add page")
                    .help("Add page")
                Button(action: model.askRemovePage) { Image(systemName: "minus") }
                    .accessibilityLabel("Remove page")
                    .help("Remove page")
                    .disabled(scene.pages.count == 1)
            }
            .buttonStyle(AccentButtonStyle())

            if case .removePage = model.confirmation {
                ConfirmationRow(
                    question: "Remove this page?", answer: "Remove",
                    confirm: model.confirm, cancel: model.cancelConfirmation)
            }
        }
        .card()
    }
}

private struct KeyTile: View {
    let model: PanelModel
    let index: Int

    var body: some View {
        let key = model.controller.config.page.keys[index]
        let isSelected = model.selectedKey == index
        let isMissing = model.controller.isAppMissing(key)
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        Button { model.select(index) } label: {
            VStack(spacing: 5) {
                KeyPicture(icons: model.icons, source: model.iconSource(for: key), side: 60)
                Text(key.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(8)
            .frame(maxWidth: .infinity)
            .background(shape.fill(.primary.opacity(isSelected ? 0.12 : 0.05)))
            .overlay(shape.strokeBorder(
                isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.1)),
                lineWidth: isSelected ? 2.5 : 1))
            .overlay(alignment: .topTrailing) {
                if isMissing {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .symbolRenderingMode(.multicolor)
                        .padding(5)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tileLabel(index: index, name: key.title, isMissing: isMissing, isSelected: isSelected))
    }
}

/// A key as it looks on the keyboard. A blank one is a dark square.
struct KeyPicture: View {
    let icons: IconCache
    let source: IconSource
    let side: CGFloat

    var body: some View {
        ZStack {
            Color.black.opacity(source == .blank ? 0.25 : 1)
            if let image = icons.image(for: source) {
                Image(decorative: image, scale: 1).resizable().interpolation(.high)
            }
        }
        .frame(width: side, height: side)
        .clipShape(.rect(cornerRadius: side / 6, style: .continuous))
        .task(id: source) { await icons.load(source) }
        .accessibilityHidden(true)
    }
}

// MARK: - Brightness and footer

private struct BrightnessCard: View {
    let controller: DeckController

    var body: some View {
        HStack(spacing: 10) {
            Text("Brightness").font(.callout.bold())
            Slider(
                value: Binding(
                    get: { Double(controller.config.brightness) },
                    set: { controller.setBrightness(Int($0.rounded())) }),
                in: 0...100)
                .accessibilityLabel("Brightness")
                .accessibilityValue("\(controller.config.brightness)%")
            Text("\(controller.config.brightness)%")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 40, alignment: .trailing)
        }
        .card()
    }
}

private struct Footer: View {
    let model: PanelModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack {
                Toggle("Start at login", isOn: Binding(
                    get: { model.loginStatus != .off }, set: { model.setStartsAtLogin($0) }))
                    .toggleStyle(.checkbox)
                    .accessibilityLabel("Start at login")
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
                    .buttonStyle(AccentButtonStyle())
                    .accessibilityLabel("Quit K1Deck")
            }
            if model.loginStatus == .requiresApproval {
                HStack {
                    Text("Waiting for your approval in Login Items.")
                    Spacer()
                    Button("Open Login Items", action: model.openLoginItems)
                        .buttonStyle(AccentButtonStyle())
                        .accessibilityLabel("Open Login Items settings")
                }
            }
            if let error = model.loginError {
                Text(error).fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
    }
}
