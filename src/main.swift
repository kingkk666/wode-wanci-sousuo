import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {

    private var mainWC: MainWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        let wc = MainWindowController()
        mainWC = wc
        wc.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        wc.window?.makeKeyAndOrderFront(nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }

    // MARK: - 菜单
    private func buildMenu() {
        let mainMenu = NSMenu()

        // App 菜单
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appItem.submenu = appMenu
        let appName = "我的万磁搜索"
        appMenu.addItem(withTitle: "关于 \(appName)",
                        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
                        keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "搜索源管理…", action: #selector(openSources), keyEquivalent: ",")
            .target = self
        appMenu.addItem(withTitle: "添加源链接…", action: #selector(addSource), keyEquivalent: "n")
            .target = self
        appMenu.addItem(withTitle: "检查源地址更新", action: #selector(checkUpdate), keyEquivalent: "u")
            .target = self
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "隐藏 \(appName)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "退出 \(appName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        // 编辑菜单（让复制/粘贴/全选生效）
        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "编辑")
        editItem.submenu = editMenu
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        // 中文站菜单（浏览器直达）
        let cnItem = NSMenuItem()
        mainMenu.addItem(cnItem)
        let cnMenu = NSMenu(title: "中文站")
        cnItem.submenu = cnMenu
        var lastCat = ""
        for site in ChineseSites.all {
            if site.cat != lastCat {
                if !lastCat.isEmpty { cnMenu.addItem(NSMenuItem.separator()) }
                let header = NSMenuItem(title: "—— \(site.cat) ——", action: nil, keyEquivalent: "")
                header.isEnabled = false
                cnMenu.addItem(header)
                lastCat = site.cat
            }
            let mi = NSMenuItem(title: site.name,
                                action: #selector(MainWindowController.openChineseSite(_:)),
                                keyEquivalent: "")
            mi.target = nil                       // 走 responder chain 到主窗口
            mi.representedObject = "\(site.name)|\(site.template)"
            cnMenu.addItem(mi)
        }

        // 浏览菜单（翻页快捷键）
        let browseItem = NSMenuItem()
        mainMenu.addItem(browseItem)
        let browseMenu = NSMenu(title: "浏览")
        browseItem.submenu = browseMenu
        let prevItem = NSMenuItem(title: "上一页",
                                  action: #selector(MainWindowController.goPrevPage), keyEquivalent: "[")
        prevItem.target = nil
        browseMenu.addItem(prevItem)
        let nextItem = NSMenuItem(title: "下一页",
                                  action: #selector(MainWindowController.goNextPage), keyEquivalent: "]")
        nextItem.target = nil
        browseMenu.addItem(nextItem)

        // 窗口菜单
        let winItem = NSMenuItem()
        mainMenu.addItem(winItem)
        let winMenu = NSMenu(title: "窗口")
        winItem.submenu = winMenu
        winMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.miniaturize(_:)), keyEquivalent: "m")
        winMenu.addItem(withTitle: "缩放", action: #selector(NSWindow.zoom(_:)), keyEquivalent: "")
        NSApp.windowsMenu = winMenu

        NSApp.mainMenu = mainMenu
    }

    @objc private func openSources() {
        NSApp.sendAction(#selector(MainWindowController.openSourceEditor), to: nil, from: nil)
    }

    @objc private func addSource() {
        NSApp.sendAction(#selector(MainWindowController.openAddSource), to: nil, from: nil)
    }

    @objc private func checkUpdate() {
        NSApp.sendAction(#selector(MainWindowController.checkSourceUpdate), to: nil, from: nil)
    }
}

// MARK: - 启动
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
