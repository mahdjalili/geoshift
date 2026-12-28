import AppKit
import ServiceManagement
import SwiftUI

enum AppearanceControl: String, CaseIterable, Identifiable {
    case automatic, light, dark
    var id: String { rawValue }
    var label: String {
        switch self { case .automatic: "Automatic (Sunrise/Sunset)"; case .light: "Light"; case .dark: "Dark" }
    }
    var manualAppearance: DayAppearance? {
        switch self { case .automatic: nil; case .light: .light; case .dark: .dark }
    }
    static func load() -> Self {
        UserDefaults.standard.string(forKey: "appearanceControlMode").flatMap(Self.init(rawValue:)) ?? .automatic
    }
}

enum MainPanel: String, Hashable, CaseIterable, Identifiable {
    case overview, location, timeZone, appearance, menuBar, general
    var id: String { rawValue }
}

private enum GlobalPreference {
    static func string(_ key: String) -> String? {
        CFPreferencesCopyAppValue(key as CFString, kCFPreferencesAnyApplication) as? String
    }

    static func bool(_ key: String) -> Bool {
        let value = CFPreferencesCopyAppValue(key as CFString, kCFPreferencesAnyApplication)
        if let number = value as? NSNumber {
            return number.boolValue
        }
        return false
    }

    static func set(_ key: String, _ value: CFPropertyList?) {
        let name = key as CFString
        for host in [kCFPreferencesAnyHost, kCFPreferencesCurrentHost] {
            CFPreferencesSetValue(name, value, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, host)
            CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, host)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, ObservableObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    let locationModel = LocationModel()
    @Published var activePanel = MainPanel.overview
    @Published private(set) var settingsRevision = 0
    private var mainWindow: NSWindow?
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private var timer: DispatchSourceTimer?
    private var barSignature: String?
    @Published private var lastError: String?
    /// The last appearance switch failure, kept apart from login and time zone errors
    /// so the Appearance page can show why macOS did not change.
    @Published private(set) var appearanceError: String?
    private var activity: NSObjectProtocol?
    private var observers: [NSObjectProtocol] = []
    private var zoneMenuCache: (minute: Int, groups: [ZoneGroup])?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if terminateIfDuplicate() {
            return
        }
        installWindowMenus()

        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep],
            reason: "Update the menu bar clock and appearance for the actual time zone"
        )

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.imagePosition = .imageLeading
        menu.autoenablesItems = false
        menu.delegate = self
        statusItem.menu = menu

        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.sync()
            }
        }
        self.timer = timer
        updateBar(now: Date())
        arm(now: Date())
        timer.resume()
        observeSystemChanges()
        locationModel.startReading()
        if CommandLine.arguments.contains("--show-window") { showMainWindow(panel: .overview) }

        DispatchQueue.main.async { [weak self] in
            self?.enforceAppearance(force: true)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.cancel()
        if let activity {
            ProcessInfo.processInfo.endActivity(activity)
        }
        release_location_authorization()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        locationModel.busy ? .terminateCancel : .terminateNow
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow(panel: activePanel)
        return true
    }

    var appearanceControl: AppearanceControl { AppearanceControl.load() }
    var menuBarStyle: MenuBarStyle { MenuBarStyle.load() }
    var currentAppearance: DayAppearance {
        effectiveAppearance(at: Date(), zone: ZonePreference.actualTimeZone())
    }
    var appearanceDescription: String {
        if appearanceControl != .automatic { return "Manual (\(appearanceControl.label))" }
        let now = Date(), zone = ZonePreference.actualTimeZone()
        return SolarDay.nextChangeDescription(after: now, timeZone: zone, coordinate: ZoneLocation.resolved(for: zone, at: now))
    }
    var loginEnabled: Bool { SMAppService.mainApp.status == .enabled }
    var settingsError: String? { lastError }
    var systemAppearance: DayAppearance { systemIsDark() ? .dark : .light }
    var availableZones: [ZoneGroup] { cachedZoneGroups(at: Date()) }

    func showMainWindow(panel: MainPanel) {
        activePanel = panel
        NSApp.setActivationPolicy(.regular)
        if mainWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 760),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            window.title = "GeoShift"
            let hosting = NSHostingController(rootView: DongbaWindow(controller: self, location: locationModel))
            hosting.sizingOptions = []
            hosting.sceneBridgingOptions = [.toolbars, .title]
            window.contentViewController = hosting
            window.setContentSize(NSSize(width: 1120, height: 760))
            window.contentMinSize = NSSize(width: 920, height: 640)
            window.toolbarStyle = .unified
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.setFrameAutosaveName("DongbaMainWindow")
            window.center()
            mainWindow = window
        }
        mainWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === mainWindow {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    private func installWindowMenus() {
        let bar = NSMenu()
        let appMenu = NSMenu(title: "GeoShift")
        let about = NSMenuItem(title: "About GeoShift", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        about.target = NSApp; appMenu.addItem(about)
        appMenu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit GeoShift", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp; appMenu.addItem(quit)
        let appRoot = NSMenuItem(); appRoot.submenu = appMenu; bar.addItem(appRoot)
        let edit = NSMenu(title: "Edit")
        for (title, selector, key) in [("Undo", NSSelectorFromString("undo:"), "z"), ("Cut", #selector(NSText.cut(_:)), "x"),
            ("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")] {
            edit.addItem(NSMenuItem(title: title, action: selector, keyEquivalent: key))
        }
        let editRoot = NSMenuItem(title: "Edit", action: nil, keyEquivalent: ""); editRoot.submenu = edit; bar.addItem(editRoot)
        let windows = NSMenu(title: "Window")
        windows.addItem(NSMenuItem(title: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        windows.addItem(NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        let windowRoot = NSMenuItem(title: "Window", action: nil, keyEquivalent: ""); windowRoot.submenu = windows; bar.addItem(windowRoot)
        NSApp.mainMenu = bar
        NSApp.windowsMenu = windows
    }

    func selectAppearanceControl(_ control: AppearanceControl) {
        UserDefaults.standard.set(control.rawValue, forKey: "appearanceControlMode")
        applied = nil; suppressed = nil; barSignature = nil
        sync()
    }

    func selectMenuBarStyle(_ style: MenuBarStyle) {
        UserDefaults.standard.set(style.rawValue, forKey: MenuBarStyle.defaultsKey)
        barSignature = nil
        updateBar(now: Date())
        settingsRevision += 1
    }

    func setLoginEnabled(_ enabled: Bool) {
        guard enabled != loginEnabled else { return }
        let service = SMAppService.mainApp
        do {
            if enabled { try service.register() } else { try service.unregister() }
            lastError = nil
        } catch {
            lastError = "Launch at login was not changed: \(error.localizedDescription)"
        }
        settingsRevision += 1
    }

    private func effectiveAppearance(at now: Date, zone: TimeZone) -> DayAppearance {
        AppearanceControl.load().manualAppearance ?? SolarDay.appearance(at: now, timeZone: zone, coordinate: ZoneLocation.resolved(for: zone, at: now))
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let now = Date()
        updateBar(now: now)
        menu.removeAllItems()
        populate(menu)
    }

    private func terminateIfDuplicate() -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier else { return false }
        let pid = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != pid }
        guard !others.isEmpty else { return false }
        NSApp.terminate(nil)
        return true
    }

    private func observeSystemChanges() {
        observers.append(
            NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.sync()
                }
            }
        )

        let names = [
            Notification.Name("NSSystemClockDidChangeNotification"),
            Notification.Name("NSSystemTimeZoneDidChangeNotification"),
        ]
        for name in names {
            for center in [NotificationCenter.default, DistributedNotificationCenter.default()] {
                observers.append(
                    center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                        MainActor.assumeIsolated {
                            self?.sync()
                        }
                    }
                )
            }
        }
    }

    private var applied: DayAppearance?
    private var suppressed: DayAppearance?

    private func sync() {
        let now = Date()
        updateBar(now: now)
        enforceAppearance(force: false)
        arm(now: now)
        settingsRevision += 1
    }

    private func updateBar(now: Date) {
        let zone = ZonePreference.actualTimeZone()
        let appearance = effectiveAppearance(at: now, zone: zone)
        guard let button = statusItem?.button else { return }
        let style = MenuBarStyle.load()
        let text = ChinaClock.menuBarText(style: style, at: now, actual: zone, system: TimeZone.current)
        // The bar may show only the time, so the tooltip and VoiceOver label carry the full date.
        let detail = "\(ZoneCatalog.title(for: zone.identifier, at: now)) \(ChinaClock.zoneLine(at: now, timeZone: zone)) · \(appearance.label)"
        if button.toolTip != detail {
            button.toolTip = detail
            button.setAccessibilityLabel(detail)
        }
        let signature = [style.rawValue, text.time, text.dayBadge ?? "", text.caption ?? "", appearance.label].joined(separator: "|")
        guard signature != barSignature else { return }
        barSignature = signature
        switch style {
        case .compact, .full:
            button.image = symbol(for: appearance)
            button.imagePosition = .imageLeading
            button.attributedTitle = barTitle(text)
        case .twoLine:
            button.attributedTitle = NSAttributedString()
            button.image = twoLineImage(text, appearance: appearance)
            button.imagePosition = .imageOnly
        case .iconOnly:
            button.attributedTitle = NSAttributedString()
            button.image = symbol(for: appearance)
            button.imagePosition = .imageOnly
        }
    }

    private func barTitle(_ text: MenuBarText) -> NSAttributedString {
        let title = NSMutableAttributedString(string: text.time, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular),
        ])
        if let badge = text.dayBadge {
            title.append(NSAttributedString(string: "\u{2009}\(badge)", attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .semibold),
                .baselineOffset: 5,
            ]))
        }
        return title
    }

    /// The status button draws one line of text, so the two-line style is a template image
    /// that the menu bar tints like any other status icon.
    private func twoLineImage(_ text: MenuBarText, appearance: DayAppearance) -> NSImage {
        let icon = symbol(for: appearance)
        let caption = (text.caption ?? "") as NSString
        let time = text.time as NSString
        let captionFont: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium)]
        let timeFont: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)]
        let captionSize = caption.size(withAttributes: captionFont)
        let timeSize = time.size(withAttributes: timeFont)
        let gap: CGFloat = 4
        let textWidth = ceil(max(captionSize.width, timeSize.width))
        let height: CGFloat = 22
        let size = NSSize(width: ceil(icon.size.width) + gap + textWidth, height: height)
        let image = NSImage(size: size, flipped: false) { _ in
            icon.draw(in: NSRect(x: 0, y: (height - icon.size.height) / 2, width: icon.size.width, height: icon.size.height))
            let left = ceil(icon.size.width) + gap
            time.draw(at: NSPoint(x: left + (textWidth - timeSize.width) / 2, y: -1), withAttributes: timeFont)
            caption.draw(at: NSPoint(x: left + (textWidth - captionSize.width) / 2, y: height - captionSize.height + 1), withAttributes: captionFont)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "\(text.caption ?? "") \(text.time)"
        return image
    }

    private func symbol(for appearance: DayAppearance) -> NSImage {
        let name = appearance == .light ? "sun.max" : "moon"
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: appearance.label) else {
            return NSImage()
        }
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        let image = base.withSymbolConfiguration(config) ?? base
        image.isTemplate = true
        return image
    }

    private func arm(now: Date) {
        guard let timer else { return }
        let delay = max(ChinaClock.nextMinute(after: now, timeZone: ZonePreference.actualTimeZone()).timeIntervalSinceNow, 0.3)
        timer.schedule(wallDeadline: .now() + delay, leeway: .seconds(1))
    }

    private func enforceAppearance(force: Bool) {
        let now = Date()
        let zone = ZonePreference.actualTimeZone()
        let desired = effectiveAppearance(at: now, zone: zone)
        disableSystemAutoAppearance()
        let matches = systemIsDark() == (desired == .dark)
        // macOS already shows the target, so an earlier failed switch no longer matters.
        if matches { appearanceError = nil }
        if !force && desired == applied && matches { return }
        if !force && desired == suppressed { return }
        if let error = setSystemAppearance(desired) {
            lastError = error
            appearanceError = error
            suppressed = desired
        } else {
            applied = desired
            suppressed = nil
            lastError = nil
            appearanceError = nil
        }
        updateBar(now: now)
    }

    private func disableSystemAutoAppearance() {
        let key = "AppleInterfaceStyleSwitchesAutomatically"
        guard GlobalPreference.bool(key) else { return }
        GlobalPreference.set(key, kCFBooleanFalse)
    }

    private func systemIsDark() -> Bool {
        GlobalPreference.string("AppleInterfaceStyle") == "Dark"
    }

    private func setSystemAppearance(_ appearance: DayAppearance) -> String? {
        let source = """
        tell application "System Events"
            tell appearance preferences
                set dark mode to \(appearance == .dark ? "true" : "false")
            end tell
        end tell
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", source]
        let stderr = Pipe()
        process.standardError = stderr
        process.standardOutput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return "Could not switch appearance: \(error.localizedDescription)"
        }

        let deadline = Date().addingTimeInterval(120)
        while process.isRunning && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.2))
        }
        if process.isRunning {
            process.terminate()
            return "Switching appearance timed out. Allow GeoShift to control System Events in System Settings → Privacy & Security → Automation."
        }
        guard process.terminationStatus == 0 else {
            let message = String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if message.localizedCaseInsensitiveContains("not authorized")
                || message.contains("-1743")
                || message.contains("1002") {
                return "Allow GeoShift to control System Events in System Settings → Privacy & Security → Automation."
            }
            return message.isEmpty ? "Could not switch the system appearance" : message
        }
        return nil
    }

    private func populate(_ menu: NSMenu) {
        let now = Date()
        let actual = ZonePreference.actualTimeZone()
        let disguise = TimeZone.current
        let coordinate = ZoneLocation.resolved(for: actual, at: now)
        let appearance = effectiveAppearance(at: now, zone: actual)

        let actualPlace = ZoneCatalog.choice(identifier: actual.identifier, at: now).place
        let disguisePlace = ZoneCatalog.choice(identifier: disguise.identifier, at: now).place
        addDisabled(menu, title: "Actual · \(actualPlace)  \(ChinaClock.zoneLine(at: now, timeZone: actual))")
        addDisabled(menu, title: "Disguise · \(disguisePlace)  \(ChinaClock.zoneLine(at: now, timeZone: disguise))")
        addDisabled(menu, title: ChinaClock.lagSummary(actual: actual, disguise: disguise, at: now))
        let next = appearanceControl == .automatic ? SolarDay.nextChangeDescription(after: now, timeZone: actual, coordinate: coordinate) : "Manual"
        addDisabled(menu, title: "\(appearance.label) · \(next)")
        menu.addItem(.separator())
        let open = NSMenuItem(title: "Open Main Window…", action: #selector(openWindow(_:)), keyEquivalent: "o")
        open.target = self; open.keyEquivalentModifierMask = .command
        menu.addItem(open)
        let locationMenu = NSMenu()
        if let point = locationModel.currentLocation {
            addDisabled(locationMenu, title: String(format: "System coordinates %.6f, %.6f", point.coordinate.latitude, point.coordinate.longitude))
        }
        addDisabled(locationMenu, title: locationModel.message)
        let coordinates = NSMenuItem(title: "Enter Coordinates and Set…", action: #selector(inputCoordinates(_:)), keyEquivalent: "")
        coordinates.target = self; coordinates.isEnabled = !locationModel.busy
        locationMenu.addItem(coordinates)
        let apply = NSMenuItem(title: "Apply Selected Location", action: #selector(applyLocation(_:)), keyEquivalent: "")
        apply.target = self; apply.isEnabled = !locationModel.busy && locationModel.selectedCoordinate != nil
        locationMenu.addItem(apply)
        let restore = NSMenuItem(title: "Restore Real Location", action: #selector(restoreLocation(_:)), keyEquivalent: "")
        restore.target = self; restore.isEnabled = !locationModel.busy
        locationMenu.addItem(restore)
        let map = NSMenuItem(title: "Pick a Point in the Window…", action: #selector(openLocation(_:)), keyEquivalent: "")
        map.target = self; locationMenu.addItem(map)
        let locationRoot = NSMenuItem(title: "System Location", action: nil, keyEquivalent: "")
        locationRoot.submenu = locationMenu; menu.addItem(locationRoot)
        let appearanceMenu = NSMenu()
        for control in AppearanceControl.allCases {
            let item = NSMenuItem(title: control.label, action: #selector(chooseAppearance(_:)), keyEquivalent: "")
            item.target = self; item.representedObject = control.rawValue
            item.state = control == appearanceControl ? .on : .off
            appearanceMenu.addItem(item)
        }
        let appearanceRoot = NSMenuItem(title: "Appearance  \(appearanceControl.label)", action: nil, keyEquivalent: "")
        appearanceRoot.submenu = appearanceMenu; menu.addItem(appearanceRoot)
        menu.addItem(.separator())
        addTimeZoneMenu(
            menu,
            title: "Actual time zone  \(ZoneCatalog.title(for: actual.identifier, at: now))",
            selected: actual.identifier,
            at: now,
            action: #selector(chooseActualTimeZone(_:))
        )
        addTimeZoneMenu(
            menu,
            title: "Disguise time zone  \(ZoneCatalog.title(for: disguise.identifier, at: now))",
            selected: disguise.identifier,
            at: now,
            action: #selector(chooseTimeZone(_:))
        )
        menu.addItem(.separator())

        if let lastError {
            addDisabled(menu, title: lastError)
        }

        let login = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin(_:)), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit", action: #selector(quit(_:)), keyEquivalent: "q")
        quit.keyEquivalentModifierMask = .command
        quit.target = self
        menu.addItem(quit)
    }

    private func addDisabled(_ menu: NSMenu, title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        menu.addItem(item)
    }

    private func addTimeZoneMenu(
        _ menu: NSMenu,
        title: String,
        selected: String,
        at date: Date,
        action: Selector
    ) {
        let submenu = NSMenu()
        for group in cachedZoneGroups(at: date) {
            let groupMenu = NSMenu()
            for zone in group.zones {
                let item = NSMenuItem(title: zone.title, action: action, keyEquivalent: "")
                item.representedObject = zone.identifier
                item.target = self
                item.state = zone.identifier == selected ? .on : .off
                groupMenu.addItem(item)
            }
            let parent = NSMenuItem(title: group.title, action: nil, keyEquivalent: "")
            parent.submenu = groupMenu
            submenu.addItem(parent)
        }
        let root = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        root.submenu = submenu
        menu.addItem(root)
    }

    private func cachedZoneGroups(at date: Date) -> [ZoneGroup] {
        let minute = Int(date.timeIntervalSince1970 / 60)
        if let zoneMenuCache, zoneMenuCache.minute == minute {
            return zoneMenuCache.groups
        }
        let groups = ZoneCatalog.groups(at: date)
        zoneMenuCache = (minute, groups)
        return groups
    }

    @objc private func chooseTimeZone(_ sender: NSMenuItem) {
        guard let identifier = sender.representedObject as? String else { return }
        changeSystemZone(identifier)
    }

    func changeSystemZone(_ identifier: String) {
        guard ZoneCatalog.isValidIdentifier(identifier) else { return }
        guard identifier != TimeZone.current.identifier else { return }
        let title = ZoneCatalog.title(for: identifier, at: Date())
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Change Disguise Time Zone"
        alert.informativeText = "Change the Mac's system time zone to \(title)? The system clock will switch to that time zone. The menu bar time and appearance still follow the actual time zone. You will need to enter an administrator password after confirming."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Change")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        if let error = setSystemTimeZone(identifier) {
            lastError = error
        } else {
            lastError = nil
            NSTimeZone.resetSystemTimeZone()
            zoneMenuCache = nil
            sync()
        }
    }

    private func setSystemTimeZone(_ identifier: String) -> String? {
        guard let source = ZoneCatalog.administratorScript(identifier: identifier) else {
            return "Invalid time zone name"
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", source]
        let stderr = Pipe()
        process.standardError = stderr
        process.standardOutput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return "Could not change the time zone: \(error.localizedDescription)"
        }

        let deadline = Date().addingTimeInterval(180)
        while process.isRunning && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.2))
        }
        if process.isRunning {
            process.terminate()
            return "Changing the time zone timed out. Select it again and confirm in the system password dialog."
        }
        guard process.terminationStatus == 0 else {
            let message = String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if message.contains("-128") || message.localizedCaseInsensitiveContains("User canceled") {
                return nil
            }
            return message.isEmpty ? "Could not change the system time zone" : message
        }
        return nil
    }

    @objc private func chooseActualTimeZone(_ sender: NSMenuItem) {
        guard let identifier = sender.representedObject as? String else { return }
        changeActualZone(identifier)
    }

    func changeActualZone(_ identifier: String) {
        guard ZoneCatalog.isValidIdentifier(identifier) else { return }
        guard identifier != ZonePreference.actualTimeZone().identifier else { return }
        let title = ZoneCatalog.title(for: identifier, at: Date())
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Change Actual Time Zone"
        alert.informativeText = "Change the actual time zone to \(title)? The menu bar time and automatic appearance will follow this time zone's sunrise and sunset. The Mac's system time zone and location stay the same."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Change")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        ZonePreference.saveActual(identifier)
        applied = nil
        suppressed = nil
        barSignature = nil
        sync()
    }

    @objc private func toggleLogin(_ sender: NSMenuItem) {
        setLoginEnabled(!loginEnabled)
    }

    @objc private func quit(_ sender: NSMenuItem) {
        NSApp.terminate(nil)
    }

    @objc private func openWindow(_ sender: NSMenuItem) { showMainWindow(panel: activePanel) }
    @objc private func openLocation(_ sender: NSMenuItem) { showMainWindow(panel: .location) }
    @objc private func applyLocation(_ sender: NSMenuItem) { locationModel.applySelection() }
    @objc private func restoreLocation(_ sender: NSMenuItem) { locationModel.restoreOriginal() }
    @objc private func chooseAppearance(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let control = AppearanceControl(rawValue: raw) else { return }
        selectAppearanceControl(control)
    }
    @objc private func inputCoordinates(_ sender: NSMenuItem) {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Set System Location"
        alert.informativeText = "Enter a latitude (−90 to 90) and a longitude (−180 to 180)."
        let latitude = NSTextField(string: locationModel.latitude)
        let longitude = NSTextField(string: locationModel.longitude)
        latitude.placeholderString = "Latitude"; longitude.placeholderString = "Longitude"
        let stack = NSStackView(views: [latitude, longitude])
        stack.orientation = .vertical; stack.spacing = 10
        stack.frame = NSRect(x: 0, y: 0, width: 320, height: 64)
        alert.accessoryView = stack
        alert.addButton(withTitle: "Set"); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        locationModel.latitude = latitude.stringValue
        locationModel.longitude = longitude.stringValue
        locationModel.selectionDidChange()
        guard locationModel.selectedCoordinate != nil else {
            showMainWindow(panel: .location)
            return
        }
        locationModel.applySelection()
    }
}

@main
enum DongbaMain {
    static func main() {
        if CommandLine.arguments.contains("--status") {
            print(ChinaClock.report(at: Date(), schedule: DaySchedule.load()))
            return
        }

        let delegate = AppDelegate()
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        app.run()
    }
}
