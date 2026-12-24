import AppKit
import SwiftUI

/// A full-width native button. AppKit handles the click directly, including the
/// first click while another app still has the keyboard.
struct PanelButton: NSViewRepresentable {
    let title: String
    let symbol: String
    /// Menu buttons act on mouse down, like every Mac menu.
    var opensMenu = false
    let action: (NSView) -> Void

    final class Button: NSButton {
        var handler: (NSView) -> Void = { _ in }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        @objc func run() {
            handler(self)
        }
    }

    func makeNSView(context: Context) -> Button {
        let button = Button()
        button.bezelStyle = .regularSquare
        button.setButtonType(.momentaryPushIn)
        button.imagePosition = .imageLeading
        button.imageHugsTitle = true
        button.controlSize = .large
        button.target = button
        button.action = #selector(Button.run)
        button.title = title
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        if opensMenu {
            button.sendAction(on: .leftMouseDown)
        }
        return button
    }

    func updateNSView(_ button: Button, context: Context) {
        button.handler = action
    }
}

/// The settings menu, built fresh each time it opens.
final class SettingsMenu: NSObject {
    private let model: PanelModel
    private(set) var isOpen = false

    init(model: PanelModel) {
        self.model = model
    }

    func makeMenu() -> NSMenu {
        let menu = NSMenu()

        let layout = NSMenu()
        for mode in DisplayMode.allCases {
            layout.addItem(item(mode.title, #selector(chooseDisplayMode), value: mode.rawValue, isOn: mode == model.displayMode))
        }
        menu.addItem(withTitle: "Menu Bar Layout", action: nil, keyEquivalent: "").submenu = layout

        let speed = NSMenu()
        for preset in RefreshPreset.allCases {
            speed.addItem(item("\(preset.title) (\(preset.detail))", #selector(chooseRefreshPreset), value: preset.rawValue, isOn: preset == model.refreshPreset))
        }
        menu.addItem(withTitle: "Refresh Speed", action: nil, keyEquivalent: "").submenu = speed

        let history = NSMenu()
        for length in HistoryLength.allCases {
            history.addItem(item(length.title, #selector(chooseHistoryLength), value: length.rawValue, isOn: length == model.history.length))
        }
        menu.addItem(withTitle: "Graph History", action: nil, keyEquivalent: "").submenu = history

        menu.addItem(item("Open at Login", #selector(toggleOpensAtLogin), isOn: model.opensAtLogin))
        menu.addItem(.separator())
        menu.addItem(item("Quit ResourceBar", #selector(quit)))
        return menu
    }

    func show(from view: NSView) {
        let below = NSPoint(x: 0, y: view.isFlipped ? view.bounds.maxY + 4 : -4)
        isOpen = true
        makeMenu().popUp(positioning: nil, at: below, in: view)
        isOpen = false
    }

    private func item(_ title: String, _ action: Selector, value: Any? = nil, isOn: Bool = false) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = value
        item.state = isOn ? .on : .off
        return item
    }

    @objc private func chooseDisplayMode(_ sender: NSMenuItem) {
        if let mode = (sender.representedObject as? String).flatMap(DisplayMode.init) {
            model.setDisplayMode(mode)
        }
    }

    @objc private func chooseRefreshPreset(_ sender: NSMenuItem) {
        if let preset = (sender.representedObject as? String).flatMap(RefreshPreset.init) {
            model.setRefreshPreset(preset)
        }
    }

    @objc private func chooseHistoryLength(_ sender: NSMenuItem) {
        if let length = (sender.representedObject as? Int).flatMap(HistoryLength.init) {
            model.setHistoryLength(length)
        }
    }

    @objc private func toggleOpensAtLogin() {
        model.setOpensAtLogin(!model.opensAtLogin)
    }

    @objc private func quit() {
        model.quit()
    }
}
