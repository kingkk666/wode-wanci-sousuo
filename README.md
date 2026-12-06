# 我的万磁搜索（wode-wanci-sousuo）

macOS 上的磁力搜索小工具。

原来 Windows 上有个 `万磁搜索.exe`，里面的搜索源全部失效了（4 个域名都打不开或跳广告），
而且它是 Windows 程序，Mac 上用不了。所以我把整个程序重写了一遍，做成 Mac 能用的版本。

---

## 先说清楚：这软件不完善

**我不会英语，没有学历，用的是一台低配的旧 Mac（2015 年左右的 Intel 机器）。**

这个软件是边学边做出来的，能跑、能搜到东西，但**离"成品"差得远**。下面这些我都知道：

| 已知问题 | 说明 |
|---|---|
| 只能搜到 2 个中文源 | 国内能连上的中文磁力站只剩 BTSOW 和天天磁力两个域名，其余全被封或跑路 |
| 中文结果质量差 | 那两个源是分词模糊匹配，搜「流浪地球」会匹配到只含「流浪」或「地球」的无关内容 |
| 影视站没有直链 | 加了 22 个影视站，但它们详情页基本只有在线播放（m3u8），不能直接下载 |
| 界面很朴素 | 就是原生控件拼的，没做设计，不漂亮 |
| 只有 ad-hoc 签名 | 没做 Apple 公证，第一次打开要右键 → 打开 |
| 翻页不完美 | APIBay 源不支持分页，翻页时会重复返回同样的结果（被去重掉） |
| 代码写得乱 | 变量命名、注释都不够好，很多地方是"能跑就行" |

如果你觉得哪里能用，尽管拿去改。

---

## 直接下载（不想自己编译的话）

去 [Releases 页面](https://github.com/kingkk666/wode-wanci-sousuo/releases) 下载 `wode-wanci-sousuo-1.0.0.dmg`，双击打开，把 app 拖进「应用程序」。

**第一次打开要右键点图标 → 打开**（没有 Apple 开发者签名，直接双击会被系统拦）。
或者执行：

```bash
xattr -dr com.apple.quarantine /Applications/我的万磁搜索.app
```

---

## 用什么做的

### 工具

- **语言**：Swift 5.8（纯 AppKit，没有用 SwiftUI、没有 Electron、没有 WebView）
- **编译器**：macOS 自带的 `swiftc`，**没有用 Xcode 的工程文件**，就是几个 `.swift` 文件加一个 `build.sh`
- **系统**：macOS 13.7.8，Intel x86_64
- **打包**：`lipo` 合并 universal2（Intel + Apple Silicon 通用）、`iconutil` 生成图标、`hdiutil` 打 DMG

### 人工智能助手

代码是在 **AI 编程助手**（在终端里对话的那种）帮助下一点点写出来的。
我自己能看懂大概逻辑，但很多 Swift 语法的细节是问出来的。

### 图标

图标是**用代码画的**（`tools/make-icon.swift`）：CoreGraphics 画金色渐变圆角矩形，中间写一个青色的「万」字。
用 AI 生图试过两次，颜色总是不对（字母被渲染成黄绿色），最后干脆自己画，颜色才精确。

### 项目结构

```
wode-wanci-sousuo/
├── src/
│   ├── main.swift            # 程序入口、菜单栏
│   ├── Models.swift          # 数据模型、配置持久化、开关设置
│   ├── SearchService.swift   # 多源并发请求、JSON/HTML 解析、健康检查
│   ├── SourceUpdater.swift   # 从发布页自动解析新域名
│   ├── MainWindow.swift      # 主窗口、结果表格、翻页
│   ├── SourceEditor.swift    # 源管理界面
│   └── AddSourceSheet.swift  # 添加源链接弹窗
├── tools/
│   └── make-icon.swift       # 图标绘制脚本
├── build.sh                  # 一键编译 + 打包
├── icon/
│   └── AppIcon.icns
└── README.md
```

---

## 怎么编译

```bash
git clone https://github.com/kingkk666/wode-wanci-sousuo.git
cd wode-wanci-sousuo
chmod +x build.sh
./build.sh
```

产物在 `dist/`：

- `dist/我的万磁搜索.app`
- `dist/我的万磁搜索.dmg`

不需要安装 Xcode，只要有命令行工具（`xcode-select --install`）就行。

---

## 怎么上传到 GitHub 的

用的是 GitHub 官方的命令行工具 `gh`：

```bash
# 1. 装 gh（用 Homebrew）
brew install gh

# 2. 登录（会打开浏览器让你授权）
gh auth login

# 3. 在这个项目文件夹里初始化并推送
git init
git add .
git commit -m "first commit"
gh repo create wode-wanci-sousuo --public --source=. --push
```

以后改完代码，再提交推送：

```bash
git add .
git commit -m "改了什么"
git push
```

如果用不惯命令行，也可以直接在 github.com 网页上点「New repository」，
然后把文件夹拖进 GitHub Desktop 软件里上传。

---

## 怎么用

1. 下载 `我的万磁搜索.dmg`，双击打开
2. 把「我的万磁搜索」拖进「应用程序」
3. **第一次打开要右键点图标 → 打开**（因为没有 Apple 开发者签名，直接双击会被系统拦）
4. 搜索框输入关键词，回车

| 操作 | 作用 |
|---|---|
| 双击结果行 | 复制磁力链接 / 打开网页 |
| ⌘ 点选多行 | 批量复制磁力 |
| 「打开链接」 | 磁力交给下载器（迅雷、qBittorrent 等） |
| ⌘[ / ⌘] | 上一页 / 下一页 |
| 触控板左右滑 | 翻页 |
| ⌘, | 源管理（加源、设代理、开关） |
| 菜单「中文站」 | 37 个站，一键用浏览器搜索 |
| ⌘N | 添加源链接 |
| ⌘U | 检查源地址更新 |

---

## 搜索源

| 源 | 类型 | 情况 |
|---|---|---|
| 🇨🇳 BTSOW 磁力搜 `so2.btsow.top` | 网页解析 | ✅ 能搜中文，支持翻页 |
| 🇨🇳 天天磁力 `so.ttbt.top` | 网页解析 | ✅ 能搜中文，支持翻页 |
| APIBay 主站 `apibay.org` | JSON | ✅ 只能搜英文 |
| TPB 镜像 `tpb.party` / `thepiratebay10.org` | JSON | ❌ 国内要开代理 |

这两个中文源不是从任何「磁力站大全」里抄来的，是我一层层解出来的：

```
cilihezi.top 首页 94 个入口
  → 每个入口页里的 readablePath（真实域名）
  → 那些域名又是「地址发布页」，真实地址藏在 JS 的 atob("base64") 里
  → 解出 d2.ttbt.me / tt8.ttcl.cc / bt1.btsow.me
  → 再解一层：so.ttbt.top / so2.btsow.top
  → 从 main.min.js / common.min.js 里找到搜索接口 /list.php?key= 和 /search?key=
```

---

## 开源协议

随便用，随便改，出问题我不管（MIT）。
