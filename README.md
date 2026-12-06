# van-quick (QuickBar)

极简、零第三方依赖的 macOS 原生 Swift 启动器（替代 Alfred 常用刚需），支持在任意装有 Xcode Command Line Tools 的 Mac 上一键编译生成 `/Applications/QuickBar.app`。

## 功能特性

- **应用 → 文件 → Chrome Google 搜索**（默认 `⌘ + Space` 呼出）
  - 优先匹配桌面应用（支持首字母与模糊匹配，按使用频次自动加权排序）
  - 其次通过 macOS 原生 Spotlight 索引检索用户目录文件
  - 列表末尾自动兜底用 Google Chrome 进行 Google 搜索
  - `Enter` 打开 / `⌘ + Enter` 在 Finder 中定位 / `⌘1`–`⌘8` 快速触发 / `Esc` 收起
- **多源实时翻译**（`⌥ + ⌘ + Space` 呼出并预填 `y `，或直接输入 `y 文本`）
  - 可在设置中自由切换翻译来源：**有道智云 (Youdao)** 或任意 **OpenAI 兼容大模型 API**（OpenAI / DeepSeek / 通义千问 / Ollama 等）
  - 中英自动互译，`Enter` 复制译文到剪贴板，`⌘ + Enter` 本地朗读发音
- **完整原生 macOS App**
  - 不出现在底部 Dock 栏（纯后台常驻），顶部菜单栏提供「设置…」入口
  - 内置图形化设置窗口：可视化录制快捷键、切换翻译来源、开机自动启动开关、**隐藏顶部菜单栏图标**
  - 隐藏菜单栏图标后，仍可在搜索框按 **`⌘ + ,`** 或输入 **`设置` / `settings`** 随时打开设置窗口
  - 自动生成高清 `AppIcon.icns` 应用图标、`Info.plist`、`PkgInfo` 与本地签名，支持单实例保护

## 快速开始（跨机复用）

前置条件：macOS 13+，已安装 Xcode Command Line Tools（`xcode-select --install`）。

```bash
git clone https://github.com/vancats/van-quick.git
cd van-quick

# 编译生成 /Applications/QuickBar.app，运行自检并启动/重启
./build.sh --self-test --restart
```

常用构建参数：

```bash
./build.sh                      # 原生编译生成 /Applications/QuickBar.app
./build.sh --dmg                # 额外打包 dist/QuickBar.dmg（拖入 Applications 即可安装）
./build.sh --universal          # 编译 arm64 + x86_64 通用二进制（需本机 SDK 支持双架构）
./build.sh --output ./QuickBar.app  # 输出到自定义路径
```

> 首次拷贝到其他 Mac 打开若遇系统未公证提示，右键选「打开」或执行 `xattr -cr /Applications/QuickBar.app`。

## 设置与配置

点击顶部菜单栏放大镜图标 → **设置…**（或在搜索框中按 `⌘ + ,` / 输入 `设置`）即可打开原生设置窗口，支持：

- **快捷键录制**：自定义「呼出搜索框」「直接呼出翻译」快捷键及触发前缀
- **翻译来源切换**：在「有道智云」与「大模型 API (OpenAI 兼容)」间切换并填写凭证
- **显示与启动**：开关「在顶部菜单栏显示图标」和「开机自动启动」

配置文件持久化在 `~/Library/Application Support/QuickBar/config.json`（权限 `600`），格式参考 [config.example.json](config.example.json)。
