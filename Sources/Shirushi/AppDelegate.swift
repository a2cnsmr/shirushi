import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controllers: [EditorWindowController] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.build()
        openWindow()
        NSApp.activate()
        SpikeLog.log("起動。accessBehavior = \(SpikeLog.accessBehavior)")
    }

    /// 最後の1枚を閉じてもアプリは終了しない（SPEC 5.1 仮決め）
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { openWindow() }
        return true
    }

    @discardableResult
    func openWindow() -> EditorWindowController {
        let wc = EditorWindowController()
        controllers.append(wc)
        wc.onClose = { [weak self, weak wc] in self?.controllers.removeAll { $0 === wc } }
        if let last = controllers.dropLast().last?.window {
            wc.window?.setFrameTopLeftPoint(NSPoint(x: last.frame.minX + 24, y: last.frame.maxY - 24))
        } else {
            wc.window?.center()
        }
        wc.showWindow(nil)
        return wc
    }

    /// Cmd+N（SPEC 5.7）
    @objc func newDocument(_ sender: Any?) { openWindow() }

    /// ウィンドウがない時の Cmd+O
    @objc func openDocument(_ sender: Any?) { openWindow().openDocument(sender) }
}

enum MainMenu {
    static func build() -> NSMenu {
        let main = NSMenu()

        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Shirushi について", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Shirushi を隠す", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Shirushi を終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        add(appMenu, title: "Shirushi", to: main)

        let file = NSMenu(title: "ファイル")
        file.addItem(withTitle: "新規ウィンドウ", action: #selector(AppDelegate.newDocument(_:)), keyEquivalent: "n")
        file.addItem(withTitle: "開く…", action: #selector(AppDelegate.openDocument(_:)), keyEquivalent: "o")
        file.addItem(.separator())
        file.addItem(withTitle: "閉じる", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        add(file, title: "ファイル", to: main)

        let edit = NSMenu(title: "編集")
        edit.addItem(withTitle: "取り消す", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "やり直す", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "カット", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "コピー", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        let copyImage = edit.addItem(withTitle: "画像全体をコピー", action: #selector(EditorWindowController.copyImage(_:)), keyEquivalent: "c")
        copyImage.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(withTitle: "ペースト", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "削除", action: #selector(NSText.delete(_:)), keyEquivalent: "")
        edit.addItem(withTitle: "すべてを選択", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        add(edit, title: "編集", to: main)

        let window = NSMenu(title: "ウインドウ")
        window.addItem(withTitle: "しまう", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        add(window, title: "ウインドウ", to: main)
        NSApp.windowsMenu = window
        return main
    }

    private static func add(_ menu: NSMenu, title: String, to main: NSMenu) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        main.addItem(item)
    }
}

/// スパイク用の記録。ウィンドウ下部と標準エラーに出す。
enum SpikeLog {
    static var accessBehavior: String {
        switch NSPasteboard.general.accessBehavior {
        case .default: "default（まだ確認が一度も出ていない）"
        case .ask: "ask（確認が出たことがある）"
        case .alwaysAllow: "alwaysAllow"
        case .alwaysDeny: "alwaysDeny"
        @unknown default: "unknown"
        }
    }

    static func log(_ s: String) {
        let line = "[\(Date().formatted(date: .omitted, time: .standard))] \(s)"
        FileHandle.standardError.write((line + "\n").data(using: .utf8)!)
        NotificationCenter.default.post(name: .spikeLog, object: line)
    }
}

extension Notification.Name { static let spikeLog = Notification.Name("ShirushiSpikeLog") }
