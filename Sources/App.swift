import AppKit
import Carbon.HIToolbox
import ServiceManagement
import UserNotifications

/// Ligger över ikonen i menyraden och tar emot filer. Klick skickas vidare till ikonen.
final class DropView: NSView {
    var onDrop: ([URL]) -> Void = { _ in }
    private var button: NSStatusBarButton? { superview as? NSStatusBarButton }

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { fatalError() }

    override func mouseDown(with event: NSEvent) { button?.performClick(nil) }
    override func rightMouseDown(with event: NSEvent) { button?.performClick(nil) }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        button?.highlight(true)
        return .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { button?.highlight(false) }
    override func draggingEnded(_ sender: NSDraggingInfo) { button?.highlight(false) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let files = AppDelegate.files(on: sender.draggingPasteboard)
        onDrop(files)
        return !files.isEmpty
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    private static let claudeID = "com.anthropic.claudefordesktop"

    private let converter = Converter()
    private let defaults = UserDefaults.standard
    private var item: NSStatusItem!
    private var queue: Task<Void, Never>?
    private var waiting = 0
    private var current: String?
    private var recent: [Conversion] = []
    private var hotKeyFailed = false

    private var folder: URL? {
        get { defaults.string(forKey: "folder").map { URL(fileURLWithPath: $0) } }
        set { defaults.set(newValue?.path, forKey: "folder") }
    }

    // MARK: Start

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: ["copy": true, "autoClaude": false])

        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = "till-markdown"
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        if let button = item.button {
            let drop = DropView(frame: button.bounds)
            drop.autoresizingMask = [.width, .height]
            drop.onDrop = { [weak self] in self?.convert($0) }
            button.addSubview(drop)
            button.toolTip = "Till Markdown: dra filer hit"
        }
        showIcon()

        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
        registerHotKey()

        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([UNNotificationCategory(identifier: "done", actions: [
            UNNotificationAction(identifier: "claude", title: "Klistra in i Claude"),
            UNNotificationAction(identifier: "reveal", title: "Visa i Finder"),
        ], intentIdentifiers: [])])
        center.requestAuthorization(options: [.alert]) { _, _ in }

        Task.detached(priority: .background) { [converter] in await converter.warmUp() }
    }

    private func showIcon() {
        let name = waiting > 0 ? "hourglass" : "arrow.down.doc"
        item.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: "Till Markdown")
    }

    // MARK: Filer in

    nonisolated static func files(on pasteboard: NSPasteboard) -> [URL] {
        (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    func application(_ application: NSApplication, open urls: [URL]) { convert(urls.filter(\.isFileURL)) }

    @objc func convertFromService(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        convert(Self.files(on: pasteboard))
    }

    @objc private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.prompt = "Konvertera"
        NSApp.activate()
        if panel.runModal() == .OK { convert(panel.urls) }
    }

    private func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            let app = Unmanaged<AppDelegate>.fromOpaque(context!).takeUnretainedValue()
            DispatchQueue.main.async { app.convertFinderSelection() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_M), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x544D_4B44, id: 1), GetApplicationEventTarget(), 0, &ref)
        hotKeyFailed = status != noErr
    }

    @objc private func convertFinderSelection() {
        var error: NSDictionary?
        let selection = NSAppleScript(source: "tell application \"Finder\" to return selection as alias list")?.executeAndReturnError(&error)
        if let error {
            let denied = error[NSAppleScript.errorNumber] as? Int == -1743
            notify("Kunde inte läsa markeringen i Finder", denied ? "Tillåt Finder för Till Markdown i Systeminställningar → Integritet och säkerhet → Automatisering." : "Prova att dra filen till ikonen i stället.")
            return
        }
        let count = selection?.numberOfItems ?? 0
        let files = count == 0 ? [] : (1...count).compactMap { selection?.atIndex($0)?.coerce(toDescriptorType: typeFileURL)?.fileURLValue }
        if files.isEmpty { notify("Inga filer är markerade", "Markera en eller flera filer i Finder och försök igen.") } else { convert(files) }
    }

    // MARK: Konvertering

    private func convert(_ files: [URL]) {
        guard !files.isEmpty else { return }
        waiting += 1
        showIcon()
        let previous = queue
        queue = Task {
            await previous?.value
            let target = folder
            let results = await Task.detached { [converter] in
                await converter.run(files, folder: target) { name in Task { @MainActor in self.current = name } }
            }.value
            current = nil
            waiting -= 1
            showIcon()
            finished(results)
        }
    }

    private func finished(_ results: [Conversion]) {
        recent = Array((results.reversed() + recent).prefix(8))
        let saved = results.filter { $0.saved != nil }
        let failed = results.filter { $0.error != nil }
        if defaults.bool(forKey: "copy") && !saved.isEmpty { copy(saved) }

        let title: String
        if results.count == 1, let file = saved.first?.saved {
            title = "\(file.lastPathComponent) är klar"
        } else if results.count == 1 {
            title = "\(results[0].source.lastPathComponent) gick inte att konvertera"
        } else {
            title = [saved.isEmpty ? nil : "\(saved.count) klara", failed.isEmpty ? nil : "\(failed.count) misslyckade"].compactMap { $0 }.joined(separator: ", ")
        }
        var body: [String] = []
        if !saved.isEmpty {
            body.append("Cirka \(saved.map(\.tokens).reduce(0, +).formatted()) tokens." + (defaults.bool(forKey: "copy") ? " Kopierad till urklipp." : ""))
        }
        if let note = saved.compactMap(\.note).first { body.append(note) }
        if let bad = failed.first { body.append(results.count == 1 ? bad.error! : "\(bad.source.lastPathComponent): \(bad.error!)") }
        notify(title, body.joined(separator: "\n"), files: saved.compactMap(\.saved))

        if defaults.bool(forKey: "autoClaude") && !saved.isEmpty { pasteIntoClaude(saved.compactMap(\.saved)) }
    }

    /// Både fil och text: Claude och Finder tar filen, en textredigerare tar texten.
    private func copy(_ results: [Conversion]) {
        let board = NSPasteboard.general
        board.clearContents()
        board.writeObjects(results.map { r in
            let entry = NSPasteboardItem()
            entry.setString(r.saved!.absoluteString, forType: .fileURL)
            entry.setString(r.markdown, forType: .string)
            return entry
        })
    }

    // MARK: Claude

    private func pasteIntoClaude(_ files: [URL]) {
        let files = files.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !files.isEmpty else { return notify("Filen finns inte kvar", "Den har flyttats eller raderats.") }
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.claudeID) else {
            return notify("Claude-appen hittades inte", "Filen ligger i urklipp om du vill klistra in den någon annanstans.")
        }
        let board = NSPasteboard.general
        board.clearContents()
        board.writeObjects(files as [NSURL])

        let trusted = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        Task {
            _ = try? await NSWorkspace.shared.openApplication(at: app, configuration: .init())
            guard trusted else {
                return notify("Tryck ⌘V i Claude", "Filen ligger i urklipp. Tillåt Till Markdown under Hjälpmedel så klistras den in automatiskt nästa gång.")
            }
            for _ in 0..<30 where NSWorkspace.shared.frontmostApplication?.bundleIdentifier != Self.claudeID {
                try? await Task.sleep(for: .milliseconds(100))
            }
            // Skicka aldrig ⌘V till något annat program än Claude.
            guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.claudeID else {
                return notify("Tryck ⌘V i Claude", "Filen ligger i urklipp, men Claude kom inte fram i tid.")
            }
            try? await Task.sleep(for: .milliseconds(300))
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: down)
                event?.flags = .maskCommand
                event?.post(tap: .cghidEventTap)
            }
        }
    }

    // MARK: Notiser

    private func notify(_ title: String, _ body: String, files: [URL] = []) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if !files.isEmpty {
            content.categoryIdentifier = "done"
            content.userInfo = ["files": files.map(\.path)]
        }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .list] }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let files = (response.notification.request.content.userInfo["files"] as? [String] ?? []).map { URL(fileURLWithPath: $0) }
        let action = response.actionIdentifier
        guard !files.isEmpty else { return }
        await MainActor.run {
            if action == "claude" { pasteIntoClaude(files) } else { NSWorkspace.shared.activateFileViewerSelecting(files) }
        }
    }

    // MARK: Meny

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if waiting > 0 {
            add(menu, "Konverterar \(current ?? "")…", enabled: false)
            add(menu, "Avbryt") { [converter] in converter.cancel() }
        } else {
            add(menu, "Dra filer till ikonen", enabled: false)
        }
        menu.addItem(.separator())
        add(menu, "Välj filer…") { [weak self] in self?.chooseFiles() }
        let hot = add(menu, hotKeyFailed ? "Konvertera markerat i Finder (⌃⌥M är upptaget)" : "Konvertera markerat i Finder") { [weak self] in self?.convertFinderSelection() }
        if !hotKeyFailed { hot.keyEquivalent = "m"; hot.keyEquivalentModifierMask = [.control, .option] }

        if !recent.isEmpty {
            menu.addItem(.separator())
            menu.addItem(.sectionHeader(title: "Senaste"))
            for r in recent { addRecent(menu, r) }
        }

        menu.addItem(.separator())
        let place = NSMenu()
        place.autoenablesItems = false
        add(place, "Bredvid originalet", on: folder == nil) { [weak self] in self?.folder = nil }
        if let folder { add(place, folder.lastPathComponent, on: true) { NSWorkspace.shared.open(folder) } }
        add(place, "Välj mapp…") { [weak self] in self?.chooseFolder() }
        add(menu, "Spara i").submenu = place
        toggle(menu, "Kopiera till urklipp", "copy")
        toggle(menu, "Klistra in i Claude direkt", "autoClaude")
        let login = SMAppService.mainApp
        add(menu, "Starta vid inloggning", on: login.status == .enabled) { [weak self] in
            do { if login.status == .enabled { try login.unregister() } else { try login.register() } }
            catch { self?.notify("Kunde inte ändra start vid inloggning", error.localizedDescription) }
        }
        menu.addItem(.separator())
        add(menu, "Avsluta") { NSApp.terminate(nil) }
    }

    private func addRecent(_ menu: NSMenu, _ r: Conversion) {
        let sub = NSMenu()
        sub.autoenablesItems = false
        if let file = r.saved {
            add(menu, "\(file.lastPathComponent)  (cirka \(r.tokens.formatted()) tokens)").submenu = sub
            if let note = r.note { add(sub, note, enabled: false) }
            add(sub, "Klistra in i Claude") { [weak self] in self?.pasteIntoClaude([file]) }
            add(sub, "Kopiera") { [weak self] in self?.copy([r]) }
            add(sub, "Visa i Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
        } else {
            add(menu, "\(r.source.lastPathComponent)  (misslyckades)").submenu = sub
            add(sub, r.error ?? "", enabled: false)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Spara här"
        NSApp.activate()
        if panel.runModal() == .OK { folder = panel.url }
    }

    private func toggle(_ menu: NSMenu, _ title: String, _ key: String) {
        add(menu, title, on: defaults.bool(forKey: key)) { [defaults] in defaults.set(!defaults.bool(forKey: key), forKey: key) }
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, enabled: Bool = true, on: Bool = false, _ action: (() -> Void)? = nil) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action == nil ? nil : #selector(runAction(_:)), keyEquivalent: "")
        entry.target = self
        entry.representedObject = action
        entry.isEnabled = enabled
        entry.state = on ? .on : .off
        menu.addItem(entry)
        return entry
    }

    @objc private func runAction(_ sender: NSMenuItem) { (sender.representedObject as? () -> Void)?() }
}
