import AppKit
import ShirushiCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controllers: [EditorWindowController] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.build()
        let first = openWindow()
        NSApp.activate()
        #if DEBUG
        DebugSnapshot.runIfRequested(window: first)
        #endif
    }

    /// 最後の1枚を閉じてもアプリは終了しない（SPEC 5.1 仮決め）
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { openWindow() }
        return true
    }

    /// コピーも保存もしていないウィンドウがあれば、終了前に確認する（SPEC 5.7）
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // 入力中の文字も変更として数える
        controllers.forEach { $0.model.finishPendingEdits?() }
        let dirty = controllers.filter { $0.model.hasUnexportedChanges }
        guard !dirty.isEmpty else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "\(dirty.count) 個のウィンドウに、コピーも保存もしていない描き込みがあります"
        alert.informativeText = "終了すると、これらの描き込みは失われます。"
        alert.addButton(withTitle: "終了")
        alert.addButton(withTitle: "キャンセル")
        alert.buttons.first?.hasDestructiveAction = true
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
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

    /// Cmd+N（SPEC 5.1）
    @objc func newDocument(_ sender: Any?) { openWindow() }

    /// ウィンドウがない時の Cmd+O
    @objc func openDocument(_ sender: Any?) { openWindow().openDocument(sender) }

    // MARK: - アップデートの確認（SPEC 5.11）

    private var checkingForUpdates = false

    /// メニューから選んだ時だけ、GitHub の最新の正式版と比べる（自動では確認しない）
    @objc func checkForUpdates(_ sender: Any?) {
        guard !checkingForUpdates else { return }
        checkingForUpdates = true
        let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        Task { @MainActor in
            defer { checkingForUpdates = false }
            let alert = NSAlert()
            do {
                switch try await UpdateChecker.check(current: current) {
                case .newer(let latest):
                    alert.messageText = "新しいバージョン \(latest.version) があります"
                    alert.informativeText = "今のバージョンは \(current ?? "?") です。リリースのページからダウンロードできます。"
                    alert.addButton(withTitle: "リリースのページを開く")
                    alert.addButton(withTitle: "閉じる")
                    NSApp.activate()
                    if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(latest.pageURL) }
                    return
                case .upToDate(let latest):
                    alert.messageText = "最新のバージョンです"
                    alert.informativeText = "今のバージョンは \(current ?? "?") です（公開中の最新の正式版は \(latest.version)）。"
                case .noRelease:
                    alert.messageText = "公開中の正式版はまだありません"
                    alert.informativeText = "今のバージョンは \(current ?? "?") です。"
                }
            } catch UpdateCheckError.unknownCurrentVersion {
                alert.alertStyle = .warning
                alert.messageText = "アップデートを確認できませんでした"
                alert.informativeText = "このアプリのバージョンが分かりません。"
            } catch {
                alert.alertStyle = .warning
                alert.messageText = "アップデートを確認できませんでした"
                alert.informativeText = "GitHub に接続できませんでした。ネットワークの接続を確かめて、もう一度お試しください。"
            }
            alert.addButton(withTitle: "OK")
            NSApp.activate()
            alert.runModal()
        }
    }

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action == #selector(checkForUpdates(_:)) ? !checkingForUpdates : true
    }

    /// Finder からファイルを開く・Dock にドロップする
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            let wc = controllers.first { $0.model.document == nil } ?? openWindow()
            wc.load(fileURL: url)
        }
    }
}

enum MainMenu {
    static func build() -> NSMenu {
        let main = NSMenu()

        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Shirushi について", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(withTitle: "アップデートを確認…", action: #selector(AppDelegate.checkForUpdates(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Shirushi を隠す", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let others = appMenu.addItem(withTitle: "ほかを隠す", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Shirushi を終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        add(appMenu, title: "Shirushi", to: main)

        let file = NSMenu(title: "ファイル")
        file.addItem(withTitle: "新規ウィンドウ", action: #selector(AppDelegate.newDocument(_:)), keyEquivalent: "n")
        file.addItem(withTitle: "開く…", action: #selector(AppDelegate.openDocument(_:)), keyEquivalent: "o")
        file.addItem(.separator())
        file.addItem(withTitle: "閉じる", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        file.addItem(withTitle: "保存", action: #selector(EditorWindowController.saveDocument(_:)), keyEquivalent: "s")
        let saveAs = file.addItem(withTitle: "別名で保存…", action: #selector(EditorWindowController.saveDocumentAs(_:)), keyEquivalent: "s")
        saveAs.keyEquivalentModifierMask = [.command, .shift]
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

        let format = NSMenu(title: "フォーマット")
        let font = NSMenu(title: "フォント")
        font.addItem(withTitle: "フォントを表示", action: #selector(EditorWindowController.showFontPanel(_:)), keyEquivalent: "t")
        font.addItem(withTitle: "標準のフォントに戻す", action: #selector(EditorWindowController.useStandardFont(_:)), keyEquivalent: "")
        add(font, title: "フォント", to: format)
        add(format, title: "フォーマット", to: main)

        let view = NSMenu(title: "表示")
        view.addItem(withTitle: "拡大", action: #selector(EditorWindowController.zoomIn(_:)), keyEquivalent: "+")
        view.addItem(withTitle: "縮小", action: #selector(EditorWindowController.zoomOut(_:)), keyEquivalent: "-")
        view.addItem(withTitle: "実際のサイズ", action: #selector(EditorWindowController.zoomActualSize(_:)), keyEquivalent: "0")
        view.addItem(withTitle: "ウインドウに合わせる", action: #selector(EditorWindowController.zoomToFit(_:)), keyEquivalent: "9")
        add(view, title: "表示", to: main)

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
