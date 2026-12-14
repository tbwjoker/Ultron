# Ultron

一个 100% 纯 SwiftUI 编写的个人 AI 私人助理客户端，经由原生 **HTTPS + mTLS** 直连自己托管的 Hermes。支持 iPhone 和 Apple Silicon Mac，参考 Claude Duet 与 Muse 的温润纸感与原生 Liquid Glass 交互设计。当前版本 **1.4.0 (build 15)**。

<img src="Preview.png" width="290" alt="Ultron 对话示例"> <img src="History.png" width="290" alt="最近对话">

*(上方仓库附带图为早期模拟器演示示意，实际界面以当前 1.4.0 源码为准。)*

## 1.4.0 核心特性

- **彻底移除内置 Tailscale / Go 静态库（纯原生 Swift，IPA 瘦身 70%）**：
  - 零内置 VPN、零 Go/CGo 运行时、零 `libtailscale` 静态库依赖；构建只需标准 Xcode，冷启即开，IPA 体积从 11.6 MB 缩减至约 3.5 MB。
  - **原生 HTTPS (TLS 1.3) + 可选 mTLS 双向证书**：直接采用 iOS / macOS 原生 `URLSession`（`.ephemeral` 无磁盘缓存）与 `URLSessionWebSocketTask`，100% 继承系统代理（Surge / Clash / 系统 VPN）与 HTTP/2 + TLS 1.3 优化，禁止 HTTP 重定向。
  - **应用内 `.p12 / .pfx` 客户端证书导入**：将专属客户端私钥锁进数据保护钥匙串（`app.zhaoxi.personal.mtls`，不留明文密码，**无需在 iPhone 系统设置安装描述文件或信任证书**）；默认开启「强制客户端证书 (mTLS)」（未导入前严格 fail-closed 拒绝发包），也可按需关闭以仅通过标准 HTTPS + 系统代理/VPN + Authentik 身份认证连接；支持可选服务端叶子证书 64 位 SHA-256 指纹固定。
- **零打扰保活与防误报登录过期**：
  - 后台静默同步全程隐形，顶栏不再闪烁「同步中…」或瞬态网络调试条，只在 Ultron 真正为你回复时呈现柔和的「正在仔细思考 → 正在处理 → 正在撰写」状态。
  - WebSocket 内置后台 `receive` 与 20 秒 `sendPing` 心跳保活及实时 `isAlive` 感知；令牌刷新采用严格单飞锁（Single-Flight）避免 Rotating Refresh Token 并发竞态，启动/回前台静默续期，遇 HTTP 401 自动静默换票重试 1 次；发送前自动探活/安全重建连接，**严守 `prompt.submit` 写入后绝不重复发送**。
- **Claude Duet 级液态玻璃与自然微交互**：
  - 统一 `GlassEffectContainer` 驱动的「双行 ↔ 单行水滴+输入框」滚动流体合体形变、全屏跟手抽屉手势、`↓` 回底按钮赤陶未读点。
  - 端侧上下文提示词纯 Foundation 自动折叠解析（新旧历史 100% 兼容）：用户气泡只呈现自然人话，右下附带可展开的脱敏上下文胶囊。
  - 左拖消息列显露右侧时间戳、右滑单条气泡聚焦引用回复（附紧凑引用卡与 `┐` 连线）、流式回复期间不锁输入框的非阻塞排队发送（`PromptQueue`）、带内联「撤销」按钮的液态玻璃 Toast。
- **频道、6 维端侧只读桥接与可控记忆**：
  - 10 色莫兰迪频道与 30 枚轻线框图标（1:1 映射 Hermes 真实会话）、侧栏长按菜单与未读橙点、「新回复」波浪分隔线。
  - 纯端侧只读桥接（仅在设备本地脱敏整理，显式操作才随消息发送）：Apple 日历（日程负荷与连续空闲块）、提醒事项、Apple 健康 7 日精力趋势、通讯录未来 30 天公/农历生日、粗略城市位置（`NSLocationDefaultAccuracyReduced = true`）、作息节律与安静时段，以及单 Target 原生 `AppIntents` 快捷指令与端侧语音记事。
  - 极简单色可搜索设置页：支持 `规则`（含一键示例）、`安静时段`、`朗读回复`（端侧 `AVSpeechSynthesizer`）、`一键打开 Ultron`、`外观 / 触感反馈 / 链接打开方式`、`记忆`（含对话提取开关与采纳后一键撤销）以及硬件保护的本机秒开渲染缓存（`Application Support/UltronCache`，登出自动覆写清除）。

## 使用方式

1. 打开 **设置 → 连接与账户**：
   - 填写你的 HTTPS 端点（如 `https://hermes.yourdomain.com`，如打包了 `App/Local.json` 也可一键填入默认 `root`）；
   - **推荐（默认开启「强制客户端证书 mTLS」）**：从「文件」App 导入 `.p12 / .pfx` 客户端证书并输入一次导出密码；若使用正规 CA 证书（Let's Encrypt 等），服务端 SHA-256 指纹留空即可；
   - 如暂未启用 mTLS、通过系统代理/系统 VPN + Authentik 登录，可关闭「强制客户端证书」开关；
   - 点「检测连接」验证连通与毫秒延迟，再通过 Authentik（OIDC Authorization Code + PKCE S256）登录。登录凭据加密存于本机数据保护钥匙串（`app.zhaoxi.personal.hermes` / `owner`）。

## 本地构建

开发环境采用 Apple Silicon、Xcode 27.2，最低系统目标为 iOS 17 和 macOS 15（iOS 26+ / macOS 26+ 启用原生 Liquid Glass API，旧版自动回落玻璃材质）。无需 Go 或任何第三方构建脚本：

```sh
open PersonalAssistant.xcodeproj
```

选择 `Ultron` scheme 即可直接编译运行（真机需配置自己的签名团队，保持 Bundle ID `app.zhaoxi.personal` 可无缝延续既有钥匙串登录态）。

## 可选预置配置（`App/Local.json`）

该文件被 Git 忽略，禁止提交至仓库，亦禁止放入任何密钥或口令。只需提供默认 Authentik 授权与端点根地址（向后兼容旧版含 `pin`/`cert`/`relayPin` 字段的 JSON，其余字段自动忽略）：

```json
{
  "root": "https://assistant.example.org"
}
```

## 验证

```sh
./Scripts/check-sessions.sh
# 在已启动的独立 iOS 模拟器复测
SIM_DEVICE=UDID ./Scripts/check-sessions.sh
```

纯 Swift 回归测试覆盖 `Site` 兼容解析、HTTPS 端点与 64 位 SHA-256 指纹校验、mTLS `requireClientCertificate` fail-closed 隔离、API 路径白名单、PKCE、单飞令牌刷新、401 自动恢复、端侧上下文折叠解析、`prompt.submit` 写入后零重发回归及 Markdown 解析。测试不访问正式 Hermes。

## 当前限制

- 服务端原生 APNs 推送与远程审批回调尚未接入，保持单 Target 无 `.entitlements` 以兼容个人重签。
- 消息单帧上限为 4 MiB；不展示模型内部推理原文。
- 可使用 `python3 Scripts/check-push.py /path/to/signed.ipa` 离线检查重签包是否包含 `aps-environment`。
