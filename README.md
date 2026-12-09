# CodexQuotaMenu

一个原生 macOS 菜单栏工具，用于读取并显示 Codex 的 5 小时额度和周额度。

[![CI](https://github.com/hy123-pixel/CodexQuotaMenu/actions/workflows/ci.yml/badge.svg)](https://github.com/hy123-pixel/CodexQuotaMenu/actions/workflows/ci.yml)
[![Latest Release](https://img.shields.io/github/v/release/hy123-pixel/CodexQuotaMenu)](https://github.com/hy123-pixel/CodexQuotaMenu/releases/latest)

[下载最新版本](https://github.com/hy123-pixel/CodexQuotaMenu/releases/latest) · [查看源代码](https://github.com/hy123-pixel/CodexQuotaMenu)

![CodexQuotaMenu icon](Assets/CodexQuotaMenuIcon-1024.png)

## 截图

菜单栏会直接显示 5 小时和周额度的剩余百分比：

![菜单栏额度状态](Assets/README-menu-bar.png)

点击菜单栏图标后，可以查看详细额度、重置时间、缓存状态和刷新设置：

![CodexQuotaMenu 用量面板](Assets/README-quota-panel.png)

## 功能

- 显示 5 小时额度、周额度、已使用百分比、剩余百分比和预计重置时间。
- 显示本地持久化的消耗曲线：优先使用 5 小时窗口，没有 5 小时窗口时使用 7 天窗口；同时记录 5 小时和周窗口，便于账号额度窗口切换后继续显示历史。
- 曲线会使用 Codex 返回的模型标识进行分段和图例展示；如果当前 app-server 没有返回模型标识，会明确显示模型信息不可用。当前接口提供的是已使用百分比，不是原始 token 数。
- 按 Codex 返回的窗口动态适配账号：Plus 等账号显示 5 小时/周额度，免费账号显示月额度。
- 免费账号在菜单栏显示 `Free · xx%`，直接标识套餐和剩余额度。
- 如果 Plus 账号当前只返回周额度，菜单栏显示 `Plus · 周 xx%`，不会强制显示不存在的 5 小时额度。
- 直接连接本机 Codex `app-server`，不创建第二套登录流程。
- “跟随 Codex（智能）”：收到额度更新通知时立即刷新，没有通知时每 30 秒兜底读取。
- 支持 30 秒、1 分钟、3 分钟、5 分钟和 10 分钟刷新间隔。
- 最近一次成功结果本地缓存；读取失败时明确标记为缓存数据。
- 支持手动刷新和登录时自动启动。
- 每 12 小时自动检查 GitHub Releases；发现新版本后由用户确认下载并更新。
- 下载更新包后校验 GitHub 提供的 SHA-256 摘要，再替换当前 App 并自动重启。
- 使用原生 `NSStatusItem` 状态按钮，让图标和额度文本作为整体水平居中；弹窗打开后会成为当前激活面板，控件和当前刷新选项保持明确的选中状态。
- 提供 macOS 应用图标、状态栏 gauge mark 和统一的弹窗视觉素材。

## 安装

1. 从 [Releases](https://github.com/hy123-pixel/CodexQuotaMenu/releases/latest) 下载 `CodexQuotaMenu-macOS-universal-*.zip`。
2. 解压后将 `CodexQuotaMenu.app` 移动到 `/Applications`。
3. 首次启动如果 macOS 显示安全提示，请在 Finder 中右键 App，选择“打开”。
4. 打开菜单栏中的“登录时自动启动”开关即可。

发布包是 arm64 + x86_64 通用 App，使用本机 ad-hoc 签名，当前未经过 Apple notarization。每个 Release 同时提供 `SHA256SUMS.txt`，可用于校验下载文件。

## 数据与隐私

工具通过本机 Codex CLI 的 JSON-RPC app-server 读取额度：

```text
initialize → initialized → account/rateLimits/read
```

它不会要求 API Key，不会读取或保存认证 token，也不会实现另一套 ChatGPT 登录。应用运行期间复用一个 app-server 进程。

更新检查只访问本项目公开的 GitHub Releases API，不上传额度、认证信息或设备信息。更新不会静默安装，必须由用户点击“下载并更新”确认。

额度字段映射如下：

| Codex 字段 | 显示内容 |
| --- | --- |
| `primary`，`windowDurationMins = 300` | 5 小时额度 |
| `secondary`，`windowDurationMins = 10080` | 周额度 |
| `usedPercent` | 已使用百分比 |
| `resetsAt` | 重置时间 |

## 系统要求

- macOS 13 或更高版本
- Swift 5.9 或更高版本
- 已安装并登录 ChatGPT/Codex，且本机可用 Codex CLI app-server

## 构建

### 使用 Xcode

打开 `CodexQuotaMenu.xcodeproj`，选择 `CodexQuotaMenu` scheme 后运行或构建。

这是仓库的主工程文件；`Package.swift` 主要用于 Swift Package 测试和命令行构建入口。

### 使用命令行

```bash
swift test
./scripts/build_app.sh
open CodexQuotaMenu.app
```

构建脚本使用标准 Xcode 工程生成 Release App，并签名为本机开发用途的 ad-hoc 签名。生成的 App 是 `LSUIElement` 状态栏应用，不会在 Dock 中显示普通窗口。

如果需要登录时自动启动，建议先将 App 复制到 `/Applications`，再在菜单中打开该开关：

```bash
ditto CodexQuotaMenu.app /Applications/CodexQuotaMenu.app
```

## Codex CLI 路径兼容

工具会依次兼容以下来源：

- `CODEX_CLI_PATH` 手动指定路径。
- ChatGPT 新版稳定包装入口：
  `Contents/Resources/codex-cli/bin/codex`。
- ChatGPT 新版嵌套 CLI App：
  `Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex`。
- 旧版：`Contents/Resources/codex`。
- `/Applications/Codex.app` 和用户目录下的 ChatGPT/Codex App。
- Homebrew、MacPorts、常见用户级 Node 安装目录和 `PATH`。

优先使用新版 `codex-cli/bin/codex` 包装入口，以减少对 ChatGPT 内部目录结构的依赖。

## 工程结构

```text
CodexQuotaMenu/
├── CodexQuotaMenu.xcodeproj/       # 标准 Xcode 工程
├── Package.swift                   # Swift Package 入口
├── Assets/                         # 图标和资源
├── Sources/CodexQuotaCore/         # app-server 客户端和额度模型
├── Sources/CodexQuotaMenu/         # SwiftUI 菜单栏界面和状态管理
├── Tests/CodexQuotaCoreTests/      # 单元测试
└── scripts/build_app.sh            # Release 构建脚本
```

`project.yml` 是可选的工程描述文件；仓库已提交生成后的 `.xcodeproj`，不需要安装 XcodeGen 才能打开工程。

## 测试

```bash
swift test
```

测试覆盖额度 JSON 解码、5 小时/周窗口映射、百分比边界保护和稀疏额度更新合并。

## 限制

“跟随 Codex（智能）”是 app-server 通知优先、30 秒兜底，并不是读取 ChatGPT/Codex 主窗口的私有内存状态。Codex CLI 的路径和 app-server 协议属于外部版本依赖，未来版本变化时可能需要更新兼容逻辑。

## 文档

- [当前会话整理](CURRENT_SESSION_SUMMARY.md)
- [变更记录](CHANGELOG.md)
- [贡献说明](CONTRIBUTING.md)
- [安全说明](SECURITY.md)

## 许可证

[MIT License](LICENSE)
