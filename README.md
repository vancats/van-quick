# van-quick-bar (QuickBar)

轻量、零第三方依赖的 **macOS 原生 Swift 启动器**，专为替代 Alfred 常用高频场景而设计：应用启动、Spotlight 文件检索、Google 搜索与多源实时翻译。

全部代码仅 9 个 Swift 文件，直接调用系统 AppKit / Carbon / CryptoKit / Spotlight 原生接口，**无需辅助功能权限**，在任意装有 Xcode Command Line Tools 的 Mac 上运行 `./build.sh` 即可原生编译生成完整的 `/Applications/QuickBar.app`。

---

## 快速开始（构建与跨机复用）

### 一键安装（推荐）
- **发给 AI 一句话**：
  > 帮我安装 https://github.com/vancats/van-quick-bar 并启动。
- **或终端直接执行**：
  ```bash
  curl -fsSL https://raw.githubusercontent.com/vancats/van-quick-bar/main/install.sh | bash
  ```
  *(Apple Silicon 自动下载校验最新版免装 Xcode，Intel Mac 自动原生编译，同时配置开机自启并启动运行；强制源码编译可加 `-s -- --build`。)*

### 环境要求
- macOS 13.0+（Apple Silicon / Intel 均可原生编译）
- 已安装 Xcode Command Line Tools：
  ```bash
  xcode-select --install
  ```

### 一键编译安装
```bash
git clone https://github.com/vancats/van-quick-bar.git
cd van-quick-bar

# 编译生成 /Applications/QuickBar.app、运行内置自检并自动启动/重启
./build.sh --self-test --restart
```

### 构建与发版选项
```bash
./build.sh                          # 仅原生编译输出到 /Applications/QuickBar.app
./build.sh --self-test --restart    # 编译 + 跑核心自检 + 启动或平滑重启
./build.sh --dmg                    # 额外生成 dist/QuickBar.dmg（拖入 Applications 即可分发安装）
./build.sh --zip                    # 额外生成 dist/QuickBar.zip 与 .sha256 校验文件
./build.sh --universal              # 构建 arm64 + x86_64 通用二进制（需本机 SDK 支持双架构）
./build.sh --output ./QuickBar.app  # 输出到自定义路径

# 发布新版到 GitHub Release（自动编译、打包 zip+sha256、打 tag、上传资产）
./release.sh 1.0.1 "本次更新内容说明"
```

> **跨机拷贝提示**：由于使用本地 ad-hoc 签名（无 Apple Developer ID 公证），如果将 `QuickBar.dmg` 直接拷贝到另一台 Mac 首次打开遇到系统拦截，右键选择「打开」或执行以下命令即可：
> ```bash
> xattr -cr /Applications/QuickBar.app
> ```

---

## 核心特性

### 1. 统一搜索排序：应用 → 文件 → Chrome Google 搜索
- **桌面应用优先 & 自动实时刷新**：自动扫描 `/Applications`、`/System/Applications`、`~/Applications`（含一级子目录），支持全名、前缀、首字母缩写及子序列模糊匹配，并按日常使用频次自动加权排前；内置内核级目录变更监听（`DispatchSource`）与呼出兜底刷新，新安装或卸载的应用无需重启即可立刻搜到。
- **原生 Spotlight 文件检索**：输入 2 个字符后异步调用 macOS `NSMetadataQuery` 检索用户目录文件（自动排除 `~/Library` 与隐藏目录），按最近修改时间排序。
- **Google 搜索兜底**：无需记额外前缀，列表末尾始终提供「用 Chrome 搜索…」兜底项（未安装 Chrome 时自动回退默认浏览器）。

### 2. 多源实时翻译（有道智云 / OpenAI 兼容大模型 API）
- 支持通过独立快捷键（默认 `⌥ + ⌘ + Space`）直接呼出并预填 `y `，或在普通搜索框输入 `y <文本>` 触发。
- 内置自动中英互译判断，支持在设置窗口自由切换翻译来源：
  - **有道智云 (Youdao)**：返回翻译结果、美/英音标、基本释义及网络释义。
  - **大模型 API (OpenAI 兼容)**：兼容 OpenAI、DeepSeek、通义千问、Gemini OpenAI 兼容端点、FoxCode 及本地 Ollama 等所有 Chat Completions 接口，自动补全 `/chat/completions` 路径并剥离 `<think>` 推理标签。
- 按 `Enter` 直接复制译文到剪贴板，按住 `⌥ (Alt)` 点击或按 `⌥ / ⌘ + Enter` 不关闭弹窗并语音播报发音。

### 3. 原生隐身体验与图形化设置
- **高对比度深浅自适应浮窗**：自动跟随系统深色/浅色外观，采用高不透明度底板与清晰描边，即使叠加在全屏视频或鲜艳背景上文字依然锐利可读。
- **不占 Dock 栏**：纯后台常驻（`LSUIElement = true`），呼出设置窗口也不会出现在底部程序坞。
- **顶部菜单栏可控**：默认在顶部菜单栏显示放大镜图标并提供「设置…」入口；支持在设置中一键**隐藏顶部菜单栏图标**。
- **隐藏后的保底入口**：即使关闭了顶部菜单栏图标，仍可随时在搜索框按 **`⌘ + ,`** 或输入 **`设置` / `settings`** 打开设置窗口。
- **可视化快捷键录制**：点击即录组合键，录制期间自动挂起旧热键防误触，保存时若遇冲突会自动提示并回滚，防止失去可用快捷键。
- **实时数学计算、汇率转换与历史记录记忆**：
  - **数学计算**：直接输入算式（如 `12+13*123`、`(100-25)/3`、`2^10`、`50%*200`）实时置顶显示计算结果，按 `Enter` 复制纯数字结果。
  - **汇率转换**：支持中英文与货币符号（如 `100美元`、`100里拉`、`$50`、`100美元换日元`、`500人民币`），覆盖 166 种货币并在本地 `rates.json` 缓存 12 小时，免 Key 秒算、断网可用。
  - **上下文历史记忆**：自动记忆最近 30 条执行记录与成功翻译（即使看完直接按 `Esc` 也会记住），持久化至本地 `history.json`；空框或翻译前缀预填态按 `↑`/`↓`，或任意时刻按 `⌥ + ↑`/`⌥ + ↓` 即可上下切换历史。
- **开发者与日常高频小工具**：
  - **时间戳 ↔ 日期互转**：输入 `now` / `ts` 查看当前时间与秒/毫秒时间戳；输入 10/13 位时间戳或 `YYYY-MM-DD` 日期自动双向互转。
  - **本机局域网 IP**：输入 `ip` 一键查看并复制本机局域网 IPv4 地址。
  - **颜色色块预览与互转**：输入 `#ff6600`、`#f60`、`rgb(255, 102, 0)` 等直接显示圆角色块，并提供 `HEX ↔ RGB ↔ HSL` 互转复制。
  - **编码与单位换算**：`uuid`（生成大小写 UUID）、`b64 <文本>`（Base64 双向编解码）、`url <文本>`（URL 编解码），以及温度/容量/长度/重量常用单位换算（如 `30c`、`2gb`、`10km`、`70kg`）。
- **新机开机自启引导与每小时自动更新**：
  - 新 Mac 首次打开自动弹窗引导开启开机自启（若在 DMG / 下载目录中运行会先提示移入 `/Applications`）。
  - 支持直接读取 GitHub Releases 静态直链 `latest.json` 每小时静默检查一次新版本（免 Token、完全避开 `api.github.com` 60 次/小时限流），弹窗展示更新说明并支持**一键下载、SHA256 校验、签名验证、原子替换并重启**。
- **真正独立的 `.app` 包**：构建脚本自动绘制高清 `AppIcon.icns`、生成 `Info.plist` / `PkgInfo` 并完成本地签名，具备单实例保护（已运行时再次打开 App 直接呼出搜索框）。

---

## 快捷键与交互速查

| 快捷键 / 操作 | 功能说明 |
| :--- | :--- |
| `⌘ + Space`（可自定义） | 呼出 / 收起 QuickBar 搜索框 |
| `⌥ + ⌘ + Space`（可自定义） | 呼出搜索框并预填翻译前缀（默认 `y `，与设置实时同步） |
| `↑` / `↓` 或 `⌃N` / `⌃P` | 上下选择列表项（输入框为空或仅含翻译前缀时按 `↑` 进入历史记录浏览） |
| `⌥ + ↑` / `⌥ + ↓` | 任意时刻向上 / 向下切换输入历史记录 |
| `Enter` / 鼠标点击 | 打开应用 / 打开文件 / Chrome 搜索 / 复制译文、计算、汇率或工具结果 |
| `⌥ + 点击` / `⌥ + Enter` | 翻译模式下不关闭弹窗并语音播报发音（按住 `⌥` 实时提示） |
| `⌘ + Enter` | 在 Finder 中定位应用或文件；翻译模式下不关窗朗读发音 |
| `⌘ + 1` ~ `⌘ + 8` | 直接执行第 1–8 条结果 |
| `⌘ + ,`（搜索框打开时） | 打开 QuickBar 设置窗口 |
| `Esc` | 收起搜索框 / 取消快捷键录制 |
| `⌘ + W`（设置窗口内） | 关闭设置窗口 |

---

## 设置与配置说明

通过顶部菜单栏放大镜图标 → **设置…**（或搜索框按 `⌘ + ,` / 输入 `设置`）打开图形化设置窗口：

1. **快捷键**：点击按钮直接录制「呼出搜索框」「直接呼出翻译」快捷键；「翻译触发前缀」只需填单个字母或词（如 `y` / `t`），会自动带空格触发并与搜索框占位文案实时同步。
2. **翻译来源**：
   - 选择 **有道智云 (Youdao)**：填入 `AppKey` 与 `Secret`。
   - 选择 **大模型 API (OpenAI 兼容)**：填入 `API 地址`（如 `https://api.openai.com/v1` 或中转地址）、`API Key`（本地 Ollama 可留空）和 `模型名称`。
3. **显示与启动**：
   - **在顶部菜单栏显示图标**：取消勾选即可彻底隐身运行。
   - **开机自动启动 QuickBar**：自动管理用户级 LaunchAgent（`~/Library/LaunchAgents/me.vancats.quickbar.plist`），支持仅崩溃重启、主动退出不拉起。
4. **自动更新**：
   - 默认读取 `https://github.com/vancats/van-quick-bar/releases/latest/download/latest.json`，**无需配置 Token，且不占用 `api.github.com` 60 次/小时限额**。
   - 默认每小时静默检查一次，也可随时在顶部菜单栏或设置窗口点击「立即检查更新」。
5. **打开配置文件**：点击设置窗口左下角按钮时，优先调用 **Visual Studio Code**（`com.microsoft.VSCode`）打开 `config.json`（未安装时回退系统默认应用）。

本机配置与缓存数据均保存在本地（权限 `0600`，不会被提交至仓库）：
- 配置文件：`~/Library/Application Support/QuickBar/config.json`（格式参考 [config.example.json](config.example.json)）
- 频次记录：`~/Library/Application Support/QuickBar/usage.json`
- 历史记录：`~/Library/Application Support/QuickBar/history.json`（最近 30 条输入与翻译记录）
- 汇率缓存：`~/Library/Application Support/QuickBar/rates.json`（12 小时本地缓存）
- 运行日志：`~/Library/Logs/quickbar.log` 与 `~/Library/Logs/quickbar.err.log`

---

## 项目结构

```text
van-quick-bar/
├── Sources/
│   ├── Config.swift            # 配置模型、向后兼容解码、热键编解码与持久化
│   ├── MathCalculator.swift    # 纯 Swift 递归下降数学表达式计算器
│   ├── CurrencyConverter.swift # 166 币种实时汇率换算（支持中文别名与 12h 本地缓存）
│   ├── QuickTools.swift        # 时间戳、本机 IP、颜色色块互转、UUID/Base64/URL 与单位换算
│   ├── YoudaoTranslator.swift  # 有道智云 + OpenAI 兼容大模型多源翻译服务
│   ├── SearchEngine.swift      # 应用模糊检索与目录实时监听、频次排序、Spotlight 文件查询与 Chrome 搜索
│   ├── UpdateManager.swift     # GitHub Releases 静态 latest.json 每小时检查、SHA256 校验与一键替换重启
│   ├── SettingsWindow.swift    # 原生设置窗口与可视化快捷键录制控件
│   └── MainApp.swift           # 浮窗 UI、Carbon 全局热键、开机引导、单实例保护与自检入口
├── scripts/
│   └── generate_icon.swift     # 原生 CoreGraphics 生成高清 AppIcon.icns（零外部图片依赖）
├── VERSION                     # 当前语义化版本号（build.sh 与 release.sh 共用）
├── install.sh                  # 一键安装脚本（自动校验下载/源码编译、去隔离并配置开机自启）
├── build.sh                    # 一键编译、生成图标、签名、自检与 DMG/ZIP 打包脚本
├── release.sh                  # 一键发版脚本：构建、生成 latest.json、打 tag 并发布到 GitHub Release
├── config.example.json         # 脱敏配置模板
└── README.md
```

---

## 常见问题

- **快捷键 `⌘ + Space` 注册失败或与 Spotlight 冲突？**
  前往 macOS「系统设置 → 键盘 → 键盘快捷键 → 聚焦（Spotlight）」，取消勾选「显示聚焦搜索」或改用其他快捷键，再在 QuickBar 设置中重新保存即可。
- **隐藏顶部菜单栏图标后如何退出或修改设置？**
  呼出 QuickBar 搜索框后按 `⌘ + ,` 或输入 `设置` 打开设置窗口，重新勾选「在顶部菜单栏显示图标」即可恢复菜单栏菜单。
- **某些新建或隐藏目录的文件搜不到？**
  文件搜索依赖 macOS Spotlight 索引，且默认跳过 `~/Library` 与 `.` 开头的隐藏目录；如新文件刚创建，待 Spotlight 索引更新后即可搜到。
