import AppKit

/// 支持触控板横向滑动翻页的滚动视图
final class PagingScrollView: NSScrollView {
    var onPageNext: (() -> Void)?
    var onPagePrev: (() -> Void)?
    private var lastTrigger: TimeInterval = 0

    override func scrollWheel(with event: NSEvent) {
        let dx = event.scrollingDeltaX
        let dy = event.scrollingDeltaY
        // 横向为主、幅度够大 → 当翻页手势
        if abs(dx) > abs(dy) * 1.5, abs(dx) > 15 {
            let now = Date().timeIntervalSince1970
            if now - lastTrigger > 0.7 {          // 防止一次滑动触发多次
                lastTrigger = now
                if dx < 0 { onPageNext?() } else { onPagePrev?() }
            }
            return                                 // 不交给表格横向滚动
        }
        super.scrollWheel(with: event)
    }
}

/// 主窗口：搜索框 + 结果表格 + 状态栏
final class MainWindowController: NSWindowController,
                                  NSTableViewDataSource, NSTableViewDelegate,
                                  NSSearchFieldDelegate {

    // MARK: - 视图
    private let searchField = NSSearchField()
    private let categoryPop = NSPopUpButton()
    private let searchBtn = NSButton()
    private let tableView = NSTableView()
    private let scrollView = PagingScrollView()
    private let statusLabel = NSTextField(labelWithString: "正在检查搜索源…")
    private let spinner = NSProgressIndicator()
    private let copyBtn = NSButton()
    private let openBtn = NSButton()
    private let sourceBtn = NSButton()
    private let healthBtn = NSButton()
    private let prevBtn = NSButton()
    private let nextBtn = NSButton()
    private let pageLabel = NSTextField(labelWithString: "第 1 页")

    // MARK: - 数据
    private var torrents: [Torrent] = []
    private var healthStatus: [UUID: Bool] = [:]
    private var currentQuery = ""
    private var currentCategory = "0"
    private var currentPage = 1
    private var isSearching = false
    // 并发搜索状态
    private var magResults: [Torrent] = []
    private var webResults: [Torrent] = []
    private var magOkSources: [String] = []
    private var webOkSources: [String] = []
    private var magFailures: [String] = []
    private var pendingTasks = 0
    private var hasSearched = false
    private var sourceEditor: SourceEditorController?
    private var addSheet: AddSourceSheet?

    // MARK: - 构造
    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 980, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        window.title = "我的万磁搜索"
        window.minSize = NSSize(width: 720, height: 420)
        window.center()
        window.setFrameAutosaveName("WanCiMainWindow")
        self.init(window: window)
        buildUI()
        window.delegate = self
        runHealthCheck()
        scheduleAutoUpdate()
    }

    // MARK: - 自动更新源地址
    private func scheduleAutoUpdate() {
        guard AppSettings.shared.autoUpdateSources else {
            dbg("自动更新已关闭")
            return
        }
        // 24 小时内更新过就跳过
        if let last = AppSettings.shared.lastUpdateTime,
           Date().timeIntervalSince(last) < 86400 {
            dbg("距上次自动更新不足 24 小时，跳过（上次：\(AppSettings.shared.lastUpdateText)）")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            self?.runSourceUpdate(silent: true)
        }
    }

    @objc func checkSourceUpdate() { runSourceUpdate(silent: false) }

    private func runSourceUpdate(silent: Bool) {
        if !silent {
            spinner.startAnimation(nil)
            statusLabel.stringValue = "正在检查源地址更新…"
            statusLabel.textColor = .secondaryLabelColor
        }
        SourceUpdater.shared.run { [weak self] result in
            guard let self = self else { return }
            self.spinner.stopAnimation(nil)
            self.dbg("源更新: \(result.message)")
            if !result.updated.isEmpty {
                self.statusLabel.stringValue = result.message
                self.statusLabel.textColor = .systemGreen
                self.runHealthCheck()
            } else if !silent {
                self.statusLabel.stringValue = result.message
                self.statusLabel.textColor = .secondaryLabelColor
            }
        }
    }

    // MARK: - 添加源链接
    @objc func openAddSource() {
        guard AppSettings.shared.allowCustomSources else {
            statusLabel.stringValue = "「允许添加自定义源」已在设置里关闭"
            statusLabel.textColor = .systemOrange
            NSSound.beep()
            return
        }
        guard let w = window, addSheet == nil else { return }
        let sheet = AddSourceSheet()
        addSheet = sheet
        sheet.onAdded = { [weak self] in
            self?.addSheet = nil
            self?.statusLabel.stringValue = "已添加新的搜索源，正在重新检测…"
            self?.statusLabel.textColor = .systemGreen
            self?.runHealthCheck()
        }
        w.beginSheet(sheet.window!) { [weak self] _ in self?.addSheet = nil }
    }

    // MARK: - 搭界面
    private func buildUI() {
        guard let content = window?.contentView else { return }
        content.wantsLayer = true

        // —— 搜索框
        searchField.placeholderString = "输入关键词，回车搜索"
        searchField.font = NSFont.systemFont(ofSize: 14)
        searchField.delegate = self
        searchField.target = self
        searchField.action = #selector(doSearch)
        searchField.sendsSearchStringImmediately = false
        searchField.translatesAutoresizingMaskIntoConstraints = false

        // —— 分类
        categoryPop.translatesAutoresizingMaskIntoConstraints = false
        for c in CategoryOption.all { categoryPop.addItem(withTitle: c.title) }
        categoryPop.selectItem(at: 0)
        categoryPop.font = NSFont.systemFont(ofSize: 13)

        // —— 搜索按钮
        styleButton(searchBtn, title: "搜索", action: #selector(doSearch))
        searchBtn.keyEquivalent = "\r"

        // —— 表格
        setupTable()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        // —— 左右滑动手势：触控板横向滑动翻页（在 PagingScrollView 里实现）
        scrollView.onPageNext = { [weak self] in self?.goNextPage() }
        scrollView.onPagePrev = { [weak self] in self?.goPrevPage() }

        // —— 状态栏控件
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = NSFont.systemFont(ofSize: 12)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        styleButton(copyBtn, title: "复制磁力", action: #selector(copySelected))
        styleButton(openBtn, title: "打开链接", action: #selector(openSelected))
        styleButton(healthBtn, title: "检测源", action: #selector(runHealthCheck))
        styleButton(sourceBtn, title: "源管理…", action: #selector(openSourceEditor))

        // —— 翻页控件
        prevBtn.title = "‹"
        nextBtn.title = "›"
        for b in [prevBtn, nextBtn] {
            b.bezelStyle = .rounded
            b.font = NSFont.systemFont(ofSize: 15, weight: .medium)
            b.translatesAutoresizingMaskIntoConstraints = false
            b.isEnabled = false
        }
        prevBtn.target = self;  prevBtn.action = #selector(goPrevPage)
        nextBtn.target = self;  nextBtn.action = #selector(goNextPage)
        prevBtn.toolTip = "上一页（或双指右滑）"
        nextBtn.toolTip = "下一页（或双指左滑）"
        pageLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        pageLabel.textColor = .secondaryLabelColor
        pageLabel.alignment = .center
        pageLabel.translatesAutoresizingMaskIntoConstraints = false

        // —— 布局
        let topBar = NSStackView(views: [searchField, categoryPop, searchBtn])
        topBar.orientation = .horizontal
        topBar.spacing = 8
        topBar.translatesAutoresizingMaskIntoConstraints = false

        let bottomBar = NSStackView(views: [spinner, statusLabel, pageLabel, prevBtn, nextBtn,
                                            healthBtn, openBtn, copyBtn, sourceBtn])
        bottomBar.orientation = .horizontal
        bottomBar.spacing = 8
        bottomBar.alignment = .centerY
        bottomBar.translatesAutoresizingMaskIntoConstraints = false

        content.addSubview(topBar)
        content.addSubview(scrollView)
        content.addSubview(bottomBar)

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            topBar.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            topBar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),

            categoryPop.widthAnchor.constraint(equalToConstant: 88),
            searchBtn.widthAnchor.constraint(equalToConstant: 64),

            scrollView.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 10),
            scrollView.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            scrollView.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            scrollView.bottomAnchor.constraint(equalTo: bottomBar.topAnchor, constant: -8),

            bottomBar.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            bottomBar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            bottomBar.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -10),
            bottomBar.heightAnchor.constraint(equalToConstant: 26),

            copyBtn.widthAnchor.constraint(equalToConstant: 84),
            openBtn.widthAnchor.constraint(equalToConstant: 84),
            healthBtn.widthAnchor.constraint(equalToConstant: 74),
            sourceBtn.widthAnchor.constraint(equalToConstant: 88),
            prevBtn.widthAnchor.constraint(equalToConstant: 32),
            nextBtn.widthAnchor.constraint(equalToConstant: 32),
            pageLabel.widthAnchor.constraint(equalToConstant: 62)
        ])
    }

    private func styleButton(_ b: NSButton, title: String, action: Selector) {
        b.title = title
        b.bezelStyle = .rounded
        b.target = self
        b.action = action
        b.font = NSFont.systemFont(ofSize: 12)
        b.translatesAutoresizingMaskIntoConstraints = false
    }

    private func setupTable() {
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = 26
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.style = .fullWidth
        tableView.allowsMultipleSelection = true
        tableView.target = self
        tableView.doubleAction = #selector(copySelected)
        tableView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        // 确保 documentView 有初始尺寸，否则行不渲染
        tableView.frame = NSRect(x: 0, y: 0, width: 940, height: 400)
        tableView.autoresizingMask = [.width]

        let cols: [(String, String, CGFloat)] = [
            ("name", "名称", 430),
            ("size", "大小", 82),
            ("seeders", "做种", 56),
            ("leechers", "下载", 56),
            ("category", "类型", 56),
            ("added", "日期", 74),
            ("source", "来源", 110)
        ]
        for (id, title, w) in cols {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            c.title = title
            c.width = w
            c.minWidth = 44
            if id == "name" { c.minWidth = 200 }
            if id == "size" || id == "added" || id == "source" { c.resizingMask = .userResizingMask }
            tableView.addTableColumn(c)
        }

        // 右键菜单
        let menu = NSMenu()
        menu.addItem(withTitle: "复制磁力链接", action: #selector(copySelected), keyEquivalent: "")
        menu.addItem(withTitle: "复制提取码", action: #selector(copyPanPassword), keyEquivalent: "")
        menu.addItem(withTitle: "用浏览器打开", action: #selector(openSelectedInBrowser), keyEquivalent: "")
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "复制名称", action: #selector(copyNames), keyEquivalent: "")
        tableView.menu = menu
    }

    // MARK: - 搜索
    @objc func doSearch() {
        let q = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { NSSound.beep(); return }
        currentQuery = q
        currentCategory = CategoryOption.all[max(0, categoryPop.indexOfSelectedItem)].cat
        performSearch(page: 1)
    }

    /// 统一搜索入口（page 为 1 时算新搜索）
    /// 同时并发：① 磁力源  ② 中文站（影视/剧集/音乐/其他）
    private func performSearch(page: Int) {
        guard !currentQuery.isEmpty, !isSearching else { return }
        let q = currentQuery
        let cat = currentCategory
        currentPage = page

        isSearching = true
        hasSearched = true
        spinner.startAnimation(nil)
        magResults = []
        webResults = []
        pendingTasks = 2

        let sources = SourceStore.shared.sources
        let enabledN = sources.filter { $0.enabled }.count
        let siteN = ChineseSites.all.filter { $0.template.contains("{query}") }.count
        statusLabel.stringValue = page > 1
            ? "正在加载第 \(page) 页（并发 \(enabledN) 个磁力源 + \(siteN) 个站点）…"
            : "并发搜索 \(enabledN) 个磁力源 + \(siteN) 个站点「\(q)」…"
        statusLabel.textColor = .secondaryLabelColor
        copyBtn.isEnabled = false
        openBtn.isEnabled = false
        pageLabel.stringValue = "第 \(page) 页"

        // ——— ① 磁力源
        SearchService.shared.search(query: q, category: cat, page: page, sources: sources,
                                    onPartial: { [weak self] partial in
            guard let self = self, self.isSearching else { return }
            self.magResults = partial
            self.mergeAndShow()
        }) { [weak self] outcome in
            guard let self = self else { return }
            self.magResults = outcome.torrents
            self.magFailures = outcome.failures
            self.magOkSources = outcome.okSources
            self.mergeAndShow()
            self.finishOneTask(q: q, page: page)
        }

        // ——— ② 中文站（影视下载 / 剧集动漫综艺 / 音乐歌曲 / 其他）
        let sites = ChineseSites.all.filter { $0.template.contains("{query}") }
        SearchService.shared.searchSites(query: q, page: page, sites: sites,
                                         onPartial: { [weak self] partial in
            guard let self = self, self.isSearching else { return }
            self.webResults = partial
            self.mergeAndShow()
        }) { [weak self] outcome in
            guard let self = self else { return }
            self.webResults = outcome.torrents
            self.webOkSources = outcome.okSources
            self.mergeAndShow()
            self.finishOneTask(q: q, page: page)
        }
    }

    /// 合并磁力 + 网页结果并刷新界面
    private func mergeAndShow() {
        let merged = SearchService.dedupe(magResults + webResults)
        torrents = merged
        tableView.reloadData()
        copyBtn.isEnabled = !merged.isEmpty
        openBtn.isEnabled = !merged.isEmpty
        let magN = merged.filter { !$0.isWebResult }.count
        let panN = merged.filter { $0.isPanResult }.count
        let webN = merged.filter { $0.isWebResult && !$0.isPanResult }.count
        if isSearching {
            statusLabel.textColor = .secondaryLabelColor
            statusLabel.stringValue = "已找到 \(merged.count) 条（磁力 \(magN) · 网盘 \(panN) · 网页 \(webN)），搜索中…"
        }
    }

    /// 两个并发任务都完成后收尾
    private func finishOneTask(q: String, page: Int) {
        pendingTasks -= 1
        guard pendingTasks <= 0 else { return }
        isSearching = false
        spinner.stopAnimation(nil)
        tableView.reloadData()
        if !torrents.isEmpty {
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            tableView.scrollRowToVisible(0)
        }
        copyBtn.isEnabled = !torrents.isEmpty
        openBtn.isEnabled = !torrents.isEmpty
        prevBtn.isEnabled = page > 1
        nextBtn.isEnabled = !torrents.isEmpty
        pageLabel.stringValue = "第 \(page) 页"

        let magN = torrents.filter { !$0.isWebResult }.count
        let panN = torrents.filter { $0.isPanResult }.count
        let webN = torrents.filter { $0.isWebResult && !$0.isPanResult }.count
        var msg = "找到 \(torrents.count) 条（磁力 \(magN) · 网盘 \(panN) · 网页 \(webN)）"
        if !magOkSources.isEmpty {
            msg += " · 磁力源: " + magOkSources.joined(separator: "、")
        }
        if !webOkSources.isEmpty {
            msg += " · 站点: " + webOkSources.prefix(5).joined(separator: "、")
            if webOkSources.count > 5 { msg += " 等 \(webOkSources.count) 个" }
        }
        if torrents.isEmpty {
            msg = magFailures.prefix(3).joined(separator: " / ")
            if SearchService.isChineseTitle(q) {
                msg = "中文关键词在英文源上搜不到·请在「源管理…」开启中文源，或开代理后重试"
            } else if page > 1 {
                msg = "第 \(page) 页没有结果，可能已经是最后一页了"
            } else if msg.isEmpty {
                msg = "没有结果，试试英文关键词"
            }
        }
        statusLabel.stringValue = msg
        statusLabel.textColor = torrents.isEmpty ? .systemOrange : .secondaryLabelColor
        dbg("search done: total=\(torrents.count) mag=\(magN) web=\(webN) rows=\(tableView.numberOfRows)")
    }

    /// 调试日志（仅 WANCI_DEBUG=1 时输出到 stderr）
    private func dbg(_ s: String) {
        guard ProcessInfo.processInfo.environment["WANCI_DEBUG"] == "1" else { return }
        FileHandle.standardError.write(Data((s + "\n").utf8))
    }

    // MARK: - 翻页
    @objc func goPrevPage() {
        guard currentPage > 1, !isSearching, !currentQuery.isEmpty else { return }
        performSearch(page: currentPage - 1)
    }

    @objc func goNextPage() {
        guard !isSearching, !torrents.isEmpty, !currentQuery.isEmpty else { return }
        performSearch(page: currentPage + 1)
    }

    @objc func handleSwipe(_ g: NSGestureRecognizer) {
        if g.state == .ended { goNextPage() }
    }

    // MARK: - 健康检查
    @objc func runHealthCheck() {
        statusLabel.stringValue = "正在检测搜索源可用性…"
        statusLabel.textColor = .secondaryLabelColor
        spinner.startAnimation(nil)
        SearchService.shared.checkHealth(sources: SourceStore.shared.sources.filter { $0.enabled }) { [weak self] status in
            guard let self = self else { return }
            self.spinner.stopAnimation(nil)
            self.healthStatus = status
            var okNames: [String] = []
            var badNames: [String] = []
            for s in SourceStore.shared.sources where s.enabled {
                let ok = status[s.id] ?? false
                SourceStore.shared.update(id: s.id) { $0.healthy = ok }
                if ok { okNames.append(s.name) } else { badNames.append(s.name) }
            }
            var msg = "可用源 \(okNames.count) 个"
            if !okNames.isEmpty { msg += "：" + okNames.joined(separator: "、") }
            if !badNames.isEmpty { msg += " ｜ 不可用：" + badNames.joined(separator: "、") }
            // 用户已经在看搜索结果时，不拿健康检查信息盖掉状态栏
            guard !self.hasSearched else { self.tableView.reloadData(); return }
            self.statusLabel.stringValue = msg
            self.statusLabel.textColor = okNames.isEmpty ? .systemRed : .secondaryLabelColor
            self.tableView.reloadData()
        }
    }

    // MARK: - 表格数据源
    func numberOfRows(in tableView: NSTableView) -> Int { torrents.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let colID = tableColumn?.identifier.rawValue, torrents.indices.contains(row) else { return nil }
        let t = torrents[row]
        let cellID = NSUserInterfaceItemIdentifier("cell_" + colID)
        let cell: NSTableCellView
        if let reused = tableView.makeView(withIdentifier: cellID, owner: self) as? NSTableCellView {
            cell = reused
        } else {
            cell = NSTableCellView()
            cell.identifier = cellID
            let tf = NSTextField(labelWithString: "")
            tf.font = NSFont.systemFont(ofSize: 12.5)
            tf.lineBreakMode = .byTruncatingTail
            tf.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(tf)
            cell.textField = tf
            NSLayoutConstraint.activate([
                tf.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                tf.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
        }

        let tf = cell.textField!
        tf.textColor = .labelColor
        tf.alignment = .left
        switch colID {
        case "name":
            tf.stringValue = t.name
            tf.toolTip = t.isPanResult ? t.panCopyText : t.name
        case "size":
            tf.stringValue = t.sizeText
            tf.alignment = .right
        case "seeders":
            tf.stringValue = t.seedersText
            tf.alignment = .right
            tf.textColor = t.seeders > 0 ? NSColor.systemGreen : NSColor.secondaryLabelColor
        case "leechers":
            tf.stringValue = "\(t.leechers)"
            tf.alignment = .right
            tf.textColor = .secondaryLabelColor
        case "category":
            tf.stringValue = t.categoryText
            tf.textColor = .secondaryLabelColor
        case "added":
            tf.stringValue = t.addedText
            tf.textColor = .secondaryLabelColor
        case "source":
            tf.stringValue = t.sourceText
            tf.textColor = t.isPanResult ? NSColor.systemBlue : .secondaryLabelColor
        default:
            tf.stringValue = ""
        }
        return cell
    }

    // MARK: - 选中行操作
    private var selectedTorrents: [Torrent] {
        let rows = tableView.selectedRowIndexes
        if rows.isEmpty {
            // 没选中就用第一行（用户最可能的意图）
            let r = tableView.clickedRow >= 0 ? tableView.clickedRow
                                               : (torrents.isEmpty ? -1 : 0)
            return torrents.indices.contains(r) ? [torrents[r]] : []
        }
        return rows.compactMap { torrents.indices.contains($0) ? torrents[$0] : nil }
    }

    @objc func copySelected() {
        let items = selectedTorrents
        guard !items.isEmpty else { NSSound.beep(); return }
        // 磁力结果和网盘结果都能复制（网盘复制「链接 + 提取码」）
        let copyable = items.filter { !$0.infoHash.isEmpty || $0.isPanResult }
        // 选中的全是网页结果 → 直接用浏览器打开第一条
        if copyable.isEmpty {
            if let first = items.first, let u = URL(string: first.webURL) {
                NSWorkspace.shared.open(u)
                statusLabel.stringValue = "网页结果，已在浏览器打开：\(first.name.prefix(40))"
                statusLabel.textColor = .secondaryLabelColor
            }
            return
        }
        let text = copyable.map { $0.magnet }.joined(separator: "\n")
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        var msg: String
        if copyable.count == 1 {
            let t = copyable[0]
            if t.isPanResult {
                let disk = t.panDisk?.short ?? "网盘"
                msg = t.panPassword.isEmpty
                    ? "已复制 \(disk) 链接：\(t.name.prefix(40))"
                    : "已复制 \(disk) 链接 + 提取码 \(t.panPassword)：\(t.name.prefix(32))"
            } else {
                msg = "已复制磁力链接：\(t.name.prefix(48))"
            }
        } else {
            let panN = copyable.filter { $0.isPanResult }.count
            msg = panN > 0
                ? "已复制 \(copyable.count) 条链接（其中网盘 \(panN) 条，带提取码）"
                : "已复制 \(copyable.count) 条磁力链接"
        }
        if copyable.count < items.count {
            msg += "（跳过 \(items.count - copyable.count) 条网页结果）"
        }
        statusLabel.stringValue = msg
        statusLabel.textColor = .secondaryLabelColor
    }

    /// 只复制网盘提取码
    @objc func copyPanPassword() {
        let pans = selectedTorrents.filter { $0.isPanResult && !$0.panPassword.isEmpty }
        guard let first = pans.first else {
            statusLabel.stringValue = "选中的结果里没有提取码"
            statusLabel.textColor = .systemOrange
            NSSound.beep()
            return
        }
        let text = pans.count == 1 ? first.panPassword
                                   : pans.map { $0.panPassword }.joined(separator: "\n")
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        statusLabel.stringValue = pans.count == 1
            ? "已复制提取码 \(first.panPassword)"
            : "已复制 \(pans.count) 个提取码"
        statusLabel.textColor = .secondaryLabelColor
    }

    @objc func copyNames() {
        let items = selectedTorrents
        guard !items.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(items.map { $0.name }.joined(separator: "\n"), forType: .string)
    }

    /// 打开：磁力交给下载器；网盘开浏览器并复制提取码；直链直接下载；网页结果先抓详情页找下载链接
    @objc func openSelected() {
        guard let first = selectedTorrents.first else { NSSound.beep(); return }

        // 网盘结果：浏览器打开分享页，提取码自动进剪贴板
        if first.isPanResult, let u = URL(string: first.webURL) {
            NSWorkspace.shared.open(u)
            let disk = first.panDisk?.label ?? "网盘"
            if !first.panPassword.isEmpty {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(first.panPassword, forType: .string)
                statusLabel.stringValue = "已打开\(disk)，提取码 \(first.panPassword) 已复制"
                statusLabel.textColor = .systemGreen
            } else {
                statusLabel.stringValue = "已打开\(disk)：\(first.name.prefix(45))"
                statusLabel.textColor = .secondaryLabelColor
            }
            return
        }

        if first.isWebResult {
            let low = first.webURL.lowercased()
            // 直链（ed2k / thunder / ftp / magnet / .torrent）直接交给下载器
            if low.hasPrefix("magnet:") || low.hasPrefix("ed2k://")
                || low.hasPrefix("thunder://") || low.hasPrefix("ftp://")
                || low.hasSuffix(".torrent") {
                if let u = URL(string: first.webURL) {
                    NSWorkspace.shared.open(u)
                    statusLabel.stringValue = "已提交下载器：\(first.name.prefix(45))"
                    statusLabel.textColor = .secondaryLabelColor
                }
                return
            }
            // 普通详情页：先解析里面的下载链接
            statusLabel.stringValue = "正在查找下载链接…"
            statusLabel.textColor = .secondaryLabelColor
            spinner.startAnimation(nil)
            SearchService.shared.fetchDownloadLinks(from: first.webURL) { [weak self] links in
                guard let self = self else { return }
                self.spinner.stopAnimation(nil)
                if let link = links.first {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(links.joined(separator: "\n"), forType: .string)
                    if let u = URL(string: link) { NSWorkspace.shared.open(u) }
                    if let disk = CloudDisk.detect(link) {
                        self.statusLabel.stringValue = "找到 \(links.count) 个\(disk.label)链接，已复制并打开"
                    } else {
                        self.statusLabel.stringValue = "找到 \(links.count) 个下载链接，已复制并提交下载器"
                    }
                    self.statusLabel.textColor = .systemGreen
                } else {
                    if let u = URL(string: first.webURL) { NSWorkspace.shared.open(u) }
                    self.statusLabel.stringValue = "该页未发现直链，已用浏览器打开详情页"
                    self.statusLabel.textColor = .secondaryLabelColor
                }
            }
            return
        }

        guard let url = URL(string: first.magnet) else { NSSound.beep(); return }
        NSWorkspace.shared.open(url)
        statusLabel.stringValue = "已提交给下载器：\(first.name.prefix(48))"
    }

    @objc func openSelectedInBrowser() {
        guard let t = selectedTorrents.first else { return }
        // 网页搜索式打开：在可用源站点上打开名字
        if let src = SourceStore.shared.enabledSources.first,
           let url = src.requestURL(query: t.name, category: "0") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc func openChineseSite(_ sender: NSMenuItem) {
        guard let site = sender.representedObject as? String, site.contains("|") else { return }
        let parts = site.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        let name = parts[0], template = parts[1]
        let q = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        var urlStr = template
        if template.contains("{query}") {
            guard !q.isEmpty else {
                statusLabel.stringValue = "请先在搜索框输入关键词，再选「\(name)」"
                statusLabel.textColor = .systemOrange
                NSSound.beep()
                return
            }
            let encoded = q.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? q
            urlStr = template.replacingOccurrences(of: "{query}", with: encoded)
        }
        guard let u = URL(string: urlStr) else { return }
        NSWorkspace.shared.open(u)
        statusLabel.stringValue = "已在浏览器打开：\(name) · 搜索「\(q)」"
        statusLabel.textColor = .secondaryLabelColor
    }

    @objc func openSourceEditor() {
        guard let w = window, sourceEditor == nil else { return }
        let editor = SourceEditorController()
        sourceEditor = editor
        editor.onClose = { [weak self] in
            self?.sourceEditor = nil
            self?.runHealthCheck()
        }
        w.beginSheet(editor.window!) { [weak self] _ in
            self?.sourceEditor = nil
        }
    }
}

// MARK: - 窗口关闭
extension MainWindowController: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        NSApp.terminate(nil)
    }
}
