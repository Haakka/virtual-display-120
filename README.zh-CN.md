# Virtual Display 120

[English](README.md) · [下载预编译安装包](https://github.com/Haakka/virtual-display-120/releases)

Virtual Display 120 是 macOS 菜单栏工具。打开后，它会在当前已登录的桌面会话中创建一块名为 **QHD 120 Virtual** 的虚拟显示器。可以切换标准及 HiDPI 分辨率，并选择 120、90 或 60 Hz。**2560 × 1600（16:10）** 预设适用于 ThinkBook 16p 等配有同尺寸面板的笔记本远控场景。

## 下载和安装

1. 从 [GitHub Releases](https://github.com/Haakka/virtual-display-120/releases) 下载文件名以 `macos-arm64.dmg` 结尾的安装包。
2. 双击打开 DMG，把 **Virtual Display 120** 拖入「应用程序」，然后从「应用程序」打开。菜单栏会出现一个显示刷新率的数字，例如 `120`。打开「系统设置 → 显示器」可以找到 **QHD 120 Virtual**。
3. 预编译版本采用 ad-hoc 签名。若系统拦截首次打开，在确认来源后，可按 Apple 的说明在「系统设置 → 隐私与安全性」中为此应用单独选择「仍要打开」。想核对下载文件时，将 `.dmg` 和配套的 `.sha256` 放到同一目录，在该目录运行 `shasum -a 256 -c 文件名.dmg.sha256`。[Apple 的首次打开说明](https://support.apple.com/zh-cn/102445)

发行包为 Apple Silicon（arm64）构建，最低部署目标为 macOS 14。当前实机验证环境为 Apple Silicon 和 macOS 27.2.1。各版本和无物理显示器组合仍需按 [验收说明](CONTRIBUTING.md#verification) 实测。

## 用 RustDesk 远控 Mac

1. 在 Mac 菜单栏点数字图标，进入「标准分辨率」，选 **2560 × 1600（16:10）**。菜单首行显示实际生效的尺寸和刷新率。
2. 在笔记本的 RustDesk 会话工具栏只选 **QHD 120 Virtual**，将视图设为「自适应（Adaptive）」，再进入全屏。
3. 如果 RustDesk 的分辨率列表还显示上一块屏幕或上次会话的选项，重新选择目标显示器或重连。分辨率列表由被控端按当前选中的显示器上报。Mac 菜单栏可直接设置实际输出尺寸。[RustDesk macOS 分辨率实现](https://github.com/rustdesk/rustdesk/blob/1.5.3/src/platform/macos.mm#L157-L204) · [RustDesk 视图设置](https://rustdesk.com/docs/en/self-host/client-configuration/advanced-settings/#view-style)

首次启动时，如果 macOS 把新建虚拟屏加入镜像组，应用会尝试将它设为扩展屏，同时保留已有的镜像设置。若菜单显示「镜像」，可以点「用作扩展显示器」，再为虚拟屏选独立分辨率。在「系统设置 → 显示器」中可以调整位置或设为主屏，应用会保留 macOS 管理的主屏和排列。

应用在 macOS 确认切换后保存菜单里选定的模式。RustDesk 或系统设置也可能临时改变当前分辨率。Mac 唤醒时，应用会尝试恢复已保存的模式。120 Hz 表示虚拟显示器模式，RustDesk 的实际传输帧率也受编码器、网络和客户端设置影响。

## 分辨率与刷新率

| 类型 | 桌面尺寸 | 渲染像素 |
| --- | --- | --- |
| 标准 | 1920 × 1080 | 1920 × 1080 |
| 标准 | 1920 × 1200 | 1920 × 1200 |
| 标准（默认） | 2560 × 1440 | 2560 × 1440 |
| 标准（16:10） | **2560 × 1600** | **2560 × 1600** |
| 标准 | 3440 × 1440 | 3440 × 1440 |
| 标准 | 3840 × 2160 | 3840 × 2160 |
| HiDPI | 1280 × 720 | 2560 × 1440 |
| HiDPI | 1920 × 1080 | 3840 × 2160 |
| HiDPI | 1920 × 1200 | 3840 × 2400 |
| HiDPI | 2560 × 1440 | 5120 × 2880 |

默认刷新率为 120 Hz。菜单按 macOS 当前实际提供的模式启用选项。如果启动时目标刷新率暂不可用，应用会尝试同一分辨率的可用刷新率，再尝试默认分辨率。自动回退会保留你原先保存的偏好。

## 登录自启和恢复

- 菜单中的「登录时自动启动」默认关闭。开启后，macOS 在用户登录图形桌面时启动应用。若菜单显示待审批，选择「打开登录项设置」，在系统设置中允许该应用。
- 虚拟屏异常断开时，正在运行的应用会尝试重建。应用进程退出后，可从「应用程序」再次打开。登录项面向已登录的桌面会话，FileVault 解锁和 macOS 登录窗口属于系统接入流程。
- 菜单里的关闭和退出操作，会在虚拟屏是唯一活动显示器时二次确认。远控 Mac 依赖这块屏时，先确认你能通过另一块屏幕或本机操作恢复。
- 显示模式、系统版本和错误状态可通过菜单与系统日志检查。日志命令和反馈需要的信息见 [CONTRIBUTING.md](CONTRIBUTING.md#troubleshooting)。

## 从旧版本迁移

如果旧版自启菜单创建过 `local.qhd120.virtualdisplay.plist`，新版会提示「检测到旧版登录项」。有本地操作或其他可用显示路径时，按下列步骤迁移：

1. 从菜单退出旧版。在 Finder 里使用「前往文件夹」，打开 `~/Library/LaunchAgents`，把 `local.qhd120.virtualdisplay.plist` 移到废纸篓。
2. 注销并重新登录，让旧版登录任务退出。把新版拖入「应用程序」并覆盖旧版。保留相同应用标识，因此分辨率和刷新率偏好会沿用。
3. 打开新版，在菜单重新开启「登录时自动启动」。

日常升级可以退出旧版后直接替换应用。卸载时先关闭新版登录自启，再退出应用并从「应用程序」移到废纸篓。

## 从源码构建

在 Apple Silicon Mac 上安装 Xcode 或 Command Line Tools 后，从仓库目录运行：

```sh
./build.sh
./tests/run.sh
open 'build/Virtual Display 120.app'
```

应用用 Objective-C 和 AppKit 实现，图形层调用 macOS 私有 `CGVirtualDisplay`，在运行时检查所需接口。macOS 更新后，模式和接口可用性可能变化。应用会在本机保存偏好和诊断日志，无需联网，也不执行屏幕录制。

详细的构建、打包和验收步骤见 [CONTRIBUTING.md](CONTRIBUTING.md)。代码、文档和项目图标使用 [MITNC-1.0](LICENSE)。
