import AppKit
import W820NBKit

@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private static let autoRestoreKey = "restoreAllButtonModesOnConnect"
    private static let refreshInterval: TimeInterval = 300

    private let link = W820NBBluetoothLink()
    private lazy var headset = W820NBHeadset(transport: link)
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private var status: HeadsetStatus?
    private var lastError: String?
    private var isMenuOpen = false
    private var needsRender = false
    private var commandPort: MessagePort?

    private var restoreAllOnConnect: Bool {
        get { UserDefaults.standard.bool(forKey: Self.autoRestoreKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.autoRestoreKey) }
    }

    func start() {
        // Fixed size and no scaling, the menu bar height differs per screen and a scaled icon looks blurry
        statusItem.button?.image = NSImage(systemSymbolName: "headphones", accessibilityDescription: "W820NB")?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .regular))
        statusItem.button?.imageScaling = .scaleNone
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu

        link.onStateChange = { [weak self] state in self?.linkStateChanged(state) }
        headset.onNoiseStateChange = { [weak self] noise in
            self?.status?.noise = noise
            self?.setNeedsRender()
        }
        Timer.scheduledTimer(withTimeInterval: Self.refreshInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        commandPort = CLI.serve(link: link, headset: headset) { [weak self] in self?.refresh() }
        link.start()
        render()
    }

    private func linkStateChanged(_ state: W820NBBluetoothLink.State) {
        if state == .ready {
            perform { headset in
                guard self.restoreAllOnConnect, try await headset.features().modeButton,
                      try await headset.buttonModes() != .all else { return }
                try await headset.setButtonModes(.all)
            }
        } else {
            status = nil
            setNeedsRender()
        }
    }

    private func refresh() {
        if link.state == .ready { perform() }
    }

    /// Runs an operation, then re-reads the whole status so the menu shows what the headset reports
    private func perform(_ operation: @escaping (W820NBHeadset) async throws -> Void = { _ in }) {
        Task {
            do {
                try await operation(headset)
                status = try await headset.status()
                lastError = nil
            } catch {
                lastError = "Headset did not respond"
            }
            setNeedsRender()
        }
    }

    // MARK: Menu

    // Rebuilding an open NSMenu resizes it badly, so changes wait until it closes
    func menuWillOpen(_ menu: NSMenu) {
        isMenuOpen = true
    }

    func menuDidClose(_ menu: NSMenu) {
        isMenuOpen = false
        if needsRender { render() }
        refresh()
    }

    private func setNeedsRender() {
        if isMenuOpen { needsRender = true } else { render() }
    }

    private func render() {
        needsRender = false
        statusItem.button?.appearsDisabled = status == nil
        menu.removeAllItems()
        menu.addItem(disabledItem(headerText))
        if let name = status?.name { menu.addItem(disabledItem("Name: \(name)")) }
        if let lastError { menu.addItem(disabledItem(lastError)) }

        if let status {
            let features = status.features
            menu.addItem(.separator())
            addNoiseItems(status)
            menu.addItem(submenuItem("Mode Button", enabled: features.modeButton, items: buttonModeItems(status)))
            menu.addItem(submenuItem("Equalizer", enabled: features.eq, items: EQPreset.allCases.map { preset in
                item(preset.title, checked: status.eqPreset == preset) { try await $0.setEQPreset(preset) }
            }))
            let enableGameMode = status.gameMode != true
            let gameMode = item("Game Mode", checked: !enableGameMode) { try await $0.setGameMode(enableGameMode) }
            gameMode.isEnabled = features.gameMode
            menu.addItem(gameMode)
            menu.addItem(submenuItem("Voice Prompt Volume", enabled: features.promptVolume, items: PromptVolume.range.map { volume in
                item("\(volume)", checked: status.promptVolume == volume) { try await $0.setPromptVolume(volume) }
            }))
            menu.addItem(submenuItem("Auto Shutdown", enabled: !features.shutdownTimerPresets.isEmpty,
                                     items: shutdownTimerItems(status)))
        }

        menu.addItem(.separator())
        // macOS gives Quit an icon, so the items next to it need one to stay aligned
        if let status {
            let rename = actionItem("Rename…") { [weak self] in self?.showRenameDialog(status) }
            rename.image = NSImage(systemSymbolName: "pencil", accessibilityDescription: nil)
            rename.isEnabled = status.features.maxNameLength != nil
            menu.addItem(rename)
        }
        let reconnect = actionItem("Reconnect") { [weak self] in self?.link.reconnect() }
        reconnect.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
        menu.addItem(reconnect)
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private var headerText: String {
        let model = link.model?.name ?? "W820NB"
        switch link.state {
        case .ready:
            guard let status else { return "\(model) — reading…" }
            return status.batteryPercent.map { "\(model) — \($0)%" } ?? model
        case .searching: return "Looking for headphones…"
        case .connecting: return "Connecting…"
        case .bluetoothOff: return "Bluetooth is off"
        case .unauthorized: return "Bluetooth access denied"
        case .disconnected: return "Headphones not connected"
        }
    }

    private func addNoiseItems(_ status: HeadsetStatus) {
        for mode in NoiseMode.allCases {
            let entry = item(mode.title, checked: status.noise?.mode == mode) { try await $0.setNoiseMode(mode) }
            entry.isEnabled = status.features.noiseModes.contains(mode)
            menu.addItem(entry)
        }
        menu.addItem(submenuItem("Ambient Level", enabled: status.features.ambientLevel, items: NoiseState.ambientLevels.map { level in
            let title = level > 0 ? "+\(level)" : "\(level)"
            return item(title, checked: status.noise?.ambientLevel == level) { try await $0.setAmbientLevel(level) }
        }))
        menu.addItem(.separator())
    }

    private func buttonModeItems(_ status: HeadsetStatus) -> [NSMenuItem] {
        guard let current = status.buttonModes else { return [] }
        var items = NoiseMode.allCases.map { mode in
            let toggled = current.symmetricDifference(ButtonModes(mode))
            let entry = item(mode.title, checked: current.contains(ButtonModes(mode))) {
                try await $0.setButtonModes(toggled)
            }
            entry.isEnabled = toggled.isValid
            return entry
        }
        items.append(.separator())
        items.append(item("Enable All Three", checked: false) { try await $0.setButtonModes(.all) })
        items.append(actionItem("Restore All Three on Connect", checked: restoreAllOnConnect) { [weak self] in
            guard let self else { return }
            restoreAllOnConnect.toggle()
            if restoreAllOnConnect { perform { try await $0.setButtonModes(.all) } } else { setNeedsRender() }
        })
        return items
    }

    private func shutdownTimerItems(_ status: HeadsetStatus) -> [NSMenuItem] {
        ([0] + status.features.shutdownTimerPresets).map { minutes in
            item(Self.durationTitle(minutes), checked: status.shutdownTimer == minutes) {
                try await $0.setShutdownTimer(minutes: minutes)
            }
        }
    }

    private static func durationTitle(_ minutes: Int) -> String {
        switch minutes {
        case 0: "Off"
        case 60: "1 hour"
        case let m where m % 60 == 0: "\(m / 60) hours"
        default: "\(minutes) minutes"
        }
    }

    private func showRenameDialog(_ status: HeadsetStatus) {
        guard let maxLength = status.features.maxNameLength else { return }
        let field = NSTextField(string: status.name ?? "")
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        field.formatter = MaxLengthFormatter(maxBytes: maxLength)
        let alert = NSAlert()
        alert.messageText = "Rename Headphones"
        alert.informativeText = "Up to \(maxLength) characters. The headphones restart to apply the new name."
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name != status.name else { return }
        // No status read afterwards, the headphones restart and reconnect on their own
        Task {
            do {
                try await headset.rename(name, maxLength: maxLength)
            } catch {
                lastError = "Rename failed"
                setNeedsRender()
            }
        }
    }

    // MARK: Item builders

    private func item(_ title: String, checked: Bool, _ operation: @escaping (W820NBHeadset) async throws -> Void) -> NSMenuItem {
        actionItem(title, checked: checked) { [weak self] in self?.perform(operation) }
    }

    private func actionItem(_ title: String, checked: Bool = false, _ action: @escaping () -> Void) -> NSMenuItem {
        let item = ClosureMenuItem(title: title, action: action)
        item.state = checked ? .on : .off
        return item
    }

    private func disabledItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func submenuItem(_ title: String, enabled: Bool = true, items: [NSMenuItem]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = enabled
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        items.forEach(submenu.addItem)
        item.submenu = submenu
        return item
    }
}

private final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, action handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(invoke), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func invoke() { handler() }
}

/// Limits typing to the headset's name length, counted in UTF-8 bytes like the headset does
private final class MaxLengthFormatter: Formatter {
    private let maxBytes: Int

    init(maxBytes: Int) {
        self.maxBytes = maxBytes
        super.init()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func string(for obj: Any?) -> String? { obj as? String }

    override func getObjectValue(_ obj: AutoreleasingUnsafeMutablePointer<AnyObject?>?, for string: String,
                                 errorDescription error: AutoreleasingUnsafeMutablePointer<NSString?>?) -> Bool {
        obj?.pointee = string as NSString
        return true
    }

    override func isPartialStringValid(_ partial: String, newEditingString: AutoreleasingUnsafeMutablePointer<NSString?>?,
                                       errorDescription error: AutoreleasingUnsafeMutablePointer<NSString?>?) -> Bool {
        partial.utf8.count <= maxBytes
    }
}
