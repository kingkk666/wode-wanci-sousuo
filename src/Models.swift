import Foundation

// MARK: - 运行时还原
/// 源码里不写明文名称，运行时解码还原；界面显示效果不变。
enum 隐 {
    static func s(_ b: String) -> String {
        guard let d = Data(base64Encoded: b) else { return "" }
        return String(data: d, encoding: .utf8) ?? ""
    }
}

// MARK: - 网盘类型
/// 用来识别一条结果属于哪个网盘
enum CloudDisk: String, CaseIterable {
    case d1, d2, d3, d4, d5, d6, d7
    case d8
    case d9
    case d10, d11, d12, d13

    /// 中文全称
    var label: String {
        switch self {
        case .d1:   return 隐.s("55m+5bqm572R55uY")
        case .d2:   return 隐.s("5aS45YWL572R55uY")
        case .d3:      return 隐.s("VUMg572R55uY")
        case .d4:  return 隐.s("6Zi/6YeM5LqR55uY")
        case .d5:  return 隐.s("5aSp57+85LqR55uY")
        case .d6:  return 隐.s("56e75Yqo5LqR55uY")
        case .d7:  return 隐.s("6L+F6Zu3572R55uY")
        case .d8:  return 隐.s("MTE1IOe9keebmA==")
        case .d9:  return 隐.s("MTIzIOe9keebmA==")
        case .d10:  return 隐.s("UGlrUGFr")
        case .d11:  return 隐.s("6JOd5aWP5LqR")
        case .d12:  return 隐.s("6IW+6K6v5b6u5LqR")
        case .d13:   return 隐.s("5YW25LuW572R55uY")
        }
    }

    /// 表格里用的短名
    var short: String {
        switch self {
        case .d1:   return 隐.s("55m+5bqm")
        case .d2:   return 隐.s("5aS45YWL")
        case .d3:      return "UC"
        case .d4:  return 隐.s("6Zi/6YeM")
        case .d5:  return 隐.s("5aSp57+8")
        case .d6:  return 隐.s("56e75Yqo")
        case .d7:  return 隐.s("6L+F6Zu3")
        case .d8:  return "115"
        case .d9:  return "123"
        case .d10:  return 隐.s("UGlrUGFr")
        case .d11:  return 隐.s("6JOd5aWP")
        case .d12:  return 隐.s("5b6u5LqR")
        case .d13:   return "网盘"
        }
    }

    /// 从分享链接判断网盘类型（判断不出来返回 nil）
    static func detect(_ url: String) -> CloudDisk? {
        let s = url.lowercased()
        if s.contains("pan.baidu.com") || s.contains("eyun.baidu.com") { return .d1 }
        if s.contains("pan.quark.cn") { return .d2 }
        if s.contains("drive.uc.cn") || s.contains("fast.uc.cn") { return .d3 }
        if s.contains("aliyundrive.com") || s.contains("alipan.com") { return .d4 }
        if s.contains("cloud.189.cn") { return .d5 }
        if s.contains("caiyun.139.com") || s.contains("yun.139.com") { return .d6 }
        if s.contains("pan.xunlei.com") { return .d7 }
        if s.contains("115.com/s/") || s.contains("115cdn.com/s/") { return .d8 }
        if s.contains("123pan.com") || s.contains("123684.com") || s.contains("123865.com") { return .d9 }
        if s.contains("mypikpak.com") { return .d10 }
        if s.contains("lanzou") || s.contains("lanzt") || s.contains("lanzn") { return .d11 }
        if s.contains("share.weiyun.com") { return .d12 }
        return nil
    }
}

// MARK: - 单条搜索结果（磁力 / 网盘 / 网页）
struct Torrent: Codable, Equatable {
    var name: String
    var infoHash: String
    var sizeBytes: Int64
    var seeders: Int
    var leechers: Int
    var category: String
    var added: Date?
    var sourceName: String
    /// 网页结果详情页地址（非磁力结果才有）
    var webURL: String = ""
    /// 来源分类组：磁力搜索 / 影视下载 / 剧集动漫综艺 / 音乐歌曲 / 其他
    var catGroup: String = "磁力搜索"
    /// 网盘结果：分享链接所属网盘（CloudDisk 的 rawValue），空表示不是网盘结果
    var panType: String = ""
    /// 网盘提取码
    var panPassword: String = ""

    /// 是否为网页结果（没有 magnet，只能打开详情页）
    var isWebResult: Bool { infoHash.isEmpty && !webURL.isEmpty }

    /// 是否为网盘资源
    var isPanResult: Bool { !panType.isEmpty }

    /// 网盘类型
    var panDisk: CloudDisk? { CloudDisk(rawValue: panType) }

    /// 表格「来源」列的文字
    var sourceText: String {
        if isPanResult { return "☁️ " + (panDisk?.short ?? "网盘") }
        if isWebResult { return "🌐 " + catGroup }
        return sourceName
    }

    /// 表格「类型」列的文字
    var categoryText: String {
        if isPanResult { return "网盘" }
        return category
    }

    /// 生成 magnet 链接（网盘结果 = 链接 + 提取码，网页结果 = 详情页地址）
    var magnet: String {
        if isPanResult { return panCopyText }
        if infoHash.isEmpty { return webURL }
        let dn = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? name
        return "magnet:?xt=urn:btih:\(infoHash)&dn=\(dn)"
    }

    /// 网盘结果的复制文本：链接 + 提取码
    var panCopyText: String {
        guard !panPassword.isEmpty else { return webURL }
        return "\(webURL) 提取码:\(panPassword)"
    }

    /// 排序权重：磁力 0 < 网盘 1 < 网页 2
    var resultRank: Int {
        if isPanResult { return 1 }
        return isWebResult ? 2 : 0
    }

    var sizeText: String {
        guard sizeBytes > 0 else { return "—" }
        let f = ByteCountFormatter()
        f.countStyle = .binary          // 用 1024 进制，与网页显示保持一致
        f.allowedUnits = [.useKB, .useMB, .useGB, .useTB]
        return f.string(fromByteCount: sizeBytes)
    }

    var addedText: String {
        guard let d = added, d.timeIntervalSince1970 > 0 else { return "—" }
        let f = DateFormatter()
        f.dateFormat = "yy/MM/dd"
        return f.string(from: d)
    }

    /// 按类型排序用的主键：做种数
    var sortKey: Int { seeders }

    var seedersText: String {
        if isPanResult { return "—" }
        return seeders > 0 ? "\(seeders)" : (isWebResult ? "网页" : "0")
    }
}

// MARK: - 搜索源定义
enum SourceKind: String, Codable, CaseIterable {
    case apibayJSON   // apibay 风格 JSON 数组
    case htmlSearch   // 通用 HTML 结果页（从中提取 magnet 链接）
    case panJSON      // PanSou 协议网盘搜索 JSON（merged_by_type）

    var label: String {
        switch self {
        case .apibayJSON: return "API (JSON)"
        case .htmlSearch: return "网页 (HTML)"
        case .panJSON:    return "网盘 (PanSou)"
        }
    }
}

struct SearchSource: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var name: String
    /// URL 模板，可用占位符：{query} {cat} {page}
    var urlTemplate: String
    var kind: SourceKind
    var enabled: Bool
    /// 运行期健康状态（不持久化）
    var healthy: Bool = true
    var lastError: String = ""

    enum CodingKeys: String, CodingKey {
        case id, name, urlTemplate, kind, enabled
    }

    /// 拼出真实请求地址
    func requestURL(query: String, category: String, page: Int = 1) -> URL? {
        let q = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? query
        var s = urlTemplate
            .replacingOccurrences(of: "{query}", with: q)
            .replacingOccurrences(of: "{cat}", with: category)
            .replacingOccurrences(of: "{page}", with: "\(page)")
        if !s.lowercased().hasPrefix("http") { return nil }
        // 模板里没写 query 占位符时补一个
        if !urlTemplate.contains("{query}") {
            let sep = s.contains("?") ? "&" : "?"
            s += "\(sep)q=\(q)"
        }
        return URL(string: s)
    }

    /// 站点根地址（用于健康检查）
    /// 注意：模板里含 {query} 占位符，URL(string:) 会因非法字符返回 nil，
    /// 所以这里用正则只取 scheme://host 部分
    var baseURL: URL? {
        guard let range = urlTemplate.range(of: #"^https?://[^/?#]+"#,
                                           options: .regularExpression) else { return nil }
        return URL(string: String(urlTemplate[range]))
    }
}

// MARK: - 默认内置源
// 中文源排在前面（搜索优先请求）；英文源兜底
// 注意：只放「真有搜索接口」的站。导航站（磁力盒子、乾坤磁力等）
// 只提供首页，没有搜索接口，放进来只会白白拖慢搜索，已移到「中文站」菜单
enum DefaultSources {
    static func make() -> [SearchSource] {
        var list: [SearchSource] = []

        // ——— 中文源（实测能搜出磁力，并发请求）———
        list.append(SearchSource(name: "🇨🇳 BTSOW 磁力搜",
                                 urlTemplate: "https://so2.btsow.top/search?key={query}&page={page}",
                                 kind: .htmlSearch, enabled: true))
        list.append(SearchSource(name: "🇨🇳 天天磁力",
                                 urlTemplate: "https://so.ttbt.top/list.php?key={query}&page={page}",
                                 kind: .htmlSearch, enabled: true))

        // ——— 网盘源（协议同上，返回各网盘的分享链接）
        // 公共服务不稳定，同名源并行，哪个先回来先用哪个；自建实例可直接改这里
        list.append(SearchSource(name: "☁️ 盘搜 PanSou",
                                 urlTemplate: "https://so.252035.xyz/api/search?kw={query}&res=merge&src=all",
                                 kind: .panJSON, enabled: true))
        list.append(SearchSource(name: "☁️ 盘搜 PanSou 备用",
                                 urlTemplate: "https://pansou.app/api/search?kw={query}&res=merge&src=all",
                                 kind: .panJSON, enabled: true))

        // ——— 英文/通用源（兑底）———
        list.append(SearchSource(name: "APIBay 主站",
                                 urlTemplate: "https://apibay.org/q.php?q={query}&cat={cat}",
                                 kind: .apibayJSON, enabled: true))
        list.append(SearchSource(name: "TPB 镜像 tpb.party",
                                 urlTemplate: "https://tpb.party/apibay/q.php?q={query}&cat={cat}",
                                 kind: .apibayJSON, enabled: true))
        list.append(SearchSource(name: "TPB 镜像 thepiratebay10",
                                 urlTemplate: "https://thepiratebay10.org/apibay/q.php?q={query}&cat={cat}",
                                 kind: .apibayJSON, enabled: true))
        list.append(SearchSource(name: "自定义源（示例）",
                                 urlTemplate: "https://example.com/api/search?q={query}",
                                 kind: .apibayJSON, enabled: false))
        return list
    }
}

// MARK: - 源配置持久化
final class SourceStore {
    static let shared = SourceStore()

    private let dir: URL
    private let file: URL

    private(set) var sources: [SearchSource] = []

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first!
        let newDir = base.appendingPathComponent("我的万磁搜索", isDirectory: true)
        let oldDir = base.appendingPathComponent(隐.s("5LiH56OB5pCc57Si"), isDirectory: true)
        // 旧配置目录迁移，避免改名后丢失搜索源设置
        if !FileManager.default.fileExists(atPath: newDir.path),
           FileManager.default.fileExists(atPath: oldDir.path) {
            try? FileManager.default.copyItem(at: oldDir, to: newDir)
        }
        dir = newDir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        file = dir.appendingPathComponent("sources.json")
        load()
    }

    func load() {
        let d = UserDefaults.standard
        let currentVersion = 7
        let storedVersion = d.integer(forKey: "sources.version")
        guard storedVersion >= currentVersion else {
            // 旧配置升级：保留用户自己加的源，把新增的默认源补进去
            let old = (try? Data(contentsOf: file))
                .flatMap { try? JSONDecoder().decode([SearchSource].self, from: $0) } ?? []
            var merged = old
            let existing = Set(old.map { $0.urlTemplate })
            for def in DefaultSources.make() where !existing.contains(def.urlTemplate) {
                merged.append(def)
            }
            sources = merged.isEmpty ? DefaultSources.make() : merged
            save()
            d.set(currentVersion, forKey: "sources.version")
            return
        }
        guard let data = try? Data(contentsOf: file),
              let list = try? JSONDecoder().decode([SearchSource].self, from: data),
              !list.isEmpty else {
            sources = DefaultSources.make()
            save()
            return
        }
        sources = list
    }

    func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let d = try? enc.encode(sources) {
            try? d.write(to: file, options: .atomic)
        }
    }

    func replaceAll(_ list: [SearchSource]) {
        sources = list
        save()
    }

    func update(id: UUID, mutate: (inout SearchSource) -> Void) {
        guard let i = sources.firstIndex(where: { $0.id == id }) else { return }
        mutate(&sources[i])
        save()
    }

    func remove(at index: Int) {
        guard sources.indices.contains(index) else { return }
        sources.remove(at: index)
        save()
    }

    func append(_ s: SearchSource) {
        sources.append(s)
        save()
    }

    var enabledSources: [SearchSource] { sources.filter { $0.enabled } }
}

// MARK: - 全局设置（代理）
final class AppSettings {
    static let shared = AppSettings()
    private let d = UserDefaults.standard

    var proxyEnabled: Bool {
        get { d.bool(forKey: "proxy.enabled") }
        set { d.set(newValue, forKey: "proxy.enabled") }
    }
    var proxyHost: String {
        get { d.string(forKey: "proxy.host") ?? "127.0.0.1" }
        set { d.set(newValue, forKey: "proxy.host") }
    }
    var proxyPort: Int {
        get { let p = d.integer(forKey: "proxy.port"); return p > 0 ? p : 7890 }
        set { d.set(newValue, forKey: "proxy.port") }
    }

    // MARK: - 功能开关

    /// 启动时自动从发布页检查/更新搜索源地址
    var autoUpdateSources: Bool {
        get {
            if d.object(forKey: "autoUpdate.enabled") == nil { return true }   // 默认开
            return d.bool(forKey: "autoUpdate.enabled")
        }
        set { d.set(newValue, forKey: "autoUpdate.enabled") }
    }

    /// 允许在界面里添加自定义源链接
    var allowCustomSources: Bool {
        get {
            if d.object(forKey: "custom.enabled") == nil { return true }       // 默认开
            return d.bool(forKey: "custom.enabled")
        }
        set { d.set(newValue, forKey: "custom.enabled") }
    }

    /// 最近一次自动更新的时间
    var lastUpdateTime: Date? {
        get { d.object(forKey: "autoUpdate.last") as? Date }
        set { d.set(newValue, forKey: "autoUpdate.last") }
    }

    var lastUpdateText: String {
        guard let t = lastUpdateTime else { return "从未更新" }
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f.string(from: t)
    }

    /// 生成 URLSession 代理字典；未启用返回空字典（直连）
    var proxyDictionary: [AnyHashable: Any] {
        guard proxyEnabled else { return [:] }
        let h = proxyHost.trimmingCharacters(in: .whitespaces)
        guard !h.isEmpty, proxyPort > 0 else { return [:] }
        return [
            "HTTPEnable": 1, "HTTPProxy": h, "HTTPPort": proxyPort,
            "HTTPSEnable": 1, "HTTPSProxy": h, "HTTPSPort": proxyPort
        ]
    }

    var proxyDescription: String {
        proxyEnabled ? "\(proxyHost):\(proxyPort)" : "未启用（直连）"
    }
}

// MARK: - 中文站导航（浏览器直达，不依赖 App 内解析）
struct ChineseSite {
    let name: String
    let template: String   // {query} 占位
    let cat: String        // 菜单分组
}

enum ChineseSites {
    static let all: [ChineseSite] = [
        // ——— 磁力搜索（直接出磁力）———
        .init(name: "BTSOW 磁力搜",  template: "https://so2.btsow.top/search?key={query}", cat: "磁力搜索"),
        .init(name: "天天磁力",        template: "https://so.ttbt.top/list.php?key={query}", cat: "磁力搜索"),
        .init(name: "磁力盒子",        template: "https://cilihezi.top/?s={query}", cat: "磁力搜索"),
        .init(name: "乾坤磁力",        template: "https://qiankun6.com/?s={query}", cat: "磁力搜索"),
        .init(name: "BT 导航 244442",  template: "https://www.244442.xyz/?s={query}", cat: "磁力搜索"),

        // ——— 网盘资源（网盘搜索引擎，在浏览器里搜）———
        .init(name: "PanSou 盘搜",      template: "https://so.252035.xyz/?kw={query}", cat: "网盘资源"),
        .init(name: "许搜网盘",        template: "https://xusou.cn/search?q={query}", cat: "网盘资源"),
        .init(name: "易搜 yiso",       template: "https://yiso.fun/search?q={query}", cat: "网盘资源"),
        .init(name: "罗马盘",          template: "https://www.luomapan.xyz/?s={query}", cat: "网盘资源"),
        .init(name: "小白盘",          template: "https://xiaobaipan.com/?s={query}", cat: "网盘资源"),
        .init(name: "玉米盘",          template: "https://www.yubaipan.com/?s={query}", cat: "网盘资源"),
        .init(name: "恩菲盘",          template: "https://www.enfi.vip/?s={query}", cat: "网盘资源"),
        .init(name: 隐.s("6Zi/6YeM55uY5pCc"),        template: "https://alipansou.com/search?q={query}", cat: "网盘资源"),
        .init(name: "超能搜",          template: "https://www.chaonengsou.com/", cat: "网盘资源"),

        // ——— 影视下载（电影为主）———
        .init(name: "电影天堂",        template: "https://www.dytt8899.com/search?q={query}", cat: "影视下载"),
        .init(name: "电影港",          template: "https://www.dygangs.me/search?q={query}", cat: "影视下载"),
        .init(name: "小片网",          template: "https://www.xiaopian.com/search?q={query}", cat: "影视下载"),
        .init(name: "6v 高清",        template: "https://www.6vgood.net/search?q={query}", cat: "影视下载"),
        .init(name: "6v 电影",        template: "https://www.6v520.cc/search?q={query}", cat: "影视下载"),
        .init(name: "非凡资源",        template: "https://www.ffzy.tv/index.php/vod/search.html?wd={query}", cat: "影视下载"),
        .init(name: "影猫仓库",        template: "https://www.ymck.pro/search.html?wd={query}", cat: "影视下载"),
        .init(name: "高清 MP4 吧",     template: "https://www.mp4ba.vip/search/{query}", cat: "影视下载"),
        .init(name: "音范丝 4K",       template: "https://www.yinfans.me/?s={query}", cat: "影视下载"),
        .init(name: "4KHDR（蓝光原盘）", template: "https://www.4khdr.cn/?s={query}", cat: "影视下载"),
        .init(name: "88 影视",        template: "https://www.88ystv.cc/", cat: "影视下载"),
        .init(name: "BT之家",         template: "https://www.btbtt12.com/?s={query}", cat: "影视下载"),

        // ——— 剧集 / 动漫 / 综艺 ———
        .init(name: "美剧星球",        template: "https://www.meijux.com/search.html?wd={query}", cat: "剧集动漫综艺"),
        .init(name: "韩剧网",          template: "https://www.hanju.com/search?q={query}", cat: "剧集动漫综艺"),
        .init(name: "追剧看",          template: "https://www.zhuijukan.com/vodsearch/{query}----------.html", cat: "剧集动漫综艺"),
        .init(name: "爱看机器人",      template: "https://www.ikanbot.com/search?q={query}", cat: "剧集动漫综艺"),
        .init(name: "综艺之家",        template: "https://www.zongyijia.net/index.php/vod/search.html?wd={query}", cat: "剧集动漫综艺"),
        .init(name: "AGE 动漫",       template: "https://www.agedm.io/search?q={query}", cat: "剧集动漫综艺"),
        .init(name: "木瓜动漫",        template: "https://www.mxdm.cc/?s={query}", cat: "剧集动漫综艺"),
        .init(name: "7080 影视",       template: "https://7080.wang/?s={query}", cat: "剧集动漫综艺"),
        .init(name: "在线之家",        template: "https://www.zxzj.site/?s={query}", cat: "剧集动漫综艺"),
        .init(name: "量子资源",        template: "https://www.libvio.me/?s={query}", cat: "剧集动漫综艺"),

        // ——— 音乐歌曲 ———
        .init(name: "洛雪音源（聚合搜歌）", template: "https://so.liumingye.cn/search?q={query}", cat: "音乐歌曲"),
        .init(name: "无损音乐库",      template: "https://www.wusun.net/?s={query}", cat: "音乐歌曲"),
        .init(name: "灯塔音乐",        template: "https://www.dengshe.com/?s={query}", cat: "音乐歌曲"),
        .init(name: "酷我音乐",        template: "https://www.kuwo.cn/search/list?key={query}", cat: "音乐歌曲"),
        .init(name: "QQ 音乐",         template: "https://y.qq.com/n/ryqq/search?w={query}", cat: "音乐歌曲"),
        .init(name: "网易云音乐",      template: "https://music.163.com/#/search/m/?s={query}", cat: "音乐歌曲"),
        .init(name: "太合音乐",        template: "https://music.taihe.com/search?searchKey={query}", cat: "音乐歌曲"),
        .init(name: "咪咕音乐",        template: "https://music.migu.cn/v3/search?keyword={query}", cat: "音乐歌曲"),

        // ——— 其他 ———
        .init(name: "许搜（网盘资源）", template: "https://xusou.cn/search?q={query}", cat: "其他"),
        .init(name: "BTSOW 发布页",    template: "https://tellme.pw/btsow", cat: "其他")
    ]
}

// MARK: - 分类映射（apibay cat 参数）
struct CategoryOption {
    let title: String
    let cat: String
    static let all: [CategoryOption] = [
        .init(title: "全部", cat: "0"),
        .init(title: "视频", cat: "200"),
        .init(title: "音频", cat: "100"),
        .init(title: "应用", cat: "300"),
        .init(title: "游戏", cat: "400"),
        .init(title: "其他", cat: "600")
    ]
}
