import AppKit
import SwiftUI
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var viewModel: QuotaViewModel!
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        viewModel = QuotaViewModel()

        let hosting = NSHostingController(
            rootView: FloatingQuotaView(
                vm: viewModel,
                onClose: { [weak self] in
                    self?.popover.performClose(nil)
                },
                onQuit: {
                    NSApp.terminate(nil)
                }
            )
        )
        if #available(macOS 13.0, *) {
            hosting.sizingOptions = [.preferredContentSize]
        }

        popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = hosting

        setupStatusItem()
        bindMenuBarTitle()
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let btn = statusItem.button {
            btn.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            btn.image = nil
            btn.action = #selector(handleStatusClick(_:))
            btn.target = self
            btn.sendAction(on: [.leftMouseUp, .rightMouseUp])
            btn.title = viewModel.menuBarTitle
            btn.toolTip = viewModel.menuBarTooltip
        }
    }

    private func bindMenuBarTitle() {
        Publishers.CombineLatest3(viewModel.$codex, viewModel.$antigravity, viewModel.$now)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _, _ in
                guard let self = self, let btn = self.statusItem.button else { return }
                let title = self.viewModel.menuBarTitle
                if btn.title != title {
                    btn.title = title
                }
                btn.toolTip = self.viewModel.menuBarTooltip
            }
            .store(in: &cancellables)
    }

    @objc private func handleStatusClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePopover(sender)
            return
        }
        if event.type == .rightMouseUp {
            showContextMenu(sender)
        } else {
            togglePopover(sender)
        }
    }

    private func togglePopover(_ sender: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(sender)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func showContextMenu(_ sender: NSStatusBarButton) {
        let menu = NSMenu()
        menu.addItem(withTitle: "立即刷新", action: #selector(refreshNow), keyEquivalent: "r")
        menu.addItem(withTitle: "打开配置目录 (~/.quota-float)", action: #selector(openConfigDir), keyEquivalent: "")
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "退出 QuotaFloat", action: #selector(quitApp), keyEquivalent: "q")
        statusItem.menu = menu
        sender.performClick(nil)
        statusItem.menu = nil
    }

    @MainActor @objc private func refreshNow() {
        viewModel.refresh()
    }

    @objc private func openConfigDir() {
        let dir = ConfigStore.shared.configDir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

// Entry point
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
