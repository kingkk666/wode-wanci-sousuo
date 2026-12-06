import Foundation

/// 自动更新搜索源地址
/// 磁力站域名经常失效，这里从「地址发布页」里解析最新域名并验证后写回配置
final class SourceUpdater {

    static let shared = SourceUpdater()

    struct UpdateResult {
        var updated: [String] = []     // "源名: 旧地址 → 新地址"
        var stillOk: [String] = []     // 当前地址仍然可用
        var failed: [String] = []      // 没能救活
        var message: String {
            if !updated.isEmpty {
                return "已自动更新 \(updated.count) 个源：" + updated.joined(separator: "；")
            }
            if !stillOk.isEmpty {
                return "源地址全部正常（\(stillOk.count) 个）"
            }
            return "源地址检查完成，未能自动更新"
        }
    }

    // MARK: - 发布页定义
    private struct Publisher {
        let matchName: String       // 配置里源名字包含这个关键字
        let pages: [String]         // 地址发布页
        let searchPath: String      // 搜索接口模板（{q} 为关键词）
        let known: [String]         // 备用候选域名（发布页失效时兜底）
    }

    private let publishers: [Publisher] = [
        Publisher(matchName: "BTSOW",
                  pages: ["https://btsow.icu/?go", "https://tellme.pw/btsow", "https://bt2.btsow.me"],
                  searchPath: "https://{host}/search?key={q}",
                  known: ["so2.btsow.top", "so.btsow.top", "so1.btsow.top", "btsow.lat", "btsow.motorcycles"]),
        Publisher(matchName: "天天磁力",
                  pages: ["https://ttbt.icu", "https://bt.ttbt.xyz", "https://d2.ttbt.me", "https://d3.ttbt.me"],
                  searchPath: "https://{host}/list.php?key={q}",
                  known: ["so.ttbt.top", "d2.ttbt.me", "d3.ttbt.me"])
    ]

    private var session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 8
        cfg.timeoutIntervalForResource = 12
        cfg.connectionProxyDictionary = AppSettings.shared.proxyDictionary
        return URLSession(configuration: cfg)
    }()

    private func rebuildSession() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 8
        cfg.timeoutIntervalForResource = 12
        cfg.connectionProxyDictionary = AppSettings.shared.proxyDictionary
        session.invalidateAndCancel()
        session = URLSession(configuration: cfg)
    }

    private func get(_ urlStr: String, completion: @escaping (String?) -> Void) {
        guard let u = URL(string: urlStr) else { completion(nil); return }
        var r = URLRequest(url: u)
        r.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
                   forHTTPHeaderField: "User-Agent")
        r.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
        session.dataTask(with: r) { data, _, _ in
            guard let d = data else { completion(nil); return }
            let s = String(data: d, encoding: .utf8)
                ?? String(data: d, encoding: .init(rawValue: 0x80000632))
            completion(s)
        }.resume()
    }

    // MARK: - 从发布页提取候选域名
    private func candidateHosts(from body: String) -> [String] {
        var hosts: [String] = []

        // 1) atob("base64") → https://xxx
        let atobPattern = #"atob\(\s*["']([A-Za-z0-9+/=]{8,})["']\s*\)"#
        if let re = try? NSRegularExpression(pattern: atobPattern) {
            let ns = body as NSString
            for m in re.matches(in: body, options: [], range: NSRange(location: 0, length: ns.length)) {
                let b64 = ns.substring(with: m.range(at: 1))
                if let d = Data(base64Encoded: b64 + String(repeating: "=", count: (4 - b64.count % 4) % 4)),
                   let s = String(data: d, encoding: .utf8) {
                    hosts.append(contentsOf: hostsIn(s))
                }
            }
        }

        // 2) spans = "base64"
        let spansPattern = #"spans\s*=\s*["']([A-Za-z0-9+/=]{8,})["']"#
        if let re = try? NSRegularExpression(pattern: spansPattern) {
            let ns = body as NSString
            for m in re.matches(in: body, options: [], range: NSRange(location: 0, length: ns.length)) {
                let b64 = ns.substring(with: m.range(at: 1))
                if let d = Data(base64Encoded: b64 + String(repeating: "=", count: (4 - b64.count % 4) % 4)),
                   let s = String(data: d, encoding: .utf8) {
                    hosts.append(contentsOf: hostsIn(s))
                }
            }
        }

        // 3) 页面里直接出现的域名
        hosts.append(contentsOf: hostsIn(body))

        // 去重、过滤
        var seen = Set<String>()
        return hosts.filter { h in
            guard !seen.contains(h) else { return false }
            seen.insert(h)
            return !h.contains("baidu") && !h.contains("qiankun") && !h.contains("cilizhai")
                && !h.contains("bootcdn") && !h.contains("51.la") && !h.contains("bing")
                && h.contains(".")
        }
    }

    private func hostsIn(_ s: String) -> [String] {
        let pattern = #"https?://([a-zA-Z0-9][a-zA-Z0-9.\-]{3,40}\.[a-z]{2,8})"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let ns = s as NSString
        return re.matches(in: s, options: [], range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range(at: 1)).lowercased() }
    }

    // MARK: - 验证某个 host 的搜索接口是否真能出结果
    private func verify(host: String, searchPath: String, completion: @escaping (Bool) -> Void) {
        let kw = "三体".addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "test"
        let testURL = searchPath.replacingOccurrences(of: "{host}", with: host)
                                 .replacingOccurrences(of: "{q}", with: kw)
        get(testURL) { body in
            guard let body = body, body.count > 800 else { completion(false); return }
            // 1) 有真实磁力结果标记 → 明确可用
            let hasResult = body.contains("btih")
                || body.range(of: #"/hash/[a-f0-9]{40}"#, options: .regularExpression) != nil
                || body.range(of: #"/detail/[a-f0-9]{40}"#, options: .regularExpression) != nil
            if hasResult { completion(true); return }
            // 2) 页面是能用的搜索页（有搜索框/结果容器），只是这个关键词没命中
            let looksLikeSearchPage = body.contains("搜索") || body.contains("search")
                || body.contains("磁力") || body.contains("magnet")
            let notErrorPage = !body.contains("404 Not Found") && !body.contains("访问验证")
                                     && !body.contains("Verification Page")
            completion(looksLikeSearchPage && notErrorPage)
        }
    }

    // MARK: - 主流程
    func run(completion: @escaping (UpdateResult) -> Void) {
        rebuildSession()
        var result = UpdateResult()
        let group = DispatchGroup()
        let lock = NSLock()

        for pub in publishers {
            // 配置里对应哪些源
            let targets = SourceStore.shared.sources.filter { $0.name.contains(pub.matchName) }
            guard !targets.isEmpty else { continue }

            group.enter()
            // 1. 先测当前地址
            let currentHost = targets.first?.baseURL?.host ?? ""
            verify(host: currentHost, searchPath: pub.searchPath) { ok in
                if ok {
                    lock.lock(); result.stillOk.append(pub.matchName); lock.unlock()
                    group.leave()
                    return
                }
                // 2. 当前不可用 → 从发布页找新域名
                let inner = DispatchGroup()
                var candidates: [String] = pub.known
                let cLock = NSLock()

                for page in pub.pages {
                    inner.enter()
                    self.get(page) { body in
                        defer { inner.leave() }
                        guard let body = body else { return }
                        let hs = self.candidateHosts(from: body)
                        cLock.lock()
                        for h in hs where !candidates.contains(h) { candidates.append(h) }
                        cLock.unlock()
                    }
                }
                inner.notify(queue: .global()) {
                    self.tryCandidates(candidates, searchPath: pub.searchPath, index: 0) { found in
                        guard let found = found else {
                            lock.lock(); result.failed.append(pub.matchName); lock.unlock()
                            group.leave()
                            return
                        }
                        // 发现的就是当前地址 → 算「正常」，不算更新
                        if found == currentHost {
                            lock.lock(); result.stillOk.append(pub.matchName); lock.unlock()
                            group.leave()
                            return
                        }
                        // 写回配置
                        for src in targets {
                            let old = src.urlTemplate
                            let newTemplate = pub.searchPath.replacingOccurrences(of: "{host}", with: found)
                                                            .replacingOccurrences(of: "{q}", with: "{query}")
                            SourceStore.shared.update(id: src.id) { $0.urlTemplate = newTemplate }
                            lock.lock()
                            result.updated.append("\(src.name): \(URL(string: old)?.host ?? old) → \(found)")
                            lock.unlock()
                        }
                        group.leave()
                    }
                }
            }
        }

        group.notify(queue: .main) {
            AppSettings.shared.lastUpdateTime = Date()
            completion(result)
        }
    }

    /// 依次验证候选域名，返回第一个可用的
    private func tryCandidates(_ hosts: [String], searchPath: String, index: Int,
                               completion: @escaping (String?) -> Void) {
        guard index < hosts.count else { completion(nil); return }
        let h = hosts[index]
        verify(host: h, searchPath: searchPath) { ok in
            if ok { completion(h) }
            else { self.tryCandidates(hosts, searchPath: searchPath, index: index + 1, completion: completion) }
        }
    }
}
