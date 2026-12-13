# Ultron

一个用 SwiftUI 编写的个人 AI 私人助理客户端，连接自己托管的 Hermes。支持 iPhone 和 Apple Silicon Mac，参考 Claude Duet 与 Muse 的温润纸感与原生 Liquid Glass 交互设计。当前版本 **1.3.0 (build 14)**。

<img src="Preview.png" width="290" alt="Ultron 对话示例"> <img src="History.png" width="290" alt="最近对话">

*(上方仓库附带图为早期模拟器演示示意，实际界面以当前 1.3.0 源码为准。)*

## 1.3.0 核心特性

- **双通道零感连接（可并存切换，严格 Fail-Closed）**：
  - **内置 Tailscale 私网（默认）**：内置 `tsnet` + 腾讯日本中继优先与 Oracle 私网竞速回退 + TLS 1.3 证书固定。Go 层常驻后台读协程自动响应服务端 Ping 并通过 `ZhaoxiAlive` 实时探活，`ZhaoxiReset` 切网/前后台自动清池，`gvisor/gonet` 连接与握手错误可正常触发回退。
  - **HTTPS + mTLS 极速直连（可选）**：支持在应用内直接导入 `.p12 / .pfx` 客户端证书写入 iPhone 数据保护钥匙串（`app.zhaoxi.personal.mtls`，不留明文密码，**无需在 iPhone 系统设置安装描述文件或手动信任证书**），走 iOS 原生 `URLSession` + `URLSessionWebSocketTask` 继承系统代理/梯子节点与 TLS 1.3/HTTP2，并支持可选服务端叶子证书 64 位 SHA-256 指纹固定；切换至该模式后会自动停用并隐藏内置 Tailscale。
  - **绝不跨模式静默降级**，未配置完整证书或端点前拒绝发包。
- **零打扰保活与防误报登录过期**：
  - 后台静默同步全程隐形，顶栏不再闪烁「同步中…」或瞬态网络调试条，只在 Ultron 真正为你回复时呈现柔和的「正在仔细思考 → 正在处理 → 正在撰写」状态。
  - 令牌刷新采用严格单飞锁（Single-Flight）避免 Rotating Refresh Token 并发竞态，启动/回前台静默续期，遇 HTTP 401 自动静默换票重试 1 次；Tailscale `NeedsLogin` 与 Authentik 401 独立隔离；发送前自动探活/安全重建连接，**严守 `prompt.submit` 写入后绝不重复发送**。
- **Claude Duet 级液态玻璃与自然微交互**：
  - 统一 `GlassEffectContainer` 驱动的「双行 ↔ 单行水滴+输入框」滚动流体合体形变、全屏跟手抽屉手势、`↓` 回底按钮赤陶未读点。
  - 端侧上下文提示词纯 Foundation 自动折叠解析（新旧历史 100% 兼容）：用户气泡只呈现自然人话，右下附带可展开的脱敏上下文胶囊。
  - 左拖消息列显露右侧时间戳、右滑单条气泡聚焦引用回复（附紧凑引用卡与 `┐` 连线）、流式回复期间不锁输入框的非阻塞排队发送（`PromptQueue`）、带内联「撤销」按钮的液态玻璃 Toast。
- **频道、6 维端侧只读桥接与可控记忆**：
  - 10 色莫兰迪频道与 30 枚轻线框图标（1:1 映射 Hermes 真实会话）、侧栏长按菜单与未读橙点、「新回复」波浪分隔线。
  - 纯端侧只读桥接（仅在设备本地脱敏整理，显式操作才随消息发送）：Apple 日历（日程负荷与连续空闲块）、提醒事项、Apple 健康 7 日精力趋势、通讯录未来 30 天公/农历生日、粗略城市位置（`NSLocationDefaultAccuracyReduced = true`）、作息节律与安静时段，以及单 Target 原生 `AppIntents` 快捷指令与端侧语音记事。
  - 极简单色可搜索设置页：支持 `规则`（含一键示例）、`安静时段`、`朗读回复`（端侧 `AVSpeechSynthesizer`）、`一键打开 Ultron`、`外观 / 触感反馈 / 链接打开方式`、`记忆`（含对话提取开关与采纳后一键撤销）以及硬件保护的本机秒开渲染缓存（`Application Support/UltronCache`，登出自动覆写清除）。

## 使用方式

- 未配置 `App/Local.json` 且未配置 mTLS 端点时提供本机界面预览。
- 配置好私网参数或 mTLS 后，从右上角进入「设置 → 连接与账户」：
  - **Tailscale 模式**：先授权 Tailscale 私网节点，再使用 Authentik（OIDC Authorization Code + PKCE S256）登录。登录凭据加密存于本机数据保护钥匙串（`app.zhaoxi.personal.hermes` / `owner`），清除本机登录不会撤销服务器会话。
  - **HTTPS + mTLS 模式**：切换连接通道至「HTTPS + mTLS 极速直连」，填写 `https://` 端点并从「文件」导入 `.p12 / .pfx` 客户端证书，一键测速就绪后即可直接对话并自动停用内置 Tailscale。
- 浏览器授权仍通过原始 HTTPS 域名访问 `GET /auth/native/authorize`、`GET /auth/callback` 与身份提供方；其余令牌兑换、刷新、取票与会话读写均经所选加密通道执行。

## 对话记录与恢复

- 左上角打开频道与历史抽屉（支持全屏跟手右滑），合并 `stored` 与 `live` 列表去重排序；支持归档（服务器垃圾桶，可一键恢复与撤销，无永久删除）。
- 本机秒开缓存仅在开启时以硬件数据保护方式加密存储近期会话渲染快照（排除系统备份），确保冷启 0ms 可读、后台静默对齐服务端最新状态。
- 支持行内 Markdown、围栏代码块（独立复制）、基础管道表格、引用回复与折叠端侧上下文查看。

## 本地构建

开发环境采用 Apple Silicon、Xcode 27.2、Go 1.27.5。最低系统目标为 iOS 17 和 macOS 15（iOS 26+ / macOS 26+ 启用原生 Liquid Glass API，旧版自动回落精致玻璃材质）。

```sh
./Scripts/build-network.sh
open PersonalAssistant.xcodeproj
```

选择 `Ultron` scheme。真机需配置自己的签名团队和 Bundle ID（保持 `app.zhaoxi.personal` 可延续已有钥匙串与节点目录）。网络脚本从固定的 `libtailscale` 提交导出源码，在本机缓存目录（`~/Library/Caches/PersonalAssistant`）加入 `Network/` 下的桥接代码，以 `ts_omit_logtail` 标签离线/在线编译三个 arm64 静态库。

## 私有配置

缺少配置时仅提供本机预览。在 `App/Local.json` 中填写自己的公开连接参数（该文件被 Git 忽略，禁止提交至仓库，且禁止放入密钥、口令、OAuth 客户端秘密或 Tailscale 授权密钥）：

```json
{
  "root": "https://assistant.example.org",
  "pin": "SHA256_HEX_OF_TAILSCALE_STABLE_NODE_ID",
  "cert": "BASE64_DER_OF_PUBLIC_SERVER_CERTIFICATE"
}
```

可选字段 `relayPin` 标识腾讯中继节点，建连优先尝试中继并在 900ms 竞速或传输故障时自动回退原私网入口，证书与身份校验失败严格停止。Tailscale 节点状态保存在 `Application Support/ZhaoxiTailnet`（排除系统备份）。

## 验证

```sh
./Scripts/check-channel.sh
./Scripts/check-network.sh
./Scripts/check-sessions.sh
# 在已启动的独立 iOS 模拟器复测
SIM_DEVICE=UDID ./Scripts/check-network.sh
SIM_DEVICE=UDID ./Scripts/check-sessions.sh
```

测试覆盖 Go 竞态检测（`go test -race`）、中继故障回退（含 `gvisor/gonet` `connect`/RST）、WebSocket 后台 Ping 保活与 `ZhaoxiAlive` / `ZhaoxiReset`、PKCE 与单飞令牌刷新、401 自动恢复、mTLS 端点/指纹校验与 fail-closed 隔离、端侧上下文折叠解析、`prompt.submit` 写入后零重发回归及 Markdown 解析。测试不访问正式 Hermes。

## 当前限制与依赖

- 服务端原生 APNs 推送与远程审批回调尚未接入，保持单 Target 无 `.entitlements` 以兼容个人重签。
- 消息单帧上限为 4 MiB；不展示模型内部推理原文。
- 依赖包括 [libtailscale](https://github.com/tailscale/libtailscale/tree/6e39932dde8ba75d13a79281cb0792d78e74e79f)、`tailscale.com` v1.106.3 与 [coder/websocket](https://github.com/coder/websocket/tree/v1.8.15)，许可见 `LICENSE.libtailscale` 与 `LICENSE.websocket`。
- 可使用 `python3 Scripts/check-push.py /path/to/signed.ipa` 离线检查重签包是否包含 `aps-environment`。
