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
    /// Changes the user made that the headset has not confirmed yet
    private var unconfirmedChanges = 0
    /// Refresh the built items from the current status
    private var updaters: [() -> Void] = []
    private var layout: Layout?

    /// What decides which items exist, anything else is updated in place
    private struct Layout: Equatable {
        var features: Features?
        var hasName: Bool
        var hasError: Bool
    }

    private var currentLayout: Layout {
        Layout(features: status?.features, hasName: status?.name != nil, hasError: lastError != nil)
    }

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
        headset.identify(link)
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
            perform(expect: nil) { headset in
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

    /// Shows `expect` right away, runs the operation, then re-reads the status so the menu shows what the headset reports
    private func perform(expect: ((inout HeadsetStatus) -> Void)? = nil,
                         _ operation: @escaping (W820NBHeadset) async throws -> Void = { _ in }) {
        let before = status
        if let expect, status != nil {
            expect(&status!)
            unconfirmedChanges += 1
            setNeedsRender()
        }
        Task {
            defer { if expect != nil { unconfirmedChanges -= 1 } }
            do {
                try await operation(headset)
            } catch {
                if expect != nil { status = before }
                lastError = "Headset did not respond"
                setNeedsRender()
                return
            }
            do {
                let read = try await headset.status()
                // A read that started before a newer change would show the old value again
                if unconfirmedChanges <= (expect == nil ? 0 : 1) { status = read }
                lastError = nil
            } catch {
                lastError = "Headset did not respond"
            }
            setNeedsRender()
        }
    }

    // MARK: Menu

    func menuWillOpen(_ menu: NSMenu) {
        isMenuOpen = true
    }

    func menuDidClose(_ menu: NSMenu) {
        isMenuOpen = false
        if needsRender { render() }
        refresh()
    }

    // Adding or removing items of an open NSMenu resizes it badly, so that waits until it closes
    private func setNeedsRender() {
        if currentLayout == layout {
            update()
        } else if isMenuOpen {
            needsRender = true
            update()
        } else {
            render()
        }
    }

    private func update() {
        statusItem.button?.appearsDisabled = status == nil
        updaters.forEach { $0() }
    }

    private func render() {
        needsRender = false
        layout = currentLayout
        updaters = []
        menu.removeAllItems()
        menu.addItem(textItem { [unowned self] in headerText })
        if status?.name != nil { menu.addItem(textItem { [unowned self] in "Name: \(status?.name ?? "")" }) }
        if lastError != nil { menu.addItem(textItem { [unowned self] in lastError ?? "" }) }

        if let features = status?.features {
            menu.addItem(.separator())
            addNoiseItems(features)
            menu.addItem(submenuItem("Mode Button", enabled: features.modeButton, items: buttonModeItems()))
            menu.addItem(submenuItem("Equalizer", enabled: features.eq, items: EQPreset.allCases.map { preset in
                item(preset.title, isOn: { $0.eqPreset == preset }, expect: { $0.eqPreset = preset }) {
                    try await $0.setEQPreset(preset)
                }
            }))
            let gameMode = item("Game Mode", isOn: { $0.gameMode == true }, expect: { $0.gameMode?.toggle() }) {
                [unowned self] headset in try await headset.setGameMode(status?.gameMode == true)
            }
            gameMode.isEnabled = features.gameMode
            menu.addItem(gameMode)
            menu.addItem(submenuItem("Voice Prompt Volume", enabled: features.promptVolume, items: PromptVolume.range.map { volume in
                item("\(volume)", isOn: { $0.promptVolume == volume }, expect: { $0.promptVolume = volume }) {
                    try await $0.setPromptVolume(volume)
                }
            }))
            menu.addItem(submenuItem("Auto Shutdown", enabled: !features.shutdownTimerPresets.isEmpty,
                                     items: shutdownTimerItems(features)))
        }

        menu.addItem(.separator())
        // macOS gives Quit an icon, so the items next to it need one to stay aligned
        if let features = status?.features {
            let rename = actionItem("Rename…") { [weak self] in self?.showRenameDialog() }
            rename.image = NSImage(systemSymbolName: "pencil", accessibilityDescription: nil)
            rename.isEnabled = features.maxNameLength != nil
            menu.addItem(rename)
        }
        let reconnect = actionItem("Reconnect") { [weak self] in self?.link.reconnect() }
        reconnect.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
        menu.addItem(reconnect)
        let about = actionItem("About") { [weak self] in self?.showAbout() }
        about.image = NSImage(systemSymbolName: "info.circle", accessibilityDescription: nil)
        menu.addItem(about)
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        update()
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

    private func addNoiseItems(_ features: Features) {
        for mode in NoiseMode.allCases {
            let entry = item(mode.title, isOn: { $0.noise?.mode == mode }, expect: { status in status.noise = status.noise.map { NoiseState(mode: mode, ambientLevel: $0.ambientLevel) } }) {
                try await $0.setNoiseMode(mode)
            }
            entry.isEnabled = features.noiseModes.contains(mode)
            menu.addItem(entry)
        }
        menu.addItem(submenuItem("Ambient Level", enabled: features.ambientLevel, items: NoiseState.ambientLevels.map { level in
            let title = level > 0 ? "+\(level)" : "\(level)"
            return item(title, isOn: { $0.noise?.ambientLevel == level },
                        expect: { $0.noise = NoiseState(mode: .ambientSound, ambientLevel: level) }) {
                try await $0.setAmbientLevel(level)
            }
        }))
        menu.addItem(.separator())
    }

    private func buttonModeItems() -> [NSMenuItem] {
        var items = NoiseMode.allCases.map { mode in
            let bit = ButtonModes(mode)
            let entry = item(mode.title, isOn: { $0.buttonModes?.contains(bit) == true },
                             expect: { $0.buttonModes?.formSymmetricDifference(bit) }) { [unowned self] headset in
                try await headset.setButtonModes(status?.buttonModes ?? .all)
            }
            // At least two modes must stay on
            updaters.append { [unowned self] in
                entry.isEnabled = status?.buttonModes?.symmetricDifference(bit).isValid == true
            }
            return entry
        }
        items.append(.separator())
        items.append(item("Enable All Three", isOn: { _ in false }, expect: { $0.buttonModes = .all }) {
            try await $0.setButtonModes(.all)
        })
        let restore = actionItem("Restore All Three on Connect") { [weak self] in
            guard let self else { return }
            restoreAllOnConnect.toggle()
            if restoreAllOnConnect {
                perform(expect: { $0.buttonModes = .all }) { try await $0.setButtonModes(.all) }
            } else {
                setNeedsRender()
            }
        }
        updaters.append { [unowned self] in restore.state = restoreAllOnConnect ? .on : .off }
        items.append(restore)
        return items
    }

    private func shutdownTimerItems(_ features: Features) -> [NSMenuItem] {
        ([0] + features.shutdownTimerPresets).map { minutes in
            item(Self.durationTitle(minutes), isOn: { $0.shutdownTimer == minutes },
                 expect: { $0.shutdownTimer = minutes }) {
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

    private func showAbout() {
        let link = "https://github.com/flaviotoribio/w820nb-mac"
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        let credits = NSMutableAttributedString(string: "Made by Flavio Toribio\n",
                                                attributes: [.font: font, .paragraphStyle: style])
        credits.append(NSAttributedString(string: "github.com/flaviotoribio/w820nb-mac",
                                          attributes: [.font: font, .paragraphStyle: style, .link: link]))
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "W820NB Settings",
            .applicationVersion: Version.current,
            // Hides the build number, it is the same as the version
            .version: "",
            .credits: credits,
        ])
    }

    private func showRenameDialog() {
        guard let maxLength = status?.features.maxNameLength else { return }
        let field = NSTextField(string: status?.name ?? "")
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
        guard !name.isEmpty, name != status?.name else { return }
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

    /// A setting whose checkmark follows the status, `expect` is what the change will look like once applied
    private func item(_ title: String, isOn: @escaping (HeadsetStatus) -> Bool,
                      expect: @escaping (inout HeadsetStatus) -> Void,
                      _ operation: @escaping (W820NBHeadset) async throws -> Void) -> NSMenuItem {
        let item = actionItem(title) { [weak self] in self?.perform(expect: expect, operation) }
        updaters.append { [unowned self] in item.state = status.map(isOn) == true ? .on : .off }
        return item
    }

    private func actionItem(_ title: String, _ action: @escaping () -> Void) -> NSMenuItem {
        ClosureMenuItem(title: title, action: action)
    }

    private func textItem(_ title: @escaping () -> String) -> NSMenuItem {
        let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        item.isEnabled = false
        updaters.append { item.title = title() }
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
