import AppKit

/// 网络层：多源并发搜索 + 健康检查
final class SearchService {

    static let shared = SearchService()

    private var cachedSession: URLSession?
    private let queue = DispatchQueue(label: "wanci.search", qos: .userInitiated,
                                      attributes: .concurrent)

    private init() {}

    /// 懒建 URLSession（代理设置变更后 rebuildSession() 重建）
    private var session: URLSession {
        if let s = cachedSession { return s }
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 6
        cfg.timeoutIntervalForResource = 10
        cfg.waitsForConnectivity = false
        cfg.httpMaximumConnectionsPerHost = 4
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.connectionProxyDictionary = AppSettings.shared.proxyDictionary
        let s = URLSession(configuration: cfg)
        cachedSession = s
        return s
    }

    /// 代理设置变更后调用，下次请求生效
    func rebuildSession() {
        cachedSession?.invalidateAndCancel()
        cachedSession = nil
    }

    // MARK: - 请求头
    private func makeRequest(_ url: URL) -> URLRequest {
        var r = URLRequest(url: url)
        r.httpMethod = "GET"
        r.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
                   forHTTPHeaderField: "User-Agent")
        r.setValue("application/json, text/html;q=0.9, */*;q=0.8", forHTTPHeaderField: "Accept")
        r.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        r.setValue("gzip, deflate, br", forHTTPHeaderField: "Accept-Encoding")
        r.setValue("https://apibay.org", forHTTPHeaderField: "Referer")
        return r
    }

    // MARK: - 搜索结果汇总
    struct SearchOutcome {
        var torrents: [Torrent] = []
        var failures: [String] = []     // "源名: 原因"
        var okSources: [String] = []
    }

    /// 并发搜索所有启用的源；每个源一有结果立刻回调 onPartial（渐进显示）
    func search(query: String,
                category: String,
                page: Int = 1,
                sources: [SearchSource],
                onPartial: (([Torrent]) -> Void)? = nil,
                completion: @escaping (SearchOutcome) -> Void) {

        let usable = sources.filter { $0.enabled }
        guard !usable.isEmpty else {
            DispatchQueue.main.async {
                completion(SearchOutcome(torrents: [], failures: ["没有启用的 API 源"], okSources: []))
            }
            return
        }
        // 注意：不按 healthy 过滤。健康检查只能代表探针那一刻，
        // 一次超时就把中文源永久跳过会导致「第一次能搜、之后搜不到」
        let flow = usable

        let group = DispatchGroup()
        let lock = NSLock()
        var outcome = SearchOutcome()

        for src in flow {
            guard let url = src.requestURL(query: query, category: category, page: page) else {
                lock.lock(); outcome.failures.append("\(src.name): URL 模板无效"); lock.unlock()
                continue
            }
            group.enter()
            // 网盘源单独走带重试的拉取（公共实例多节点随机报错）
            if src.kind == .panJSON {
                fetchPanWithRetry(url: url, sourceName: src.name, attempts: 3) { list, reason in
                    defer { group.leave() }
                    lock.lock()
                    if list.isEmpty {
                        outcome.failures.append("\(src.name): \(reason ?? "无结果")")
                        lock.unlock()
                    } else {
                        outcome.okSources.append(src.name)
                        outcome.torrents.append(contentsOf: list)
                        lock.unlock()
                        if let onPartial = onPartial {
                            let snapshot = Self.dedupe(outcome.torrents)
                            DispatchQueue.main.async { onPartial(snapshot) }
                        }
                    }
                }
                continue
            }
            var req = makeRequest(url)
            let task = session.dataTask(with: req) { data, resp, err in
                defer { group.leave() }
                var result: [Torrent] = []
                if let err = err {
                    lock.lock()
                    outcome.failures.append("\(src.name): \(err.localizedDescription)")
                    lock.unlock()
                    return
                }
                guard let http = resp as? HTTPURLResponse else {
                    lock.lock(); outcome.failures.append("\(src.name): 无响应"); lock.unlock()
                    return
                }
                guard http.statusCode == 200, let data = data else {
                    lock.lock()
                    outcome.failures.append("\(src.name): HTTP \(http.statusCode)")
                    lock.unlock()
                    return
                }
                switch src.kind {
                case .apibayJSON:
                    var list = Self.parseAPIBay(data, sourceName: src.name)
                    // apibay 不支持中文：查询含中文时它会返回 top100 兜底列表，
                    // 必须过滤掉不相干的结果，避免「搜三体得到 100 条英文片」
                    if Self.isChineseTitle(query) {
                        let q = query.lowercased()
                        list = list.filter {
                            Self.isChineseTitle($0.name) || $0.name.lowercased().contains(q)
                        }
                    }
                    result = list
                case .htmlSearch:
                    result = Self.parseHTMLSearch(data, sourceName: src.name)
                case .panJSON:
                    result = Self.parsePanSou(data, sourceName: src.name)
                }
                let list = result
                Self.debugLog("源[\(src.name)] HTTP \(http.statusCode) body=\(data.count)B 解析=\(list.count)条")
                lock.lock()
                if list.isEmpty {
                    outcome.failures.append("\(src.name): 无结果或格式不符")
                    lock.unlock()
                } else {
                    outcome.okSources.append(src.name)
                    outcome.torrents.append(contentsOf: list)
                    lock.unlock()
                    // 渐进显示：这个源先回来就先刷表格
                    if let onPartial = onPartial {
                        let snapshot = Self.dedupe(outcome.torrents)
                        DispatchQueue.main.async { onPartial(snapshot) }
                    }
                }
            }
            task.resume()
        }

        group.notify(queue: .main) {
            var out = outcome
            out.torrents = Self.dedupe(outcome.torrents)
            completion(out)
        }
    }

    /// 网盘源专用拉取：公共实例是多节点轮询，同一请求会随机回 200/400/502，
    /// 失败后退避重试，命中好节点的概率大幅提高
    private func fetchPanWithRetry(url: URL, sourceName: String, attempts: Int,
                                   completion: @escaping ([Torrent], String?) -> Void) {
        var req = makeRequest(url)
        req.timeoutInterval = 14
        session.dataTask(with: req) { data, resp, err in
            var list: [Torrent] = []
            var reason = "无响应"
            if let err = err {
                reason = err.localizedDescription
            } else if let http = resp as? HTTPURLResponse {
                if http.statusCode == 200, let d = data {
                    list = Self.parsePanSou(d, sourceName: sourceName)
                    reason = list.isEmpty ? "无结果（可能被限流）" : "HTTP 200"
                } else {
                    reason = "HTTP \(http.statusCode)"
                }
            }
            Self.debugLog("网盘源[\(sourceName)] 剩余重试 \(attempts - 1) → \(reason) 解析=\(list.count)")
            if !list.isEmpty || attempts <= 1 {
                completion(list, list.isEmpty ? reason : nil)
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.7) {
                self.fetchPanWithRetry(url: url, sourceName: sourceName,
                                       attempts: attempts - 1, completion: completion)
            }
        }.resume()
    }

    /// 去重：磁力按 infoHash，网页按详情页 URL；中文标题优先，磁力优先于网页，再做种数降序
    static func dedupe(_ list: [Torrent]) -> [Torrent] {
        var best: [String: Torrent] = [:]
        for t in list {
            let key: String
            if t.infoHash.isEmpty {
                guard !t.webURL.isEmpty else { continue }
                key = "web:" + t.webURL.lowercased()
            } else {
                let h = t.infoHash.lowercased()
                guard h.count >= 32, h != String(repeating: "0", count: h.count) else { continue }
                key = h
            }
            if let old = best[key], old.seeders >= t.seeders { continue }
            best[key] = t
        }
        var result = Array(best.values)
        result.sort { a, b in
            // 1) 磁力 > 网盘 > 网页
            let ra = a.resultRank, rb = b.resultRank
            if ra != rb { return ra < rb }
            // 2) 中文标题优先
            let ca = isChineseTitle(a.name), cb = isChineseTitle(b.name)
            if ca != cb { return ca }
            // 3) 做种数、体积
            return (a.seeders, a.sizeBytes) > (b.seeders, b.sizeBytes)
        }
        return result
    }

    static func debugLog(_ s: String) {
        guard ProcessInfo.processInfo.environment["WANCI_DEBUG"] == "1" else { return }
        FileHandle.standardError.write(Data((s + "\n").utf8))
    }

    /// 标题里是否含中日韩字符
    static func isChineseTitle(_ s: String) -> Bool {
        for u in s.unicodeScalars {
            let v = u.value
            if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v)
                || (0x3040...0x30FF).contains(v) || (0xF900...0xFAFF).contains(v) {
                return true
            }
        }
        return false
    }

    // MARK: - 通用 HTML 结果页解析（用于中文站）
    static func parseHTMLSearch(_ data: Data, sourceName: String) -> [Torrent] {
        guard let html = decodeHTML(data) else { return [] }
        let ns = html as NSString
        let full = NSRange(location: 0, length: ns.length)
        var out: [Torrent] = []
        var seen = Set<String>()

        let anchorPattern = #"<a\s[^>]*?href\s*=\s*["']([^"']+)["'][^>]*>([\s\S]{0,400}?)</a>"#
        struct Hit { let hash: String; let range: NSRange; let title: String }
        var hits: [Hit] = []

        if let re = try? NSRegularExpression(pattern: anchorPattern, options: [.caseInsensitive]) {
            for m in re.matches(in: html, options: [], range: full) {
                let href = ns.substring(with: m.range(at: 1))
                guard let hash = extractHash(href) else { continue }
                if seen.contains(hash.lowercased()) { continue }
                let title = stripTags(ns.substring(with: m.range(at: 2)))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if title.count < 3 { continue }
                seen.insert(hash.lowercased())
                hits.append(Hit(hash: hash, range: m.range, title: title))
            }
        }
        hits.sort { $0.range.location < $1.range.location }

        // 每条目的上下文严格限定在「上一个 / 下一个命中」之间，避免大小/种子数串行
        for (i, h) in hits.enumerated() {
            let lower = h.range.upperBound
            let upper = i + 1 < hits.count ? hits[i + 1].range.location
                                           : min(ns.length, h.range.upperBound + 500)
            guard upper > lower else { continue }
            let ctx = ns.substring(with: NSRange(location: lower, length: upper - lower))
            let (size, seeds) = extractSizeSeeds(ctx)
            out.append(Torrent(name: decodeEntities(h.title),
                               infoHash: h.hash.uppercased(),
                               sizeBytes: size, seeders: seeds, leechers: 0,
                               category: "其他", added: nil, sourceName: sourceName))
        }

        // 兜底：页面上裸散的 magnet 串（有些站用 JS 数据块）
        if let re = try? NSRegularExpression(pattern: #"magnet:\?xt=urn:btih:([a-zA-Z0-9]{32,40})[^"'\s<]*"#,
                                             options: [.caseInsensitive]) {
            for m in re.matches(in: html, options: [], range: full) {
                let hash = ns.substring(with: m.range(at: 1))
                let key = hash.lowercased()
                if seen.contains(key) { continue }
                seen.insert(key)
                out.append(Torrent(name: "magnet-\(hash.prefix(8))", infoHash: hash.uppercased(),
                                   sizeBytes: 0, seeders: 0, leechers: 0,
                                   category: "其他", added: nil, sourceName: sourceName))
            }
        }
        return out
    }

    private static func decodeHTML(_ data: Data) -> String? {
        for enc in [String.Encoding.utf8, .init(rawValue: 0x80000632) /* gb18030 */, .isoLatin1] {
            if let s = String(data: data, encoding: enc) { return s }
        }
        return nil
    }

    private static func extractHash(_ s: String) -> String? {
        // urn:btih:xxx（base32 32 位 / hex 40 位）
        if let g = firstMatch(#"urn:btih:([a-zA-Z0-9]{32,40})"#, in: s), let v = g.first {
            return v
        }
        // 纯 40 位十六进制（避免把普通 32 位字母数字误判成哈希）
        if let g = firstMatch(#"([a-fA-F0-9]{40})"#, in: s), let v = g.first {
            return v
        }
        return nil
    }

    private static func firstMatch(_ pattern: String, in text: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, options: [], range: NSRange(location: 0, length: ns.length)) else { return nil }
        var groups: [String] = []
        for i in 1..<m.numberOfRanges {
            if m.range(at: i).location != NSNotFound { groups.append(ns.substring(with: m.range(at: i))) }
            else { groups.append("") }
        }
        return groups
    }

    private static func extractSizeSeeds(_ ctx: String) -> (Int64, Int) {
        var size: Int64 = 0
        if let g = firstMatch(#"(\d+(?:\.\d+)?)\s*(TB|GB|MB|KB)"#, in: ctx), g.count >= 2 {
            let n = Double(g[0]) ?? 0
            let mult: Double
            switch g[1].uppercased() {
            case "TB": mult = 1024 * 1024 * 1024 * 1024
            case "GB": mult = 1024 * 1024 * 1024
            case "MB": mult = 1024 * 1024
            default:   mult = 1024
            }
            size = Int64(n * mult)
        }
        var seeds = 0
        if let g = firstMatch(#"(?:做种|种子|seeders?|seeds)[^\d]{0,12}(\d{1,7})"#, in: ctx), let v = g.first {
            seeds = Int(v) ?? 0
        }
        return (size, seeds)
    }

    /// 标题是否与搜索关键词相关（中文按 2 字子串匹配）
    static func matchesQuery(_ title: String, _ query: String) -> Bool {
        let t = title.lowercased()
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return true }
        if t.contains(q) { return true }
        let chars = Array(q)
        if chars.count >= 2 {
            for i in 0..<(chars.count - 1) {
                let sub = String(chars[i...i + 1])
                if t.contains(sub) { return true }
            }
        } else if let only = chars.first {
            return t.contains(String(only))
        }
        return false
    }

    /// thunder://base64 → 文件名
    static func thunderFileName(_ link: String) -> String {
        guard let idx = link.range(of: "thunder://") else { return "" }
        let b64 = String(link[idx.upperBound...])
        guard let d = Data(base64Encoded: b64),
              let s = String(data: d, encoding: .utf8) else { return "" }
        return fileNameFromURL(s)
    }

    static func fileNameFromURL(_ s: String) -> String {
        let noQuery = s.components(separatedBy: "?").first ?? s
        let last = noQuery.components(separatedBy: "/").last ?? noQuery
        return last.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) != nil
            ? (last.removingPercentEncoding ?? last) : last
    }

    private static func stripTags(_ s: String) -> String {
        var t = s
        // 块级标签 → 空格
        let blockPattern = #"</?(div|p|br|h[1-6]|li|tr|td|th|table|ul|ol|section|article)\b[^>]*>"#
        if let re = try? NSRegularExpression(pattern: blockPattern, options: [.caseInsensitive]) {
            t = re.stringByReplacingMatches(in: t, options: [],
                                            range: NSRange(location: 0, length: (t as NSString).length),
                                            withTemplate: " ")
        }
        // 剩余的标签直接删除，不插入空格（避免中文分词高亮被切碎）
        if let re = try? NSRegularExpression(pattern: #"<[^>]+>"#) {
            t = re.stringByReplacingMatches(in: t, options: [],
                                            range: NSRange(location: 0, length: (t as NSString).length),
                                            withTemplate: "")
        }
        // 将多个空格合并
        if let re = try? NSRegularExpression(pattern: #"[ \t]{2,}"#) {
            t = re.stringByReplacingMatches(in: t, options: [],
                                            range: NSRange(location: 0, length: (t as NSString).length),
                                            withTemplate: " ")
        }
        return t
    }

    private static func decodeEntities(_ s: String) -> String {
        s.replacingOccurrences(of: "&amp;", with: "&")
         .replacingOccurrences(of: "&lt;", with: "<")
         .replacingOccurrences(of: "&gt;", with: ">")
         .replacingOccurrences(of: "&quot;", with: "\"")
         .replacingOccurrences(of: "&#39;", with: "'")
         .replacingOccurrences(of: "&nbsp;", with: " ")
         .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - 并发搜索中文站（磁力 + 影视 + 音乐 + 其他）
    func searchSites(query: String,
                     page: Int = 1,
                     sites: [ChineseSite],
                     onPartial: (([Torrent]) -> Void)? = nil,
                     completion: @escaping (SearchOutcome) -> Void) {

        guard !sites.isEmpty else {
            DispatchQueue.main.async { completion(SearchOutcome(torrents: [], failures: [], okSources: [])) }
            return
        }
        let group = DispatchGroup()
        let lock = NSLock()
        var outcome = SearchOutcome()

        let q = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? query

        for site in sites {
            var urlStr = site.template
                .replacingOccurrences(of: "{query}", with: q)
                .replacingOccurrences(of: "{page}", with: "\(page)")
            if !urlStr.lowercased().hasPrefix("http") { continue }
            // 模板里没有 {query} 的（如「发布页」）直接跳过
            guard site.template.contains("{query}") else { continue }
            guard let url = URL(string: urlStr) else { continue }
            if urlStr.contains("{") { continue }        // 未替换干净的占位符

            group.enter()
            var req = makeRequest(url)
            req.timeoutInterval = 8
            session.dataTask(with: req) { data, resp, err in
                defer { group.leave() }
                guard err == nil, let http = resp as? HTTPURLResponse,
                      http.statusCode == 200, let d = data, !d.isEmpty else {
                    lock.lock(); outcome.failures.append(site.name); lock.unlock()
                    return
                }
                let list = Self.parseWebEntries(d, base: url, sourceName: site.name, catGroup: site.cat, query: query)
                if !list.isEmpty {
                    Self.debugLog("站点[\(site.name)] \(d.count)B → \(list.count) 条，样本: \(list.prefix(2).map { $0.webURL.prefix(60) }.joined(separator: " | "))")
                }
                lock.lock()
                if list.isEmpty {
                    outcome.failures.append(site.name)
                    lock.unlock()
                } else {
                    outcome.okSources.append(site.name)
                    outcome.torrents.append(contentsOf: list)
                    lock.unlock()
                    if let onPartial = onPartial {
                        let snap = Self.dedupe(outcome.torrents)
                        DispatchQueue.main.async { onPartial(snap) }
                    }
                }
            }.resume()
            _ = urlStr
        }

        group.notify(queue: .main) {
            var out = outcome
            out.torrents = Self.dedupe(outcome.torrents)
            completion(out)
        }
    }

    // MARK: - 解析网页结果页（影视/音乐站）
    /// 页面里有磁力就用磁力解析，否则提取「标题 + 详情页链接」作为网页结果
    static func parseWebEntries(_ data: Data, base: URL?,
                                sourceName: String, catGroup: String, query: String) -> [Torrent] {
        guard let html = decodeHTML(data) else { return [] }

        let ns = html as NSString
        let full = NSRange(location: 0, length: ns.length)
        var out: [Torrent] = []

        // 1) 先试磁力解析
        let magnets = parseHTMLSearch(data, sourceName: sourceName)
        if !magnets.isEmpty {
            return magnets.map { t in
                var x = t
                x.catGroup = catGroup
                return x
            }
        }

        // 2) 页面里有网盘分享链接（提取码）→ 直接当网盘结果返回
        let pans = extractPanLinks(html, sourceName: sourceName, catGroup: catGroup, query: query)
        if !pans.isEmpty { return pans }

        // 3) 提取直链（ed2k / thunder / ftp）—— 这些可以直接下载
        let dlPattern = #"(ed2k://[^\s"'<>]+|thunder://[^\s"'<>]+|ftp://[^\s"'<>]+\.(?:mkv|mp4|avi|rmvb|iso|m2ts|ts|wmv|flv))"#
        if let re = try? NSRegularExpression(pattern: dlPattern, options: [.caseInsensitive]) {
            var seenLinks = Set<String>()
            for m in re.matches(in: html, options: [], range: full) {
                let link = ns.substring(with: m.range(at: 1))
                if seenLinks.contains(link) { continue }
                seenLinks.insert(link)

                var title = ""
                var size: Int64 = 0
                if link.lowercased().hasPrefix("ed2k://") {
                    // ed2k://|file|文件名|大小|hash|/
                    let parts = link.components(separatedBy: "|")
                    if parts.count >= 4 {
                        title = parts[2]
                        size = Int64(parts[3]) ?? 0
                    }
                } else if link.lowercased().hasPrefix("thunder://") {
                    title = Self.thunderFileName(link)
                } else {
                    title = Self.fileNameFromURL(link)
                }
                if title.count < 3 {
                    // 从周边文本取标题
                    let ctxStart = max(0, m.range.location - 300)
                    let ctxLen = min(ns.length - ctxStart, 500)
                    let ctx = ns.substring(with: NSRange(location: ctxStart, length: ctxLen))
                    if let tm = Self.firstMatch(#">([^<]{3,80})<"#, in: ctx), let t0 = tm.first {
                        title = t0
                    }
                }
                title = decodeEntities(stripTags(title)).trimmingCharacters(in: .whitespacesAndNewlines)
                if title.isEmpty { title = "下载链接" }

                out.append(Torrent(name: title, infoHash: "", sizeBytes: size, seeders: 0, leechers: 0,
                                   category: catGroup, added: nil, sourceName: sourceName,
                                   webURL: link, catGroup: catGroup))
                if out.count >= 60 { break }
            }
            if !out.isEmpty { return out }
        }

        // 4) 提取网页结果条目（标题 + 详情页）
        let host = base?.host ?? ""
        let scheme = base?.scheme ?? "https"

        // 导航/功能词黑名单（不是资源条目）
        let blacklist: Set<String> = [
            "首页", "登录", "注册", "搜索", "更多", "下一页", "上一页", "尾页", "排行",
            "全部", "关于", "联系", "帮助", "客户端", "下载APP", "下载app", "APP下载",
            "会员", "评论", "收藏", "分享", "刷新", "提交", "返回", "顶部", "底部",
            "电影", "电视剧", "综艺", "动漫", "音乐", "全部影片", "最新", "热门",
            "立即观看", "播放", "详情", "查看", "更多>>", "English", "首页 ", "网站地图"
        ]

        var cleanOut: [Torrent] = []
        var seenTitles = Set<String>()
        var seenURLs = Set<String>()
        var seenHash = Set<String>()

        let anchorPattern = #"<a\s[^>]*?href\s*=\s*["']([^"']+)["'][^>]*>([\s\S]{0,200}?)</a>"#
        guard let re = try? NSRegularExpression(pattern: anchorPattern, options: [.caseInsensitive]) else { return [] }

        for m in re.matches(in: html, options: [], range: full) {
            var href = ns.substring(with: m.range(at: 1))
            let rawTitle = ns.substring(with: m.range(at: 2))
            var title = stripTags(rawTitle).trimmingCharacters(in: .whitespacesAndNewlines)
            title = decodeEntities(title)
            if title.count < 3 || title.count > 120 { continue }
            if blacklist.contains(title) { continue }
            if title.hasPrefix("http") { continue }
            // 标题至少要有汉字或较长英文，过滤纯符号
            let hasCJK = isChineseTitle(title)
            let letterCount = title.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
            if !hasCJK && letterCount < 3 { continue }
            // ★ 标题必须与关键词相关（否则会把导航链接当成结果）
            if !matchesQuery(title, query) { continue }
            // 过滤导航类 href
            if href.hasPrefix("#") || href.hasPrefix("javascript:") || href.hasPrefix("mailto:") { continue }
            if href == "/" || href.isEmpty { continue }
            let lowerHref = href.lowercased()
            // 只要详情页类链接
            let detailLike = lowerHref.contains("/detail")
                || lowerHref.contains("/voddetail")
                || lowerHref.contains("/vod/")
                || lowerHref.contains("/movie/")
                || lowerHref.contains("/post/")
                || lowerHref.contains("/thread-")
                || lowerHref.contains("/content/")
                || lowerHref.contains("/show/")
                || lowerHref.contains("/info")
                || lowerHref.hasSuffix(".html")
                || lowerHref.hasSuffix(".htm")
            if !detailLike { continue }
            // 去掉分页/列表页
            if lowerHref.contains("page=") || lowerHref.contains("/page/") { continue }

            // 拼绝对地址
            var absURL = href
            if !href.lowercased().hasPrefix("http") {
                if href.hasPrefix("//") { absURL = scheme + ":" + href }
                else if href.hasPrefix("/") { absURL = "\(scheme)://\(host)\(href)" }
                else { absURL = "\(scheme)://\(host)/\(href)" }
            }
            let urlKey = absURL.lowercased()
            if seenURLs.contains(urlKey) { continue }
            let titleKey = title.lowercased()
            if seenTitles.contains(titleKey) { continue }
            // 同一页面上的 hash 去重
            if let h = extractHash(href) {
                if seenHash.contains(h.lowercased()) { continue }
                seenHash.insert(h.lowercased())
            }
            seenURLs.insert(urlKey)
            seenTitles.insert(titleKey)

            cleanOut.append(Torrent(name: title, infoHash: "", sizeBytes: 0, seeders: 0, leechers: 0,
                               category: catGroup, added: nil, sourceName: sourceName,
                               webURL: absURL, catGroup: catGroup))
            if cleanOut.count >= 60 { break }
        }
        return cleanOut
    }

    // MARK: - 网盘搜索结果（PanSou 协议）
    /// PanSou 返回格式：
    /// {"code":0,"data":{"total":N,"merged_by_type":{"quark":[{"url","password","note","datetime"}]}}}
    /// 兼容全量格式 results[].links[]
    private struct PanSouLink: Decodable {
        let url: String?
        let password: String?
        let note: String?
        let type: String?
        let title: String?
        let datetime: String?
    }
    private struct PanSouGroup: Decodable {
        let title: String?
        let note: String?
        let links: [PanSouLink]?
    }
    private struct PanSouData: Decodable {
        let total: Int?
        let merged_by_type: [String: [PanSouLink]]?
        let results: [PanSouGroup]?
    }
    private struct PanSouResponse: Decodable {
        let code: Int?
        let message: String?
        let data: PanSouData?
    }

    /// 解析 PanSou 网盘搜索结果
    static func parsePanSou(_ data: Data, sourceName: String) -> [Torrent] {
        guard let resp = try? JSONDecoder().decode(PanSouResponse.self, from: data) else { return [] }
        if let code = resp.code, code != 0 { return [] }
        guard let d = resp.data else { return [] }

        var out: [Torrent] = []
        var seen = Set<String>()

        func add(_ rawURL: String, password: String?, title: String?, declaredType: String?) {
            let url = cleanPanURL(rawURL)
            guard !url.isEmpty else { return }
            let key = url.lowercased()
            if seen.contains(key) { return }
            seen.insert(key)

            // 磁力型结果：当成普通磁力处理
            if url.lowercased().hasPrefix("magnet:"),
               let h = firstMatch(#"urn:btih:([a-zA-Z0-9]{32,40})"#, in: url)?.first {
                out.append(Torrent(name: cleanTitle(title) ?? "magnet-\(h.prefix(8))",
                                   infoHash: h.uppercased(), sizeBytes: 0, seeders: 0, leechers: 0,
                                   category: "其他", added: nil, sourceName: sourceName))
                return
            }
            let disk = CloudDisk.detect(url) ?? CloudDisk(rawValue: (declaredType ?? "").lowercased()) ?? .d13
            var name = cleanTitle(title) ?? "\(disk.label) 资源"
            if name.count > 150 { name = String(name.prefix(150)) }
            out.append(Torrent(name: name, infoHash: "", sizeBytes: 0, seeders: 0, leechers: 0,
                               category: "网盘", added: nil, sourceName: sourceName,
                               webURL: url, catGroup: disk.label,
                               panType: disk.rawValue,
                               panPassword: (password ?? "").trimmingCharacters(in: .whitespacesAndNewlines)))
        }

        for (type, links) in d.merged_by_type ?? [:] {
            for l in links {
                add(l.url ?? "", password: l.password, title: l.note ?? l.title,
                    declaredType: l.type ?? type)
            }
        }
        for g in d.results ?? [] {
            for l in g.links ?? [] {
                add(l.url ?? "", password: l.password, title: l.note ?? l.title ?? g.title ?? g.note,
                    declaredType: l.type)
            }
        }
        return out
    }

    /// 去掉分享链接尾巴上的 HTML 垃圾（PanSou 的 TG 源常见 `</p>`）
    static func cleanPanURL(_ s: String) -> String {
        var u = s.trimmingCharacters(in: .whitespacesAndNewlines)
        u = decodeEntities(u)
        if let r = u.range(of: #"[\s\"'<>]\"#, options: .regularExpression) {
            u = String(u[u.startIndex..<r.lowerBound])
        }
        // 带 ?pwd= 参数的分享链接要保留参数，其他尾部标点去掉
        while let last = u.last, ")）】。，,、>”\"".contains(last) {
            u.removeLast()
        }
        guard u.lowercased().hasPrefix("http") || u.lowercased().hasPrefix("magnet:") else { return "" }
        return u
    }

    /// 清掉网盘标题里的标签与多余空白
    static func cleanTitle(_ s: String?) -> String? {
        guard var t = s else { return nil }
        t = decodeEntities(stripTags(t))
        if let re = try? NSRegularExpression(pattern: #"\s+"#) {
            t = re.stringByReplacingMatches(in: t, options: [],
                                            range: NSRange(location: 0, length: (t as NSString).length),
                                            withTemplate: " ")
        }
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count >= 2 ? t : nil
    }

    // MARK: - 页面里的网盘分享链接
    /// 从任意页面/文本里提取网盘分享链接，连标题和提取码一起抽出来
    static func extractPanLinks(_ html: String, sourceName: String,
                                catGroup: String, query: String = "") -> [Torrent] {
        let ns = html as NSString
        let full = NSRange(location: 0, length: ns.length)
        let hosts = "pan\\.baidu\\.com/s/|pan\\.quark\\.cn/s/|drive\\.uc\\.cn/s/|fast\\.uc\\.cn/s/"
            + "|(?:www\\.)?(?:aliyundrive|alipan)\\.com/s/|cloud\\.189\\.cn/t/"
            + "|caiyun\\.139\\.com/(?:w|web)/|pan\\.xunlei\\.com/s/|115\\.com/s/"
            + "|(?:www\\.)?123pan\\.com/s/|mypikpak\\.com/s/"
            + "|(?:[a-z0-9-]+\\.)?lanzou[a-z]*\\.com/[a-zA-Z0-9]|share\\.weiyun\\.com/"
        let pattern = "https?://(?:\(hosts))[^\\s\"'<>]{1,120}"
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }

        var out: [Torrent] = []
        var seen = Set<String>()
        // 这些不是资源标题，是页面导航
        let navWords: Set<String> = ["下载", "立即下载", "点击下载", "网盘下载", "查看更多", "更多",
                                     "首页", "详情", "查看", "链接", "获取", "保存", 隐.s("55m+5bqm572R55uY"),
                                     隐.s("5aS45YWL572R55uY"), 隐.s("6Zi/6YeM5LqR55uY"), "提取码", "密码", "视频", "在线观看"]

        for m in re.matches(in: html, options: [], range: full) {
            let url = cleanPanURL(ns.substring(with: m.range))
            guard !url.isEmpty else { continue }
            let key = url.lowercased()
            if seen.contains(key) { continue }
            seen.insert(key)

            // 上下文只取链接附近一小段，否则同页多条资源会互相串标题和提取码
            let beforeStart = max(0, m.range.location - 220)
            let beforeCtx = ns.substring(with: NSRange(location: beforeStart,
                                                       length: m.range.location - beforeStart))
            let afterEnd = min(ns.length, m.range.upperBound + 150)
            let afterCtx = ns.substring(with: NSRange(location: m.range.upperBound,
                                                      length: afterEnd - m.range.upperBound))

            let disk = CloudDisk.detect(url) ?? .d13

            // 提取码：先看链接自带参数，再看链接之后的紧邻文字，最后才看前面的
            // 截到下一个链接出现之前，避免把别的资源的提取码串过来
            var pwd = panPassword(in: url)
            if pwd == nil {
                let afterSeg = segmentBeforeNextURL(String(afterCtx.prefix(80)))
                pwd = panPassword(in: decodeEntities(stripTags(afterSeg)))
            }
            if pwd == nil {
                let beforeSeg = segmentAfterLastURL(tail(beforeCtx, 45))
                pwd = panPassword(in: decodeEntities(stripTags(beforeSeg)))
            }
            var pass = pwd ?? ""
            if pass.count > 8 { pass = String(pass.prefix(8)) }

            // 标题：优先用链接前面最近的 <a> 文本，其次看后面
            var title = nearestAnchorTitle(beforeCtx, blacklist: navWords)
            if title.isEmpty { title = nearestAnchorTitle(afterCtx, blacklist: navWords) }
            if title.isEmpty { title = plainFragment(beforeCtx, url: url) ?? "" }
            if title.isEmpty { title = plainFragment(afterCtx, url: url) ?? "" }
            if title.count < 2 { title = "\(disk.label) 资源" }

            out.append(Torrent(name: title, infoHash: "", sizeBytes: 0, seeders: 0, leechers: 0,
                               category: "网盘", added: nil, sourceName: sourceName,
                               webURL: url, catGroup: catGroup.isEmpty ? disk.label : catGroup,
                               panType: disk.rawValue, panPassword: pass))
            if out.count >= 80 { break }
        }
        return out
    }

    /// 取字符串末尾 n 个字符
    private static func tail(_ s: String, _ n: Int) -> String {
        guard s.count > n else { return s }
        return String(s.suffix(n))
    }

    /// 截到第一个新链接出现之前
    private static func segmentBeforeNextURL(_ s: String) -> String {
        guard let r = s.range(of: "http", options: .caseInsensitive) else { return s }
        return String(s[s.startIndex..<r.lowerBound])
    }

    /// 取最后一个链接之后的部分
    private static func segmentAfterLastURL(_ s: String) -> String {
        guard let r = s.range(of: "http", options: [.caseInsensitive, .backwards]) else { return s }
        return String(s[r.lowerBound...])
    }

    /// 在片段里找最后一个像标题的锚点文本
    private static func nearestAnchorTitle(_ chunk: String, blacklist: Set<String>) -> String {
        guard let re = try? NSRegularExpression(pattern: #"<a\s[^>]*>([^<]{3,100})</a>"#,
                                               options: [.caseInsensitive]) else { return "" }
        let ns = chunk as NSString
        let matches = re.matches(in: chunk, options: [], range: NSRange(location: 0, length: ns.length))
        for m in matches.reversed() {
            guard m.numberOfRanges > 1,
                  let t = cleanTitle(ns.substring(with: m.range(at: 1))) else { continue }
            if blacklist.contains(t) { continue }
            if t.count < 3 { continue }
            return t
        }
        return ""
    }

    /// 从纯文本片段里抽一个像标题的短句（没锚点时的兜底）
    private static func plainFragment(_ chunk: String, url: String) -> String? {
        var plain = decodeEntities(stripTags(chunk))
        plain = plain.replacingOccurrences(of: url, with: " ")
        let parts = plain.components(separatedBy: .whitespacesAndNewlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter {
                $0.count >= 3 && $0.count <= 60
                && !$0.lowercased().contains("://")
                && !$0.hasSuffix("）") && !$0.hasPrefix("（")
            }
        return parts.last
    }

    /// 从链接参数或文字里找提取码
    static func panPassword(in text: String) -> String? {
        if let g = firstMatch(#"[?&](?:pwd|password|code|extract_code)=([a-zA-Z0-9]{2,10})"#, in: text),
           let v = g.first, !v.isEmpty { return v }
        if let g = firstMatch(#"(?:提取码|密码|访问码|pwd)[^\x{4e00}-\x{9fff}a-zA-Z0-9]{0,20}([a-zA-Z0-9]{4,8})"#, in: text),
           let v = g.first, !v.isEmpty { return v }
        return nil
    }

    private static func lastMatch(_ pattern: String, in text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        let matches = re.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length))
        guard let m = matches.last, m.numberOfRanges > 1 else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    private struct ApiBayItem: Decodable {
        let id: String?
        let name: String?
        let info_hash: String?
        let leechers: String?
        let seeders: String?
        let num_files: String?
        let size: String?
        let added: String?
        let category: String?
    }

    static func parseAPIBay(_ data: Data, sourceName: String) -> [Torrent] {
        guard let items = try? JSONDecoder().decode([ApiBayItem].self, from: data) else { return [] }
        var out: [Torrent] = []
        out.reserveCapacity(items.count)
        for it in items {
            guard let name = it.name, let hash = it.info_hash else { continue }
            // 空结果哨兵
            if name == "No results returned" { continue }
            if hash.count != 40 { continue }
            if hash == String(repeating: "0", count: 40) { continue }
            let ts = TimeInterval(Double(it.added ?? "0") ?? 0)
            out.append(Torrent(
                name: name,
                infoHash: hash,
                sizeBytes: Int64(Double(it.size ?? "0") ?? 0),
                seeders: Int(it.seeders ?? "0") ?? 0,
                leechers: Int(it.leechers ?? "0") ?? 0,
                category: Self.categoryName(from: it.category ?? "0"),
                added: ts > 0 ? Date(timeIntervalSince1970: ts) : nil,
                sourceName: sourceName
            ))
        }
        return out
    }

    /// apibay 的分类数字 → 中文
    static func categoryName(from code: String) -> String {
        let n = Int(code) ?? 0
        switch n {
        case 100..<200: return "音频"
        case 200..<300: return "视频"
        case 300..<400: return "应用"
        case 400..<500: return "游戏"
        case 500..<600: return "成人"
        case 600..<700: return "其他"
        default: return "其他"
        }
    }

    // MARK: - 抓详情页提取下载链接
    /// 从详情页里找 magnet / ed2k / thunder / .torrent 链接
    func fetchDownloadLinks(from urlStr: String, completion: @escaping ([String]) -> Void) {
        guard let url = URL(string: urlStr) else { completion([]); return }
        var req = makeRequest(url)
        req.timeoutInterval = 10
        session.dataTask(with: req) { data, _, err in
            guard err == nil, let d = data, let html = Self.decodeHTML(d) else {
                DispatchQueue.main.async { completion([]) }
                return
            }
            var links: [String] = []
            var seen = Set<String>()
            let patterns = [
                #"magnet:\?xt=urn:btih:[^"'\s<>&]+"#,
                #"ed2k://[^\s"'<>]+"#,
                #"thunder://[^\s"'<>]+"#,
                #"https?://[^\s"'<>]+\.torrent"#,
                #"https?://(?:pan\.baidu\.com/s/|pan\.quark\.cn/s/|drive\.uc\.cn/s/|(?:www\.)?(?:aliyundrive|alipan)\.com/s/|cloud\.189\.cn/t/|pan\.xunlei\.com/s/|115\.com/s/|(?:www\.)?123pan\.com/s/|(?:[a-z0-9-]+\.)?lanzou[a-z]*\.com/)[^\s"'<>]{1,120}"#
            ]
            let ns = html as NSString
            for p in patterns {
                guard let re = try? NSRegularExpression(pattern: p, options: [.caseInsensitive]) else { continue }
                for m in re.matches(in: html, options: [], range: NSRange(location: 0, length: ns.length)) {
                    let link = Self.decodeEntities(ns.substring(with: m.range))
                    if seen.contains(link) { continue }
                    seen.insert(link)
                    links.append(link)
                }
            }
            DispatchQueue.main.async { completion(links) }
        }.resume()
    }

    // MARK: - 健康检查
    /// 并发探测每个源是否可达，回调在主线程
    func checkHealth(sources: [SearchSource],
                     completion: @escaping ([UUID: Bool]) -> Void) {

        let group = DispatchGroup()
        let lock = NSLock()
        var status: [UUID: Bool] = [:]

        for src in sources {
            // HTML 站点用首页探测（关键词搜索可能合法地返回空结果）
            let probeURL: URL? = (src.kind == .htmlSearch)
                ? src.baseURL
                : src.requestURL(query: "ubuntu", category: "0")
            guard let url = probeURL else {
                lock.lock(); status[src.id] = false; lock.unlock()
                continue
            }
            group.enter()
            var req = makeRequest(url)
            req.timeoutInterval = (src.kind == .panJSON) ? 20 : 8
            let task = session.dataTask(with: req) { data, resp, err in
                defer { group.leave() }
                var ok = false
                if err == nil, let http = resp as? HTTPURLResponse,
                   (200..<400).contains(http.statusCode), let d = data, !d.isEmpty {
                    switch src.kind {
                    case .apibayJSON:
                        ok = !Self.parseAPIBay(d, sourceName: src.name).isEmpty
                    case .htmlSearch:
                        ok = true   // 页面能打开就算可用
                    case .panJSON:
                        ok = !Self.parsePanSou(d, sourceName: src.name).isEmpty
                    }
                }
                let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
                Self.debugLog("健康检查[\(src.name)] code=\(code) ok=\(ok) err=\(err?.localizedDescription ?? "无") size=\(data?.count ?? 0)")
                lock.lock(); status[src.id] = ok; lock.unlock()
            }
            task.resume()
        }

        group.notify(queue: .main) { completion(status) }
    }

    // MARK: - 打开外部链接（网页型源）
    func openInBrowser(url: URL) {
        DispatchQueue.main.async {
            NSWorkspace.shared.open(url)
        }
    }
}
