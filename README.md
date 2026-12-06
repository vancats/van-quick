# van-quick (QuickBar)

极简、零第三方依赖的 macOS 原生 Swift 启动器（替代 Alfred 常用刚需），支持在任意装有 Xcode Command Line Tools 的 Mac 上一键编译生成 `/Applications/QuickBar.app`。

## 功能特性

- **应用 → 文件 → Chrome Google 搜索**（默认 `⌘ + Space` 呼出）
  - 优先匹配桌面应用（支持首字母与模糊匹配，按使用频次自动加权排序）
  - 其次通过 macOS 原生 Spotlight 索引检索用户目录文件
  - 列表末尾自动兜底用 Google Chrome 进行 Google 搜索
  - `Enter` 打开 / `⌘ + Enter` 在 Finder 中定位 / `⌘1`–`⌘8` 快速触发 / `Esc` 收起
- **实时有道翻译**（`⌥ + ⌘ + Space` 呼出并预填 `y `，或直接输入 `y 文本`）
  - 中英自动互译，展示基本释义、音标与网络释义
  - `Enter` 复制译文到剪贴板，`⌘ + Enter` 本地朗读发音
- **完整原生 macOS App**
  - 自动生成高清 `AppIcon.icns` 应用图标、`Info.plist`、`PkgInfo` 与本地签名
  - 单实例保护（已运行时再次打开 `/Applications/QuickBar.app` 会直接呼出搜索框）
  - 菜单栏支持：编辑配置文件、**重载配置**（免重启生效）、重新扫描应用、**开机自动启动**开关
- **附带 `OptVolumeKeys`（可选）**
  - 独立轻量后台服务，提供 `Option + F10 / F11 / F12` 静音与音量 `±10%` 控制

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

## 配置有道翻译与快捷键

配置文件保存在 `~/Library/Application Support/QuickBar/config.json`（首次运行自动创建，也可从菜单栏「编辑配置文件」打开），格式参考 [config.example.json](config.example.json)：

```json
{
  "mainHotkey": "cmd+space",
  "translateHotkey": "opt+cmd+space",
  "translatePrefix": "y ",
  "youdaoAppKey": "YOUR_YOUDAO_APP_KEY",
  "youdaoSecret": "YOUR_YOUDAO_APP_SECRET"
}
```

修改保存后，在顶部菜单栏点击 **重载配置** 即可生效。

## 可选：安装音量快捷键（`Option + F10 / F11 / F12`）

```bash
./OptVolumeKeys/install.sh
```

卸载音量服务：

```bash
launchctl bootout gui/$(id -u)/me.vancats.opt-volume-keys
rm -f ~/Library/LaunchAgents/me.vancats.opt-volume-keys.plist
```
