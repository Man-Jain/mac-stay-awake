import AppKit
import Combine
import SwiftUI

@main
struct StayAwakeMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let engine = StayAwakeEngine()
    private var statusItem: NSStatusItem!
    private var panel: FloatingHUDPanel?
    private var isPinned: Bool = false
    private var hasPositionedOnce = false
    private var clickMonitor: Any?
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        setupPanel()
        observeEngineChanges()

        // Show the sleek rounded HUD on launch so opening the app gives immediate UI feedback
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            self?.showPanel()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let clickMonitor {
            NSEvent.removeMonitor(clickMonitor)
        }
        engine.shutdownCleanup()
    }

    // MARK: - Status Item
    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(statusItemClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        updateStatusBarAppearance()
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePanel()
            return
        }

        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showContextMenu()
        } else {
            togglePanel()
        }
    }

    private func showContextMenu() {
        let menu = NSMenu()
        let toggleItem = NSMenuItem(
            title: engine.isActive ? "Stop Stay Awake" : "Start Stay Awake",
            action: #selector(menuToggle),
            keyEquivalent: ""
        )
        toggleItem.target = self
        menu.addItem(toggleItem)

        if !engine.isActive {
            let start30 = NSMenuItem(title: "Keep Awake for 30 Minutes", action: #selector(menuStart30), keyEquivalent: "")
            start30.target = self
            menu.addItem(start30)

            let start60 = NSMenuItem(title: "Keep Awake for 1 Hour", action: #selector(menuStart60), keyEquivalent: "")
            start60.target = self
            menu.addItem(start60)
        }

        menu.addItem(.separator())

        let openItem = NSMenuItem(title: "Open Control Center", action: #selector(menuOpenHUD), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit Stay Awake", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func menuToggle() { engine.toggleSession() }
    @objc private func menuStart30() { engine.startWithPreset(mode: .standard, minutes: 30) }
    @objc private func menuStart60() { engine.startWithPreset(mode: .standard, minutes: 60) }
    @objc private func menuOpenHUD() { showPanel() }
    @objc private func menuQuit() { quitApp() }

    private func updateStatusBarAppearance() {
        guard let button = statusItem.button else { return }

        let symbolName: String
        if engine.isActive {
            switch engine.activeMode {
            case .standard: symbolName = "cup.and.saucer.fill"
            case .liddown: symbolName = "macbook"
            case .remotemode: symbolName = "antenna.radiowaves.left.and.right"
            }
        } else {
            symbolName = "cup.and.saucer"
        }

        let config = NSImage.SymbolConfiguration(pointSize: 13.5, weight: engine.isActive ? .semibold : .regular)
        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Stay Awake")?
            .withSymbolConfiguration(config)
        image?.isTemplate = true
        button.image = image

        if engine.isActive, let countdown = engine.shortMenuBarCountdown {
            button.title = " \(countdown)"
            button.imagePosition = .imageLeading
        } else {
            button.title = ""
            button.imagePosition = .imageOnly
        }
    }

    private func observeEngineChanges() {
        Publishers.CombineLatest3(
            engine.$isActive,
            engine.$activeMode,
            engine.$remainingSeconds
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _, _, _ in
            self?.updateStatusBarAppearance()
        }
        .store(in: &cancellables)
    }

    // MARK: - Floating Rounded Panel
    private func setupPanel() {
        let pinnedBinding = Binding<Bool>(
            get: { [weak self] in self?.isPinned ?? false },
            set: { [weak self] newValue in
                self?.isPinned = newValue
                self?.panel?.hidesOnDeactivate = false
            }
        )

        let rootView = ControlCenterView(
            engine: engine,
            isPinned: pinnedBinding,
            onResize: { [weak self] newSize in
                guard let self, let panel = self.panel, panel.isVisible else { return }
                panel.resizeKeepingTopAnchored(to: newSize)
            },
            onClose: { [weak self] in self?.hidePanel() },
            onQuit: { [weak self] in self?.quitApp() }
        )

        let hud = FloatingHUDPanel(rootView: rootView)
        hud.delegate = self
        self.panel = hud

        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, let panel = self.panel, panel.isVisible, !self.isPinned else { return }
            let mouseLoc = NSEvent.mouseLocation
            if !panel.frame.contains(mouseLoc) {
                // Avoid instant re-toggle flicker if clicking directly on our own status bar button
                if let btn = self.statusItem.button, let btnWin = btn.window {
                    let btnScreenFrame = btnWin.convertToScreen(btn.convert(btn.bounds, to: nil))
                    if btnScreenFrame.contains(mouseLoc) {
                        return
                    }
                }
                self.hidePanel()
            }
        }
    }

    private func togglePanel() {
        guard let panel else { return }
        if panel.isVisible {
            hidePanel()
        } else {
            showPanel()
        }
    }

    private func showPanel() {
        guard let panel else { return }

        // Size to fit SwiftUI content cleanly
        if let contentView = panel.contentView {
            let fitting = contentView.fittingSize
            if fitting.width > 100 && fitting.height > 100 {
                panel.setContentSize(fitting)
            }
        }

        if !hasPositionedOnce || !isPinned {
            positionPanelNearStatusItem(panel)
            hasPositionedOnce = true
        }

        NSApp.activate(ignoringOtherApps: true)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1.0
        }

        Task { await engine.refreshAll() }
    }

    private func hidePanel() {
        guard let panel, panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.14
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak panel] in
            panel?.orderOut(nil)
        })
    }

    private func positionPanelNearStatusItem(_ panel: NSPanel) {
        let panelSize = panel.frame.size
        let screen = statusItem.button?.window?.screen ?? NSScreen.main ?? NSScreen.screens.first
        guard let visibleFrame = screen?.visibleFrame else { return }

        var originX = visibleFrame.maxX - panelSize.width - 14
        var originY = visibleFrame.maxY - panelSize.height - 8

        if let button = statusItem.button, let btnWindow = button.window {
            let rectInWindow = button.convert(button.bounds, to: nil)
            let screenRect = btnWindow.convertToScreen(rectInWindow)
            if screenRect.width > 0 {
                originX = screenRect.midX - (panelSize.width / 2)
                originY = screenRect.minY - panelSize.height - 8
            }
        }

        // Clamp within visible screen bounds
        originX = max(visibleFrame.minX + 10, min(originX, visibleFrame.maxX - panelSize.width - 10))
        originY = max(visibleFrame.minY + 10, min(originY, visibleFrame.maxY - panelSize.height - 8))

        panel.setFrameOrigin(NSPoint(x: originX, y: originY))
    }

    private func quitApp() {
        Task { @MainActor in
            if engine.isActive {
                await engine.stopSession(quiet: true)
            }
            NSApp.terminate(nil)
        }
    }
}
