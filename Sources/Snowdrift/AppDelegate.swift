import AppKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let sim = Simulation()
    private var overlays: [NSWindow] = []
    private var statusItem: NSStatusItem!
    private let mainMenu: NSMenu = {
        let m = NSMenu()
        m.autoenablesItems = false   // never let AppKit grey out our items (like the slider) on its own
        return m
    }()
    private var timer: Timer?
    private var lastTick = CACurrentMediaTime()
    private var lastWindowRefresh: CFTimeInterval = 0
    private var enabled = true
    private var pauseWhenFull = true
    private var heightLabel = NSTextField(labelWithString: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        loadSettings()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let icon = NSImage(systemSymbolName: "snowflake", accessibilityDescription: "Snowdrift")
        statusItem.button?.image = icon
        if icon == nil { statusItem.button?.title = "❄️" }

        mainMenu.delegate = self
        rebuildOverlays()
        buildMenu()
        startTimer()

        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    // MARK: Settings (remembered between launches)

    private func loadSettings() {
        let d = UserDefaults.standard
        d.register(defaults: [
            "intensity": Intensity.normal.rawValue,
            "windStrength": WindStrength.breeze.rawValue,
            "windDirection": WindDirection.shifting.rawValue,
            "piles": true,
            "pauseWhenFull": true,
            "maxPileHeight": 60.0,
            "autoSnowmobile": true,
        ])
        sim.intensity = Intensity(rawValue: d.integer(forKey: "intensity")) ?? .normal
        sim.windStrength = WindStrength(rawValue: d.integer(forKey: "windStrength")) ?? .breeze
        sim.windDirection = WindDirection(rawValue: d.integer(forKey: "windDirection")) ?? .shifting
        sim.pilesEnabled = d.bool(forKey: "piles")
        pauseWhenFull = d.bool(forKey: "pauseWhenFull")
        sim.maxPileHeight = CGFloat(min(max(d.double(forKey: "maxPileHeight"), 20), 120))
        sim.autoSnowmobile = d.bool(forKey: "autoSnowmobile")
    }

    private func saveSettings() {
        let d = UserDefaults.standard
        d.set(sim.intensity.rawValue, forKey: "intensity")
        d.set(sim.windStrength.rawValue, forKey: "windStrength")
        d.set(sim.windDirection.rawValue, forKey: "windDirection")
        d.set(sim.pilesEnabled, forKey: "piles")
        d.set(pauseWhenFull, forKey: "pauseWhenFull")
        d.set(Double(sim.maxPileHeight), forKey: "maxPileHeight")
        d.set(sim.autoSnowmobile, forKey: "autoSnowmobile")
    }

    // MARK: Overlay windows (one transparent, click-through window per screen)

    private func rebuildOverlays() {
        overlays.forEach { $0.orderOut(nil) }
        overlays.removeAll()

        sim.setScreens(NSScreen.screens)
        sim.reseed()

        for screen in NSScreen.screens {
            // A non-activating panel: clicking the snow pile never steals focus from your app.
            let w = NSPanel(contentRect: screen.frame,
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.hidesOnDeactivate = false
            w.becomesKeyOnlyIfNeeded = true
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.ignoresMouseEvents = true          // clicks go straight through the snow (except on the bottom pile)
            w.level = .screenSaver               // above normal windows
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]

            let view = SnowView(frame: NSRect(origin: .zero, size: screen.frame.size),
                                sim: sim, origin: screen.frame.origin)
            view.onClick = { [weak self] point in self?.sim.sendSnowmobile(near: point) }
            w.contentView = view

            if enabled { w.orderFrontRegardless() }
            overlays.append(w)
        }
    }

    @objc private func screensChanged() { rebuildOverlays() }

    // MARK: Animation loop

    private func startTimer() {
        timer?.invalidate()
        lastTick = CACurrentMediaTime()
        // 30 frames a second is plenty for slow snow and halves the CPU use.
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 0.005
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let dt = min(CGFloat(now - lastTick), 0.05)
        lastTick = now

        // Looking up every window is one of the pricier calls, so only do it a few times a second.
        if now - lastWindowRefresh > 0.25 {
            lastWindowRefresh = now
            sim.refreshWindows(ownPID: ProcessInfo.processInfo.processIdentifier)
        }

        var hiddenEverywhere = pauseWhenFull && !sim.screenFilled.isEmpty
        for (i, w) in overlays.enumerated() {
            guard let view = w.contentView as? SnowView else { continue }
            let filled = pauseWhenFull && i < sim.screenFilled.count && sim.screenFilled[i]
            view.suppressed = filled
            if !filled {
                hiddenEverywhere = false
                view.needsDisplay = true
            }
        }

        // Only catch mouse clicks while the pointer is over the bottom snow pile.
        let hitFloor = sim.floorIndex(at: NSEvent.mouseLocation)
        for (i, w) in overlays.enumerated() {
            let shouldIgnore = (hitFloor != i)
            if w.ignoresMouseEvents != shouldIgnore { w.ignoresMouseEvents = shouldIgnore }
        }

        // If every screen is covered by windows there's nothing to see, so skip the work.
        if !hiddenEverywhere { sim.step(dt) }
    }

    // MARK: Menu

    private func buildMenu() {
        saveSettings()
        let menu = mainMenu
        menu.removeAllItems()

        menu.addItem(item(enabled ? "Turn Snow Off" : "Turn Snow On", #selector(toggleEnabled)))
        menu.addItem(.separator())

        for level in Intensity.allCases {
            let i = item(level.title, #selector(setIntensity(_:)))
            i.representedObject = level.rawValue
            i.state = (sim.intensity == level) ? .on : .off
            menu.addItem(i)
        }
        menu.addItem(.separator())

        // Wind submenu
        let wind = NSMenu()
        wind.addItem(header("Strength"))
        for s in WindStrength.allCases {
            let i = item(s.title, #selector(setWindStrength(_:)))
            i.representedObject = s.rawValue
            i.state = (sim.windStrength == s) ? .on : .off
            wind.addItem(i)
        }
        wind.addItem(.separator())
        wind.addItem(header("Direction"))
        for d in WindDirection.allCases {
            let i = item(d.title, #selector(setWindDirection(_:)))
            i.representedObject = d.rawValue
            i.state = (sim.windDirection == d) ? .on : .off
            wind.addItem(i)
        }
        let windItem = NSMenuItem(title: "Wind", action: nil, keyEquivalent: "")
        windItem.submenu = wind
        menu.addItem(windItem)
        menu.addItem(.separator())

        let piles = item("Snow Piles Up on Windows", #selector(togglePiles))
        piles.state = sim.pilesEnabled ? .on : .off
        menu.addItem(piles)

        let full = item("Hide Snow When Windows Fill the Screen", #selector(togglePauseWhenFull))
        full.state = pauseWhenFull ? .on : .off
        menu.addItem(full)

        menu.addItem(heightSliderItem())

        let auto = item("Snowmobile Comes When Pile Is Full", #selector(toggleAutoSnowmobile))
        auto.state = sim.autoSnowmobile ? .on : .off
        menu.addItem(auto)
        menu.addItem(item("Send the Snowmobile", #selector(sendSnowmobile)))
        menu.addItem(item("Clear Snow", #selector(clearSnow)))
        menu.addItem(.separator())

        let login = item("Launch at Login", #selector(toggleLogin))
        login.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        menu.addItem(login)
        menu.addItem(item("Quit Snowdrift", #selector(quit), key: "q"))

        if statusItem.menu !== menu { statusItem.menu = menu }
    }

    /// The menu is rebuilt every time it opens, so the slider always starts fresh.
    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === mainMenu { buildMenu() }
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        return i
    }

    private func header(_ title: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        i.isEnabled = false
        return i
    }

    @objc private func toggleEnabled() {
        enabled.toggle()
        if enabled {
            overlays.forEach { $0.orderFrontRegardless() }
            startTimer()
        } else {
            timer?.invalidate()
            timer = nil
            overlays.forEach { $0.orderOut(nil) }
        }
        buildMenu()
    }

    @objc private func setIntensity(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? Int, let level = Intensity(rawValue: raw) {
            sim.intensity = level
            buildMenu()
        }
    }

    @objc private func setWindStrength(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? Int, let s = WindStrength(rawValue: raw) {
            sim.windStrength = s
            buildMenu()
        }
    }

    @objc private func setWindDirection(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? Int, let d = WindDirection(rawValue: raw) {
            sim.windDirection = d
            buildMenu()
        }
    }

    @objc private func togglePiles() {
        sim.pilesEnabled.toggle()
        if !sim.pilesEnabled { sim.clearSnow() }
        buildMenu()
    }

    @objc private func togglePauseWhenFull() {
        pauseWhenFull.toggle()
        buildMenu()
    }

    /// A slider right in the menu for the max height of the bottom pile.
    private func heightSliderItem() -> NSMenuItem {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 48))

        heightLabel = NSTextField(labelWithString: "Max Snow Height: \(Int(sim.maxPileHeight))")
        heightLabel.font = NSFont.menuFont(ofSize: 13)
        heightLabel.frame = NSRect(x: 18, y: 27, width: 204, height: 17)

        let slider = NSSlider(value: Double(sim.maxPileHeight), minValue: 20, maxValue: 120,
                              target: self, action: #selector(heightChanged(_:)))
        slider.frame = NSRect(x: 18, y: 5, width: 204, height: 20)
        slider.isEnabled = true
        slider.isContinuous = true

        container.addSubview(heightLabel)
        container.addSubview(slider)

        let item = NSMenuItem()
        item.view = container
        item.isEnabled = true
        return item
    }

    @objc private func heightChanged(_ sender: NSSlider) {
        // Don't rebuild the menu here: that would kill the slider while it's being dragged.
        sim.maxPileHeight = CGFloat(sender.doubleValue.rounded())
        heightLabel.stringValue = "Max Snow Height: \(Int(sim.maxPileHeight))"
        UserDefaults.standard.set(Double(sim.maxPileHeight), forKey: "maxPileHeight")
    }

    @objc private func toggleAutoSnowmobile() {
        sim.autoSnowmobile.toggle()
        buildMenu()
    }

    @objc private func clearSnow() { sim.clearSnow() }

    @objc private func sendSnowmobile() {
        for i in sim.floors.indices { sim.sendSnowmobile(floorIndex: i, fromRight: true) }
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSSound.beep()   // usually means it isn't running as a bundled .app
        }
        buildMenu()
    }

    @objc private func quit() { NSApp.terminate(nil) }
}
