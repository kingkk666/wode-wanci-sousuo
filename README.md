# 我的万磁搜索（wode-wanci-sousuo）

macOS 上的磁力搜索工具。

---

## 直接下载

去 [Releases 页面](https://github.com/kingkk666/wode-wanci-sousuo/releases) 下载 `wode-wanci-sousuo-1.1.0.dmg`，双击打开，把 app 拖进「应用程序」。

**第一次打开要右键点图标 → 打开**（没做 Apple 开发者签名，直接双击会被系统拦）。
或者执行：

```bash
xattr -dr com.apple.quarantine /Applications/我的万磁搜索.app
```

---

## 先说清楚

**我不会英语，没有学历，用的是一台低配的旧 Mac。**

这个软件是用中文在终端里跟 AI 对话做出来的，**离"成品"差得远**。

如果你觉得哪里能用，尽管拿去改。

---

## 怎么用

**软件界面只有中文，没有其他语言版本。**

1. 双击 DMG，把「我的万磁搜索」拖进「应用程序」
2. 右键点图标 → 打开（第一次必须这样）
3. 搜索框输入关键词，回车

| 操作 | 作用 |
|---|---|
| 双击结果行 | 复制磁力链接 / 打开网页 |
| ⌘ 点选多行 | 批量复制磁力 |
| 「打开链接」 | 磁力交给下载工具 |
| ⌘[ / ⌘] | 上一页 / 下一页 |
| 触控板左右滑 | 翻页 |
| ⌘, | 源管理（加源、设代理、开关） |
| 菜单「中文站」 | 37 个站，一键用浏览器搜索 |
| ⌘N | 添加源链接 |
| ⌘U | 检查源地址更新 |

---

## 自己编译

```bash
git clone https://github.com/kingkk666/wode-wanci-sousuo.git
cd wode-wanci-sousuo
chmod +x build.sh
./build.sh
```

产物在 `dist/` 目录里。不需要装完整 Xcode，命令行工具就够（`xcode-select --install`）。

---

## 开源协议

MIT，随便用、随便改，出问题我不管。
