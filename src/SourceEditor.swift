import AppKit

/// 搜索源管理：列表 + 编辑表单
final class SourceEditorController: NSWindowController,
                                    NSTableViewDataSource, NSTableViewDelegate {

    var onClose: (() -> Void)?

    private let table = NSTableView()
    private let scroll = NSScrollView()
    private let nameField = NSTextField()
    private let urlField = NSTextField()
    private let kindPop = NSPopUpButton()
    private let enabledBox = NSButton(checkboxWithTitle: "启用这个源", target: nil, action: nil)
    private let hintLabel = NSTextField(labelWithString: "")
    private let proxyBox = NSButton(checkboxWithTitle: "使用 HTTP 代理", target: nil, action: nil)
    private let proxyHostField = NSTextField()
    private let proxyPortField = NSTextField()
    private let autoUpdateBox = NSButton(checkboxWithTitle: "自动更新源地址（磁力站换域名时自动修正）",
                                        target: nil, action: nil)
    private let customSourceBox = NSButton(checkboxWithTitle: "允许添加自定义源链接",
                                           target: nil, action: nil)
    private let updateInfoLabel = NSTextField(labelWithString: "")
    private let addBtn = NSButton()
    private let delBtn = NSButton()
    private let doneBtn = NSButton()

    private var list: [SearchSource] = []
    private var editingIndex: Int = -1      // -1 表示新增中
    private var selectionRow: Int = -1

    convenience init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 560),
                         styleMask: [.titled, .closable],
                         backing: .buffered, defer: false)
        w.title = "搜索源管理"
        self.init(window: w)
        list = SourceStore.shared.sources
        buildUI()
        reloadTable()
        if !list.isEmpty { selectRow(0) }
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }

        // 表
        table.dataSource = self
        table.delegate = self
        table.rowHeight = 24
        table.usesAlternatingRowBackgroundColors = true
        table.style = .fullWidth
        for (id, title, w) in [("on", "启用", 46.0), ("name", "名称", 190.0),
                               ("kind", "类型", 90.0), ("url", "URL 模板", 380.0)] {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            c.title = title
            c.width = w
            table.addTableColumn(c)
        }
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false

        // 表单
        nameField.placeholderString = "源名称，如「我的中文源」"
        urlField.placeholderString = "https://站点/q.php?q={query}&cat={cat}"
        kindPop.addItems(withTitles: SourceKind.allCases.map { $0.label })
        for v in [nameField, urlField, kindPop, enabledBox] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
        }
        hintLabel.stringValue = "占位符：{query} 关键词 · {cat} 分类 · {page} 页码。留空 cat 则默认全部。"
        hintLabel.font = NSFont.systemFont(ofSize: 11)
        hintLabel.textColor = .secondaryLabelColor
        hintLabel.translatesAutoresizingMaskIntoConstraints = false

        // —— 代理行
        proxyBox.target = self
        proxyBox.action = #selector(proxyToggled)
        proxyHostField.placeholderString = "127.0.0.1"
        proxyPortField.placeholderString = "7890"
        proxyHostField.stringValue = AppSettings.shared.proxyHost
        proxyPortField.stringValue = "\(AppSettings.shared.proxyPort)"
        proxyBox.state = AppSettings.shared.proxyEnabled ? .on : .off
        proxyHostField.widthAnchor.constraint(equalToConstant: 130).isActive = true
        proxyPortField.widthAnchor.constraint(equalToConstant: 62).isActive = true
        let proxyHint = NSTextField(labelWithString: "开代理后，境外的镜像源也能用")
        proxyHint.font = NSFont.systemFont(ofSize: 11)
        proxyHint.textColor = .tertiaryLabelColor
        let proxyRow = NSStackView(views: [proxyBox, proxyHostField,
                                           NSTextField(labelWithString: ":"),
                                           proxyPortField, proxyHint])
        proxyRow.orientation = .horizontal
        proxyRow.spacing = 6
        proxyRow.translatesAutoresizingMaskIntoConstraints = false
        proxyToggled()

        // —— 功能开关
        autoUpdateBox.state = AppSettings.shared.autoUpdateSources ? .on : .off
        customSourceBox.state = AppSettings.shared.allowCustomSources ? .on : .off
        updateInfoLabel.font = NSFont.systemFont(ofSize: 11)
        updateInfoLabel.textColor = .tertiaryLabelColor
        updateInfoLabel.stringValue = "上次更新：\(AppSettings.shared.lastUpdateText)"
        let switchRow = NSStackView(views: [autoUpdateBox, customSourceBox, updateInfoLabel])
        switchRow.orientation = .horizontal
        switchRow.spacing = 14
        switchRow.translatesAutoresizingMaskIntoConstraints = false

        let formGrid = NSGridView(views: [
            [NSTextField(labelWithString: "名称"), nameField],
            [NSTextField(labelWithString: "URL 模板"), urlField],
            [NSTextField(labelWithString: "类型"), kindPop]
        ])
        formGrid.rowSpacing = 8
        formGrid.columnSpacing = 8
        formGrid.column(at: 0).xPlacement = .trailing
        formGrid.translatesAutoresizingMaskIntoConstraints = false

        addBtn.title = "新增"
        delBtn.title = "删除"
        doneBtn.title = "保存并关闭"
        for b in [addBtn, delBtn, doneBtn] {
            b.bezelStyle = .rounded
            b.translatesAutoresizingMaskIntoConstraints = false
        }
        addBtn.target = self;      addBtn.action = #selector(addNew)
        delBtn.target = self;      delBtn.action = #selector(deleteCurrent)
        doneBtn.target = self;     doneBtn.action = #selector(saveAndClose)
        doneBtn.keyEquivalent = "\r"

        let btnRow = NSStackView(views: [addBtn, delBtn, NSView(), doneBtn])
        btnRow.orientation = .horizontal
        btnRow.spacing = 8
        btnRow.translatesAutoresizingMaskIntoConstraints = false

        for v in [scroll, formGrid, enabledBox, hintLabel, proxyRow, switchRow, btnRow] as [NSView] {
            content.addSubview(v)
        }

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            scroll.heightAnchor.constraint(equalToConstant: 220),

            formGrid.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 14),
            formGrid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            formGrid.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),

            enabledBox.topAnchor.constraint(equalTo: formGrid.bottomAnchor, constant: 12),
            enabledBox.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 94),

            hintLabel.topAnchor.constraint(equalTo: enabledBox.bottomAnchor, constant: 10),
            hintLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            hintLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),

            proxyRow.topAnchor.constraint(equalTo: hintLabel.bottomAnchor, constant: 10),
            proxyRow.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            proxyRow.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),

            switchRow.topAnchor.constraint(equalTo: proxyRow.bottomAnchor, constant: 12),
            switchRow.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            switchRow.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            btnRow.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            btnRow.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            btnRow.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14),
            btnRow.heightAnchor.constraint(equalToConstant: 24),

            addBtn.widthAnchor.constraint(equalToConstant: 70),
            delBtn.widthAnchor.constraint(equalToConstant: 70),
            doneBtn.widthAnchor.constraint(equalToConstant: 110)
        ])
    }

    // MARK: 表格
    private func reloadTable() {
        table.reloadData()
    }

    private func selectRow(_ row: Int) {
        guard list.indices.contains(row) else { return }
        selectionRow = row
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
        loadIntoForm(row)
    }

    private func loadIntoForm(_ row: Int) {
        guard list.indices.contains(row) else { return }
        let s = list[row]
        editingIndex = row
        nameField.stringValue = s.name
        urlField.stringValue = s.urlTemplate
        kindPop.selectItem(at: SourceKind.allCases.firstIndex(of: s.kind) ?? 0)
        enabledBox.state = s.enabled ? .on : .off
    }

    func numberOfRows(in tableView: NSTableView) -> Int { list.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let cid = tableColumn?.identifier.rawValue, list.indices.contains(row) else { return nil }
        let s = list[row]
        let ident = NSUserInterfaceItemIdentifier("sc_" + cid)
        let cell: NSTableCellView
        if let v = tableView.makeView(withIdentifier: ident, owner: self) as? NSTableCellView {
            cell = v
        } else {
            cell = NSTableCellView()
            cell.identifier = ident
            let tf = NSTextField(labelWithString: "")
            tf.font = NSFont.systemFont(ofSize: 12)
            tf.lineBreakMode = .byTruncatingMiddle
            tf.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(tf); cell.textField = tf
            NSLayoutConstraint.activate([
                tf.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                tf.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
        }
        let tf = cell.textField!
        tf.textColor = .labelColor
        switch cid {
        case "on":
            let healthy = s.healthy
            tf.stringValue = s.enabled ? (healthy ? "✓" : "×") : "—"
            tf.textColor = s.enabled ? (healthy ? .systemGreen : .systemRed) : .tertiaryLabelColor
        case "name": tf.stringValue = s.name
        case "kind": tf.stringValue = s.kind.label; tf.textColor = .secondaryLabelColor
        case "url":  tf.stringValue = s.urlTemplate; tf.textColor = .secondaryLabelColor
        default: tf.stringValue = ""
        }
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let r = table.selectedRow
        if r >= 0 { selectionRow = r; loadIntoForm(r) }
    }

    // MARK: 表单回写
    private func flushForm() {
        guard list.indices.contains(editingIndex) else { return }
        var s = list[editingIndex]
        let n = nameField.stringValue.trimmingCharacters(in: .whitespaces)
        let u = urlField.stringValue.trimmingCharacters(in: .whitespaces)
        if !n.isEmpty { s.name = n }
        if !u.isEmpty { s.urlTemplate = u }
        s.kind = SourceKind.allCases[max(0, kindPop.indexOfSelectedItem)]
        s.enabled = (enabledBox.state == .on)
        list[editingIndex] = s
        table.reloadData()
    }

    @objc private func addNew() {
        flushForm()
        var s = SearchSource(name: "新搜索源", urlTemplate: "", kind: .apibayJSON, enabled: true)
        s.name = "新搜索源 \(list.count + 1)"
        list.append(s)
        reloadTable()
        selectRow(list.count - 1)
        nameField.becomeFirstResponder()
    }

    @objc private func deleteCurrent() {
        let r = table.selectedRow
        guard list.indices.contains(r) else { NSSound.beep(); return }
        list.remove(at: r)
        editingIndex = -1
        reloadTable()
        if !list.isEmpty { selectRow(min(r, list.count - 1)) } else {
            nameField.stringValue = ""; urlField.stringValue = ""
        }
    }

    @objc private func proxyToggled() {
        let on = (proxyBox.state == .on)
        proxyHostField.isEnabled = on
        proxyPortField.isEnabled = on
    }

    private func saveProxySettings() {
        let s = AppSettings.shared
        s.proxyEnabled = (proxyBox.state == .on)
        let h = proxyHostField.stringValue.trimmingCharacters(in: .whitespaces)
        if !h.isEmpty { s.proxyHost = h }
        if let p = Int(proxyPortField.stringValue.trimmingCharacters(in: .whitespaces)), p > 0 {
            s.proxyPort = p
        }
        s.autoUpdateSources = (autoUpdateBox.state == .on)
        s.allowCustomSources = (customSourceBox.state == .on)
        SearchService.shared.rebuildSession()
    }

    @objc private func saveAndClose() {
        flushForm()
        saveProxySettings()
        // 去掉完全空白的源
        let cleaned = list.filter { !$0.urlTemplate.trimmingCharacters(in: .whitespaces).isEmpty }
        SourceStore.shared.replaceAll(cleaned)
        // 先结束 sheet，再通知调用方刷新
        if let w = window {
            if let parent = w.sheetParent {
                parent.endSheet(w, returnCode: .OK)
            } else {
                w.orderOut(nil)
            }
        }
        onClose?()
    }
}
