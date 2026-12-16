import AppKit
import W820NBPlusKit

@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private static let autoRestoreKey = "restoreAllButtonModesOnConnect"
    private static let refreshInterval: TimeInterval = 300

    private let link = W820NBPlusBluetoothLink()
    private lazy var headset = W820NBPlusHeadset(transport: link)
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private var status: HeadsetStatus?
    private var lastError: String?
    private var isMenuOpen = false
    private var needsRender = false

    private var restoreAllOnConnect: Bool {
        get { UserDefaults.standard.bool(forKey: Self.autoRestoreKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.autoRestoreKey) }
    }

    func start() {
        // Fixed size and no scaling, the menu bar height differs per screen and a scaled icon looks blurry
        statusItem.button?.image = NSImage(systemSymbolName: "headphones", accessibilityDescription: "W820NB Plus")?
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
        link.start()
        render()
    }

    private func linkStateChanged(_ state: W820NBPlusBluetoothLink.State) {
        if state == .ready {
            perform { headset in
                if self.restoreAllOnConnect, try await headset.buttonModes() != .all {
                    try await headset.setButtonModes(.all)
                }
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
    private func perform(_ operation: @escaping (W820NBPlusHeadset) async throws -> Void = { _ in }) {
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
        if let lastError { menu.addItem(disabledItem(lastError)) }

        if let status {
            menu.addItem(.separator())
            addNoiseItems(status)
            menu.addItem(submenuItem("Mode Button", items: buttonModeItems(status)))
            menu.addItem(submenuItem("Equalizer", items: EQPreset.allCases.map { preset in
                item(preset.title, checked: status.eqPreset == preset) { try await $0.setEQPreset(preset) }
            }))
            menu.addItem(item("Game Mode", checked: status.gameMode) { try await $0.setGameMode(!status.gameMode) })
            menu.addItem(submenuItem("Voice Prompt Volume", items: PromptVolume.range.map { volume in
                item("\(volume)", checked: status.promptVolume == volume) { try await $0.setPromptVolume(volume) }
            }))
        }

        menu.addItem(.separator())
        // macOS gives Quit an icon, so Reconnect needs one to stay aligned
        let reconnect = actionItem("Reconnect") { [weak self] in self?.link.reconnect() }
        reconnect.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
        menu.addItem(reconnect)
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private var headerText: String {
        switch link.state {
        case .ready: status.map { "W820NB Plus — \($0.batteryPercent)%" } ?? "W820NB Plus — reading…"
        case .searching: "Looking for W820NB Plus…"
        case .connecting: "Connecting…"
        case .bluetoothOff: "Bluetooth is off"
        case .unauthorized: "Bluetooth access denied"
        case .disconnected: "W820NB Plus not connected"
        }
    }

    private func addNoiseItems(_ status: HeadsetStatus) {
        for mode in NoiseMode.allCases {
            menu.addItem(item(mode.title, checked: status.noise.mode == mode) { try await $0.setNoiseMode(mode) })
        }
        menu.addItem(submenuItem("Ambient Level", items: NoiseState.ambientLevels.map { level in
            let title = level > 0 ? "+\(level)" : "\(level)"
            return item(title, checked: status.noise.ambientLevel == level) { try await $0.setAmbientLevel(level) }
        }))
        menu.addItem(.separator())
    }

    private func buttonModeItems(_ status: HeadsetStatus) -> [NSMenuItem] {
        var items = NoiseMode.allCases.map { mode in
            let toggled = status.buttonModes.symmetricDifference(ButtonModes(mode))
            let entry = item(mode.title, checked: status.buttonModes.contains(ButtonModes(mode))) {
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

    // MARK: Item builders

    private func item(_ title: String, checked: Bool, _ operation: @escaping (W820NBPlusHeadset) async throws -> Void) -> NSMenuItem {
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

    private func submenuItem(_ title: String, items: [NSMenuItem]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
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
