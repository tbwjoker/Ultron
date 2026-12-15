# Ultron

**对 Claude Duet 的一次模仿**：用 SwiftUI 写的个人 AI 助理客户端，界面和交互照着 Duet 实际使用时的样子还原，后端换成**自己托管的 [Hermes Agent](https://hermes-agent.nousresearch.com/)**。支持 iPhone、iPad 和 Apple Silicon Mac。

> **状态：已结案（2026-12-15），不再维护。** 代码按现状公开，供参考或自行修改，不保证能直接用，也不接受功能请求。

<img src="docs/screenshots/chat.png" width="200" alt="对话"> <img src="docs/screenshots/tasks.png" width="200" alt="任务页"> <img src="docs/screenshots/document.png" width="200" alt="协作文档"> <img src="docs/screenshots/notes.png" width="200" alt="文档与记忆">

*截图来自 build 48 的内置预览场景，里面都是示例数据。*

## 它做什么

目标是做成 Claude Duet / ChatGPT Dots 那样“会主动找你”的私人助理，但数据和模型都在自己的服务器上。这是模仿作品，不是 Duet 的官方客户端或兼容实现：

- **对话**：经 HTTPS（可选 mTLS 客户端证书）直连 Hermes 网关，Authentik OIDC（PKCE）登录；频道、历史会话、记忆、协作文档。
- **审批与追问**：网关发出的 `approval.request`、`clarify.request` 在对话里显示为卡片，点一下回复。
- **定时任务**：通过网关的 `cron.manage` 新建、暂停、删除；结果进收件箱，任务页显示已计划任务和最近的结果。定时任务产生的会话不当作频道列出。
- **推送**：没有 APNs。个人重签拿不到推送权限，所以服务端用 [Bark](https://github.com/Finb/Bark) 发通知，点通知用 `ultron://inbox` 打开 App 并进入最新结果。服务端脚本不在本仓库。
- **手机数据（按需、本地整理）**：日历、提醒事项、健康近 7 日趋势、通讯录生日、粗略位置，由你决定是否随消息发给自己的 Hermes；提醒事项可在确认卡上点按后勾掉或新建。
- **语音速记**：本地语音识别转文字，不上传录音。
- **跨设备同步（可选）**：`CloudSyncEngine` 通过 `/api/ultron-sync/state` 同步频道、文档、任务、记忆。**这个服务端接口不在本仓库**，没有它就是纯本地存储。

## 需要什么

- 一个能从公网（或你的 VPN）访问的 Hermes 网关，作者用的是 **v1.0.3**，其他版本没试过。本仓库**没有服务端代码**。
- iOS 17 / macOS 15 以上；iOS 26 / macOS 26 以上用原生 Liquid Glass。
- Xcode（作者用 27.2）。纯 Swift，没有第三方依赖，不需要 Go 或其他构建工具。

## 构建

```sh
open PersonalAssistant.xcodeproj
```

1. 在 Signing 里换成**你自己的 Team 和 Bundle ID**。工程里的 `app.zhaoxi.personal` 是作者的，别人签不了。
2. 钥匙串服务名是 `app.zhaoxi.personal.hermes` 和 `app.zhaoxi.personal.mtls`，换 Bundle ID 后保留或一起改都可以，但同一台设备上要前后一致。
3. 可选：新建 `App/Local.json`（已被 `.gitignore` 忽略，不要提交）：
   ```json
   {"root": "https://assistant.example.org"}
   ```
   用来预填 Hermes 地址。不建也行，在设置里手填。
4. 运行测试：
   ```sh
   ./Scripts/check-sessions.sh                       # macOS 与 iOS 模拟器
   SIM_DEVICE=<模拟器 UDID> ./Scripts/check-sessions.sh
   ```

工程刻意保持**单 Target、无 `.entitlements`、无 Extension**，这样可以用 AltStore、LiveContainer、SideStore 之类的工具个人重签安装。代价是没有 APNs、小组件、实时活动。`Scripts/check-push.py <ipa>` 可以检查重签包里有没有带 `aps-environment`。

`App/SafeAreaRepair.swift` 是针对个别重签方式下窗口安全区错误的补丁，用正常签名安装时不会触发。

## 连接

设置 → 连接与账户：

1. 填 HTTPS 端点。
2. 用 mTLS 的话，从「文件」导入 `.p12` / `.pfx` 并输入一次导出密码；证书由正规 CA 签发时，服务端指纹留空。
3. 点「检测连接」，再走 Authentik 登录。凭据存在钥匙串。

## 目录

| 路径 | 内容 |
|---|---|
| `App/` | 全部源码，约 7 万行，单 Target |
| `Tests/SessionProbe.swift` | 纯 Swift 回归探针，由 `Scripts/check-sessions.sh` 编译运行 |
| `Scripts/collect-chats.py` | 作者个人用：把本机 AI 对话脱敏后同步到服务器，供 Hermes 检索，与 App 本身无关 |
| `docs/roadmap.md` | 当时的规划和对 Duet 的实机观察 |
| `AGENTS.md` | 开发约定（提交粒度、不得提交的内容） |

## 已知限制

- **真机验证不完整**：审批卡、提醒事项写入等在模拟器里跑通，没有全部在真机对真实后端验证过。
- 消息单帧上限 4 MiB；不展示模型内部推理原文。
- 云端桌面接管、浏览器查看器、手机数据由服务端主动请求这几项没做。
- 界面、配色、交互是对 Claude Duet 的模仿，靠实际使用和截图观察还原，细节不会完全一致；也不包含 Duet 的任何代码或资源。

## 为什么结案

Hermes 已有官方桌面版，手机版也在测试；Hermes 本身还能直接接 Telegram 等消息平台，推送比个人重签的 App 可靠得多。界面这一层做不过官方，值得留的是后端和数据，不是这个客户端，所以停在这里。

## 声明与许可

- 个人项目，**与 Anthropic、OpenAI、Nous Research、Apple 均无关联**。Claude、Duet、ChatGPT、Dots、Hermes 等名称属于各自权利人，此处仅用于说明参照对象和兼容对象。
- 源码以 [MIT 许可证](LICENSE) 发布。
- 对话内容、日历、健康等数据只会发往你自己配置的 Hermes 端点，再由你的 Hermes 决定发给哪家模型服务商。
