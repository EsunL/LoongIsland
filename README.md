# LoongIsland v4.9.0（macOS 灵动岛）

基于 SwiftUI + AppKit 原生构建的轻量 macOS 灵动岛应用（macOS 14+ / Apple Silicon），无假数据、低资源占用（收起态约 1–2.5% CPU / ~46 MB 内存），可与 Bartender 5 / Ice 等菜单栏管理工具和平共存。

> 说明：主应用与遥测监控使用 macOS 公开 API（AppKit / SwiftUI / IOKit `AppleSmartBattery` / CoreAudio / Carbon）；可选的「电池充电限制」特权 Helper 使用未公开的 `AppleSMC` 内核接口，**仅适合 GitHub 开源/本机自用，无法上架 Mac App Store**，未来 macOS 大版本升级可能改变 SMC 键名或行为。

## 截图预览

<p align="center">
  <img src="assets/preview/notch-crest.png" width="520" alt="收起态灵动双光瞳" />
</p>

| 系统遥测与快捷开关（IP 已脱敏） | 电池健康与充电限制 |
| :---: | :---: |
| <img src="assets/preview/system-panel.png" width="380" alt="系统面板" /> | <img src="assets/preview/battery-panel.png" width="380" alt="电池健康与充电限制" /> |

## 核心功能

- **刘海自适应 & 灵动双光瞳 / 粒子场**
  - 自动适配 MacBook 刘海屏与外接显示器；收起态贴合刘海下缘，以纯 GPU 合成的**灵动双光瞳（IslandCrestView）**随 CPU 负载、充电/限充/低电量状态自然变化。
  - 展开面板的「系统」卡片内置可交互零重力粒子场（支持悬停互动与点击涟漪），仅在面板展开且可见时渲染，收起态 0 额外 Canvas 开销。
  - 左右分工对称语法：左翼显示外部动态信号（任务转圈/完成/错误或媒体波形，空闲时留空）；右翼始终展示双光瞳徽章。
  - 鼠标悬停预览 `CPU / 电量 / 功率`，点击展开，按 `Esc` 或点击面板外部自动收起；采用 `FirstMouseHostingView` 确保非激活面板下首次点击即响应。
- **三大标签页**
  - **任务（Agent / Dev）**：仅监听本机回环地址 `http://127.0.0.1:19820`（`POST /api/event`、`GET /api/status`、`POST /api/clear`）；可选配置 `~/.config/loongisland/token` 启用 Bearer / `X-LoongIsland-Token` 鉴权。底部常驻运行中的开发/AI 工具快捷切换栏，空状态干净无假数据。
  - **媒体（真实播放）**：仅在播放器**已运行**时按需读取信息（绝不自动拉起播放器），支持 Apple Music、Spotify，并被动检测网易云音乐 / QQ 音乐。
  - **系统（遥测 + 原生开关 + 电池限充）**：
    - 零额外开销系统监控：CPU（系统/用户/空闲）、内存（App/联动/压缩 + **压力 %**）、存储、电池（健康度/循环次数/**温度 °C**）、网络（实时速率，已过滤 `utun`/`ppp` 等虚拟网卡 + **局域网 IP**），右上角一键打开「活动监视器」。
    - 原生音量/静音滑块与输入法提示（CoreAudio + Carbon HIToolbox，锁屏/解锁/唤醒 3 秒内自动抑制误弹）。
    - 三枚常用快捷开关：
      - **切换音频输出**：仅列真实硬件扬声器/耳机/蓝牙/USB 设备，过滤虚拟设备。
      - **清洁模式**：多屏全黑防误触，无需辅助功能权限，连按 3 次 `Esc` 或移动鼠标点击按钮即可解锁（注：若清洁期间系统弹窗抢走焦点，请移动鼠标点击「立即解锁」）。
      - **隐藏桌面图标**：修改 `com.apple.finder CreateDesktop` 并重启 Finder（**会影响 Finder 全局设置且退出后不自动恢复，重启 Finder 会关闭当前 Finder 窗口**）。
- **电池健康与充电限制（可选特权 Helper）**
  - 无 Root 降级：不安装 Helper 时，仍可完整查看电量、功率、健康度、循环次数与温度。
  - 安装 Helper 后支持：充电上限（`50%–100%`，默认 `80%`）、帆船模式滞回（`3%–10%`）、高于上限允许放电、睡眠保持限充、临时充满至 100%、冲突检测（AlDente / `batt`）、8 秒真实遥测校验与退出同步恢复默认充电。
  - 安装 / 卸载（**不会修改 `sudoers`**；更新 App 时请**先复制新版到 `/Applications/LoongIsland.app`，再执行安装脚本**，以免锁定到旧 App 的 `CDHash`）：
    ```bash
    sudo bash scripts/install_battery_helper.sh
    # 卸载并触发 SIGTERM 恢复默认充电：
    bash scripts/uninstall_battery_helper.sh
    ```
  - 安全性：Helper 通过 `proc_pidpath` + `SecCodeCopyGuestWithAttributes` / `CDHash` 严格校验调用方签名与路径（fail-closed，安装时将客户端 `CDHash` 写入 LaunchDaemon plist，每次重新编译更新 App 后需重跑 `install_battery_helper.sh` 刷新）。
- **专属品牌图标与菜单栏徽章**
  - 内置 `AppIcon.icns`（黑曜石圆角矩形 + 玻璃胶囊 + 双光瞳）。
  - 菜单栏采用 `22×14pt` 矢量模板胶囊双点徽章，自动适配深浅色主题，与 Bartender 5 / Ice 完全无冲突。

## 菜单栏快捷键

| 功能 | 快捷键 |
| :--- | :--- |
| 展开 / 收起面板 | `⌘⇧E` |
| 隐藏 / 显示灵动岛 | `⌘⇧I` |
| 退出 LoongIsland | `⌘Q` |

## 构建与运行

```bash
cd DynamicIslandMac
bash scripts/build_app.sh
open build/LoongIsland.app
```

安装到 `/Applications`：

```bash
pkill -f LoongIsland.app || true
rm -rf /Applications/LoongIsland.app
cp -R build/LoongIsland.app /Applications/LoongIsland.app
open /Applications/LoongIsland.app
```

## 推送任务事件示例

```bash
./scripts/island-notify --source Antigravity --title "Release 构建完成" --detail "0 errors, 0 warnings" --state done --progress 1.0
```

## 权限、开源协议与免责声明

- 主应用无需辅助功能、录屏等敏感权限；仅在对应播放器已运行时按需请求 Apple Events 自动化权限。
- 本应用本地构建使用 ad-hoc 签名（`codesign --force --deep --sign -`）；若需分发给其他用户，请使用 Apple Developer ID 签名并配合 `SMAppService` 与签名 Team ID 校验。
- 采用 **MIT License** 开源（详见 `LICENSE`）。涉及硬件充电控制功能**按原样（AS IS）提供，使用风险由用户自行承担**；如遇异常停充，请运行 `bash scripts/uninstall_battery_helper.sh` 后重新插拔电源或重启 Mac。
- 致谢：特权 Helper 架构与 `SMAppService` 思路参考自 MIT 协议的 [`actuallymentor/battery`](https://github.com/actuallymentor/battery)；`SMCClient.swift` 为独立编写的 Swift 实现，不包含 GPL 代码。
