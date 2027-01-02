<div align="center">

<img src=".github/assets/logo.png" width="96" alt="Python Runner"/>

# Python Runner

**Android 端 Python 脚本运行器 —— 写脚本、跑脚本、管依赖、连 AI**

[![Release](https://img.shields.io/github/v/release/daozhang66/python_runner?color=2ea44f&label=%E6%9C%80%E6%96%B0%E7%89%88%E6%9C%AC)](https://github.com/daozhang66/python_runner/releases/latest)
[![CI](https://img.shields.io/github/actions/workflow/status/daozhang66/python_runner/ci.yml?branch=main&label=CI)](https://github.com/daozhang66/python_runner/actions/workflows/ci.yml)
[![License](https://img.shields.io/badge/License-GPL--3.0--only-blue)](./LICENSE)
[![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![Platform](https://img.shields.io/badge/Platform-Android-3DDC84?logo=android&logoColor=white)](https://www.android.com)
[![Stars](https://img.shields.io/github/stars/daozhang66/python_runner?style=social)](https://github.com/daozhang66/python_runner/stargazers)

[English](./README_en.md) | 简体中文

**[⬇️ 下载最新版](https://github.com/daozhang66/python_runner/releases/latest)** · [🤖 MCP 接入](#-mcp-接入) · [🛠 从源码构建](#-从源码构建)

</div>

---

## ✨ 功能一览

| | 功能 | 说明 |
|---|---|---|
| 📝 | **脚本管理** | 新建 / 编辑 / 分组 / 置顶 / 批量操作，列表与宫格双视图 |
| 📁 | **文件管理** | 浏览应用与项目目录，高亮查看、编辑并保存代码文件 |
| 🖥️ | **运行控制台** | 实时 stdout / stderr，`input()` 交互，日志搜索与错误过滤 |
| 💻 | **终端与 SSH** | 本机 shell、Debian 与 SSH 终端，多会话标签，触摸选择 / 复制 / 粘贴，SSH 文件上传与下载 |
| 📚 | **库管理** | pip 安装 / 卸载 / 更新、搜索、批量与方案安装、换源测速、孤儿依赖清理 |
| ⚙️ | **双运行时** | Chaquopy 轻量快速；Linux-like（Debian + proot）兼容性更强 |
| 🌐 | **网络调试** | 自动记录 Python HTTP 请求，支持详情查看与全局请求覆盖 |
| 🤖 | **MCP 服务** | 外部 AI 通过 MCP 协议操作脚本与终端，权限开关、暂停键和完整日志全程可控 |
| 🩺 | **日志诊断** | 应用日志跨重启保留，崩溃与脚本错误记录，一键导出 |
| 📜 | **终端 / AI 日志** | 终端页、AI 对话、AI 操作三套日志，分片压缩，简略 / 标准 / 详细三档，终端输出可回放，可导出与删除 |

## 🤖 MCP 接入

Python Runner 内置 MCP（Model Context Protocol）服务器，Claude Desktop、Cursor 等外部 AI 客户端可以通过标准 MCP 协议直接操作 App：

- 📖 **读写脚本**：创建脚本、读取与修改代码、保存文件
- ▶️ **运行**：运行脚本或项目型脚本组，支持交互式 `input()`
- 📦 **装库**：查询与安装 Python 包
- 🌐 **网络记录**：查看脚本的网络请求记录
- 💻 **终端**：AI 可打开本机终端、发命令、读输出；遇到密码提示不会去猜，而是通知你回到应用里输入（需在 MCP 设置里开启「终端」权限，默认关闭）

安全机制：**令牌鉴权**、**按权限开关管控敏感操作**、**仅本机访问开关**、**敏感信息脱敏**、**密码输入不进日志**、**持久的 AI 操作日志**，每一步都在你的掌控之中。

在应用的 **设置 → MCP** 中开启服务后，将以下配置加入你的 AI 客户端：

```json
{
  "mcpServers": {
    "python-runner": {
      "type": "http",
      "url": "http://<手机IP>:37891/mcp",
      "headers": {
        "Authorization": "Bearer <在 MCP 设置页生成的访问令牌>"
      }
    }
  }
}
```

## 🚀 快速开始

1. 从 [Releases](https://github.com/daozhang66/python_runner/releases/latest) 下载并安装 APK
2. 新建一个脚本，选择 **Chaquopy** 运行时，开箱即跑
3. 需要更复杂的依赖？到 **设置 → 运行环境** 安装 Linux-like 环境（Debian + proot）

## 🐍 两个 Python 版本

每次发布同时提供两个 APK：

| APK | Python | 说明 |
|---|---|---|
| `…-py3.11.apk` | 3.11 | 默认版本 |
| `…-py3.10.apk` | 3.10 | 可 pip 安装官方 SciPy / scikit-learn 的 Android 轮子 |

应用内更新只会提供与你当前安装相同 Python 版本的 APK，不会悄悄换版本；两个版本签名相同，可互相覆盖安装。

## ⚙️ 双运行时

| | Chaquopy | Linux-like |
|---|---|---|
| 环境 | 内置于 APK，开箱即用 | Debian rootfs + proot |
| 启动速度 | ⚡ 快 | 稍慢，首次需安装环境 |
| pip 包 | 常用纯 Python 包为主 | 兼容性更强，支持更多系统依赖 |
| 项目型脚本组 | — | ✅ 支持项目内文件浏览与模块导入 |

### 科学计算包（optiland、vtk、numba）

- `optiland` 依赖 `vtk` 和 `numba`，在 Chaquopy 环境里会因依赖解析失败而装不上，请改用 Linux-like（Debian）运行时安装。
- `vtk` 和 `numba`（含 `llvmlite`）在 PyPI 提供 Linux aarch64 预编译包，Debian 里一般不用在手机上编译；体积较大，请留足空间和流量。
- 旧版本的包或很新的 Python 可能没有预编译包，pip 会尝试从源码编译，`vtk` 从源码编译在手机上不现实。

## 📚 库管理

页面分四个标签，两个运行时共用。

- **库**：已装的包和安装位置（Debian 下与 `pip list` 一致）；检测更新、更新、修复、卸载、复制清单；点一个包可加入预热。
- **搜索**：按准确名称查版本和简介后安装；下载名称索引（约 8 MB）后支持模糊匹配。
- **安装**：切换装包源并做下载测试、自定义 `https` 源、批量安装、常用库、失败原因提示、日志脱敏复制。装 `torch` 系列时建议用 CPU 源。
- **组合**：预制和自定义方案的一键安装与卸载，以及按分类浏览的库清单。

内置 Chaquopy 引擎只能装纯 Python 包和 Chaquopy 提供的原生包，不支持检测更新、更新和修复，批量安装会逐个进行。库管理页目前只有中文。

在终端里运行 `scripts/debian_libcheck.py` 可以检查常见科学计算库能否导入并计时。

## 💻 终端

在 **设置 → 终端与 SSH** 进入。模式（传统 / PTY）、启动目录、兼容模式、预热、实验功能和诊断都在“终端设置”里。

- **本机 Shell**：Android 自带的 sh，`python` / `run` 是内置命令。
- **Debian 终端**：proot 里的 Debian，可用 `python3`、`pip`。
- **SSH**：默认普通连接；需要断线后服务器上的程序继续运行时，在主机菜单里选“用 tmux 打开终端”。

### 预热运行环境与 pyrun

在“终端设置 → 预热运行环境”里开启（默认关闭），可指定预加载的模块，`numpy`、`scipy` 这类包的导入几乎不再耗时。

- 脚本页用 Debian 运行时运行脚本时自动使用。预热服务由脚本页运行或打开 Debian 终端时启动，空闲约 10 分钟后退出。
- 服务就绪时，在 Debian 终端里用 `pyrun 脚本.py 参数` 也能走预热；否则等同于 `python3`。
- 走预热时不是真终端，彩色输出和进度条可能不同。

### 多进程

`multiprocessing` 和 `ProcessPoolExecutor` 在 Debian 运行时里可用（脚本页和终端都可以）；内置的 Chaquopy 引擎不支持。

### 日志与回放

日志入口在终端页面右上角。本机和 Debian 终端的输出可以回放（单个会话最多 2 MB，总共 20 MB）；SSH 会话不保存回放。终端日志的“全部删除”和“删除 7 天前的记录”会一并删除回放。

## 🌐 网络调试

自动记录 `requests`、`httpx`、`urllib`、`aiohttp`、`socket` 等常见 Python HTTP 请求，支持 URL / 域名搜索、请求详情、JSON 树查看与统计摘要，还可为脚本配置全局 UA / Cookie / Header / 超时 / 重定向覆盖。

## 🛠 从源码构建

```bash
git clone https://github.com/daozhang66/python_runner.git
cd python_runner
flutter pub get
flutter build apk --release
```

> 需要 Flutter stable 与 Android SDK，APK 输出在 `build/app/outputs/flutter-apk/`。

构建 Python 3.10 版本：

```bash
PYRUNNER_PYTHON=3.10 flutter build apk --release --dart-define=PYRUNNER_PYTHON=3.10
```

推送 `v*` 标签（需与 `pubspec.yaml` 的版本一致）会自动构建并发布两个 APK 和对应的 `.sha256`，更新说明取自 `release-notes/<标签>.md`。

## 📄 许可证

Python Runner 的自有代码采用 [GNU GPL v3（仅第 3 版，GPL-3.0-only）](./LICENSE)，Copyright © 2025–2026 daozhang66。项目授权声明和适用范围见 [NOTICE](./NOTICE)。

第三方代码、字体和运行时组件保留各自的许可证与版权声明；使用本应用运行独立编写的 Python 脚本，本身不会使脚本必须采用 GPL。此前按 MIT 发布的版本仍保留原有授权。

分发 GPL 覆盖的 APK 时，须按 GPL 第 6 条提供对应源代码；通过下载发布时，可采用第 6(d) 条的方式提供完整、匹配该 APK 的源码及构建脚本，不能只指向不匹配的旧标签或持续变化的分支。

> 本项目由 **Claude Code / Codex** 辅助开发
