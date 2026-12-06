import AppKit

/// 快速添加一个搜索源链接
final class AddSourceSheet: NSWindowController {

    var onAdded: (() -> Void)?

    private let nameField = NSTextField()
    private let urlField = NSTextField()
    private let kindPop = NSPopUpButton()
    private let resultLabel = NSTextField(labelWithString: "")
    private let testBtn = NSButton()
    private let addBtn = NSButton()
    private let cancelBtn = NSButton()
    private let spinner = NSProgressIndicator()

    private var testedOK = false

    convenience init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 330),
                         styleMask: [.titled, .closable],
                         backing: .buffered, defer: false)
        w.title = "添加源链接"
        self.init(window: w)
        buildUI()
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }

        let title = NSTextField(labelWithString: "填一个搜索结果页地址，把关键词位置换成 {query}")
        title.font = NSFont.systemFont(ofSize: 12)
        title.textColor = .secondaryLabelColor

        nameField.placeholderString = "源名称，如「我的磁力站」"
        urlField.placeholderString = "https://站点/search?key={query}"
        urlField.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        kindPop.addItems(withTitles: SourceKind.allCases.map { $0.label })

        resultLabel.font = NSFont.systemFont(ofSize: 12)
        resultLabel.textColor = .secondaryLabelColor
        resultLabel.lineBreakMode = .byTruncatingTail

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        let hint = NSTextField(labelWithString:
            "网页(HTML)：从结果页里抓 magnet 链接（中文站一般是这种）\nAPI(JSON)：站点返回 apibay 格式的 JSON 数组")
        hint.font = NSFont.systemFont(ofSize: 11)
        hint.textColor = .tertiaryLabelColor
        hint.maximumNumberOfLines = 2

        testBtn.title = "测试链接"
        addBtn.title = "添加"
        cancelBtn.title = "取消"
        for b in [testBtn, addBtn, cancelBtn] {
            b.bezelStyle = .rounded
            b.translatesAutoresizingMaskIntoConstraints = false
        }
        testBtn.target = self;   testBtn.action = #selector(runTest)
        addBtn.target = self;    addBtn.action = #selector(doAdd)
        cancelBtn.target = self; cancelBtn.action = #selector(doCancel)
        addBtn.keyEquivalent = "\r"

        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "名称"), nameField],
            [NSTextField(labelWithString: "URL"), urlField],
            [NSTextField(labelWithString: "类型"), kindPop]
        ])
        grid.rowSpacing = 10
        grid.columnSpacing = 10
        grid.column(at: 0).xPlacement = .trailing
        grid.translatesAutoresizingMaskIntoConstraints = false

        let statusRow = NSStackView(views: [spinner, resultLabel])
        statusRow.orientation = .horizontal
        statusRow.spacing = 6
        statusRow.translatesAutoresizingMaskIntoConstraints = false

        let btnRow = NSStackView(views: [testBtn, NSView(), cancelBtn, addBtn])
        btnRow.orientation = .horizontal
        btnRow.spacing = 8
        btnRow.translatesAutoresizingMaskIntoConstraints = false

        for v in [title, grid, hint, statusRow, btnRow] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
        }

        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
            title.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            title.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),

            grid.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 14),
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            grid.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),

            hint.topAnchor.constraint(equalTo: grid.bottomAnchor, constant: 12),
            hint.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            hint.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),

            statusRow.topAnchor.constraint(equalTo: hint.bottomAnchor, constant: 12),
            statusRow.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            statusRow.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),

            btnRow.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            btnRow.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            btnRow.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
            btnRow.heightAnchor.constraint(equalToConstant: 24),

            testBtn.widthAnchor.constraint(equalToConstant: 90),
            cancelBtn.widthAnchor.constraint(equalToConstant: 70),
            addBtn.widthAnchor.constraint(equalToConstant: 70)
        ])
    }

    // MARK: - 测试
    @objc private func runTest() {
        let url = urlField.stringValue.trimmingCharacters(in: .whitespaces)
        guard url.contains("{query}") || url.contains("http") else {
            setResult("URL 里需要包含 {query} 占位符", ok: false)
            return
        }
        let probe = url.replacingOccurrences(of: "{query}", with: "三体".addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "test")
            .replacingOccurrences(of: "{cat}", with: "0")
        guard let u = URL(string: probe) else {
            setResult("URL 格式不正确", ok: false)
            return
        }
        spinner.startAnimation(nil)
        setResult("正在测试…", ok: nil)

        var r = URLRequest(url: u)
        r.timeoutInterval = 10
        r.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
                   forHTTPHeaderField: "User-Agent")
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 10
        cfg.connectionProxyDictionary = AppSettings.shared.proxyDictionary
        URLSession(configuration: cfg).dataTask(with: r) { [weak self] data, resp, err in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.spinner.stopAnimation(nil)
                if let err = err {
                    self.setResult("连接失败：\(err.localizedDescription)", ok: false); return
                }
                guard let http = resp as? HTTPURLResponse, let d = data else {
                    self.setResult("没有响应", ok: false); return
                }
                guard http.statusCode == 200 else {
                    self.setResult("HTTP \(http.statusCode)", ok: false); return
                }
                // 自动识别类型：先试 JSON，再试 HTML，哪个能解析就用哪个
                let jsonCount = SearchService.parseAPIBay(d, sourceName: "test").count
                let htmlCount = SearchService.parseHTMLSearch(d, sourceName: "test").count
                var count = 0
                var detected = ""
                if jsonCount >= htmlCount && jsonCount > 0 {
                    count = jsonCount
                    detected = "API(JSON)"
                    self.kindPop.selectItem(at: 0)
                } else if htmlCount > 0 {
                    count = htmlCount
                    detected = "网页(HTML)"
                    self.kindPop.selectItem(at: 1)
                }
                if count > 0 {
                    self.setResult("✓ 测试通过：[自动识别为 \(detected)] 解析到 \(count) 条磁力结果", ok: true)
                } else if d.count > 800 {
                    self.setResult("页面可访问（\(d.count) 字节），但没解析到磁力链接，确认地址是不是搜索结果页", ok: nil)
                } else {
                    self.setResult("页面内容过少（\(d.count) 字节），可能不是搜索结果页", ok: false)
                }
            }
        }.resume()
    }

    private func setResult(_ text: String, ok: Bool?) {
        resultLabel.stringValue = text
        testedOK = (ok == true)
        switch ok {
        case .some(true):  resultLabel.textColor = .systemGreen
        case .some(false): resultLabel.textColor = .systemOrange
        case .none:        resultLabel.textColor = .secondaryLabelColor
        }
    }

    // MARK: - 添加
    @objc private func doAdd() {
        guard AppSettings.shared.allowCustomSources else {
            setResult("自定义源已在设置里关闭", ok: false); return
        }
        let name = nameField.stringValue.trimmingCharacters(in: .whitespaces)
        let url = urlField.stringValue.trimmingCharacters(in: .whitespaces)
        guard !url.isEmpty, url.lowercased().hasPrefix("http") else {
            setResult("请填写完整的 http(s) 地址", ok: false); return
        }
        if !url.contains("{query}") {
            setResult("URL 里缺少 {query} 占位符", ok: false); return
        }
        let src = SearchSource(name: name.isEmpty ? "自定义源" : name,
                               urlTemplate: url,
                               kind: SourceKind.allCases[max(0, kindPop.indexOfSelectedItem)],
                               enabled: true)
        SourceStore.shared.append(src)
        onAdded?()
        closeSheet()
    }

    @objc private func doCancel() { closeSheet() }

    private func closeSheet() {
        if let w = window {
            if let p = w.sheetParent { p.endSheet(w, returnCode: .OK) } else { w.orderOut(nil) }
        }
    }
}
