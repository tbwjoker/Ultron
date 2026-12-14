# Ultron

一个 100% 纯 SwiftUI 编写的个人 AI 私人助理客户端，经由原生 **HTTPS + mTLS** 直连自己托管的 Hermes。支持 iPhone 和 Apple Silicon Mac，融合 Claude Duet、Dot、Muse 与 Grok 的温润纸感、原生 Liquid Glass 与零焦虑伴侣交互。当前版本 **1.5.0 (build 16)**。

<img src="Preview.png" width="290" alt="Ultron 对话示例"> <img src="History.png" width="290" alt="最近对话">

*(上方仓库附带图为早期模拟器演示示意，实际界面以当前 1.5.0 源码为准。)*

## 1.5.0 核心特性

- **纯原生 Swift · HTTPS + mTLS 极速直连（零内置 Tailscale / Go 依赖）**：
  - 零内置 VPN、零 Go/CGo 运行时与静态库依赖；直接采用 iOS / macOS 原生 `URLSession`（`.ephemeral` 无磁盘缓存）与 `URLSessionWebSocketTask`，100% 继承系统代理（Surge / Clash / 系统 VPN）与 HTTP/2 + TLS 1.3 优化，禁止 HTTP 重定向，未签名 IPA 仅 ~4 MB。
  - **应用内 `.p12 / .pfx` 客户端证书导入**：将专属客户端私钥锁进数据保护钥匙串（`app.zhaoxi.personal.mtls`，不留明文密码，**无需在 iPhone 系统设置安装描述文件或信任证书**）；默认开启「强制客户端证书 (mTLS)」（未导入前严格 fail-closed），也可按需关闭以走标准 HTTPS + 系统代理/VPN + Authentik 身份认证；支持可选服务端叶子证书 64 位 SHA-256 指纹固定。
  - **零打扰保活与防误报登录过期**：后台静默同步全程隐形，顶栏不再闪烁「同步中…」或网络调试条；WebSocket 后台 `receive` + 20 秒 `sendPing` 实时探活；令牌刷新严格单飞锁 + 提前 5 分钟静默续期 + 401 自动静默换票重试 1 次；发送前死链重建，**严守 `prompt.submit` 写入后绝不重复发送**。
- **Claude Duet × Dot × Muse × Grok 旗舰私人秘书交互**：
  - **纯图标 3-Tab Liquid Glass 底栏 + 语义微点**：底栏采用极简纯图标液态玻璃胶囊（大字号无障碍模式自动回显文字），仅在有他频道未读、待办/待审阅或待确认记忆时亮起 `5.5pt` 赤陶微点；同一 `GlassEffectContainer` 支持上滑「双行 ↔ 单行水滴+输入框」流体合体形变。
  - **暖石圆角 AI 气泡 + `↳` 上下文快捷跟进胶囊**：柔和暖石底托起 AI 回复，首字落屏给极轻触感，最新回复下方由纯端侧启发式引擎生成 2–3 枚细边 `↳` 跟进胶囊（零额外模型请求，支持直发追问或一键转为任务）；长按菜单支持 `精简重述 / 转为任务 / 标记待审阅`。
  - **极简「任务」工作台 + Daily Pulse 轻脉搏**：频道筛选、搜索与状态过滤；1 行可收起/展开的白天/晚间 Daily Pulse 脉搏条；`待审阅`（真实承接 `approval.request`/`clarify.request` 或手动标定）、`重要任务`（本地任务 + 只读 Apple 提醒，支持右滑薄荷绿 `✓ 标记为完成` 即时教学与撤销）、治愈空态 `一切平静`、`已解决` 折叠区，以及底部悬浮 `添加任务...` 文本/语音一句话直录。
  - **Dot 风格 Chronicle 活记忆时间线 + 沟通风格**：`记忆` Tab 支持 `时间线 / 分类` 双视图，按周/月分段纵轴串联记忆与生活节律，记录并回溯 `来自 #频道` 来源语境；设置与输入框均支持 3 档沟通风格（`精炼` / `温和` / `陪伴`）及频道专属规则与模板，所有注入上下文均由纯 Foundation `StructuredUserMessage` 自动折叠进精致胶囊。
  - **全套自然微交互与 6 维端侧只读桥接**：全屏跟手抽屉、左拖显时间戳、右滑单条引用回复、流式不锁输入框的 `PromptQueue` 排队发送、按住即说/上滑取消端侧语音与 `AVSpeechSynthesizer` 朗读回复、内联「撤销」Toast；本地只读整合日历、提醒、健康 7 日趋势、通讯录 30 天公/农历生日、粗略城市（`NSLocationDefaultAccuracyReduced = true`）、安静时段与原生 `AppIntents` 快捷指令。

## 使用方式

1. 打开 **设置 → 连接与账户**：
   - 填写你的 HTTPS 端点（如 `https://hermes.yourdomain.com`，若含 `App/Local.json` 支持一键填入默认 `root`）；
   - **推荐（默认开启「强制客户端证书 mTLS」）**：从「文件」App 导入 `.p12 / .pfx` 客户端证书并输入一次导出密码；若使用正规 CA 证书（Let's Encrypt 等），服务端 SHA-256 指纹留空即可；
   - 如暂未启用 mTLS、走系统代理/系统 VPN + Authentik 登录，可关闭「强制客户端证书」开关；
   - 点「检测连接」验证延迟，再通过 Authentik（OIDC Authorization Code + PKCE S256）登录（凭据加密存于 `app.zhaoxi.personal.hermes` / `owner`）。

## 本地构建与验证

开发环境采用 Apple Silicon、Xcode 27.2，最低系统目标为 iOS 17 和 macOS 15（iOS 26+ / macOS 26+ 启用原生 Liquid Glass API）。纯 Swift 工程无需 Go 或外部构建依赖：

```sh
open PersonalAssistant.xcodeproj
# 运行纯 Swift 回归测试（macOS & iOS 模拟器）
./Scripts/check-sessions.sh
SIM_DEVICE=UDID ./Scripts/check-sessions.sh
```

可选 `App/Local.json`（被 Git 忽略，严禁提交或放入密钥）只需 `{"root": "https://assistant.example.org"}`（自动向后兼容旧版多余字段）。

## 当前限制

- 服务端原生 APNs 推送、远程审批回调与云端后台持续任务尚未接入，保持单 Target 无 `.entitlements` 以兼容个人重签。
- 消息单帧上限为 4 MiB；不展示模型内部推理原文。
- 可使用 `python3 Scripts/check-push.py /path/to/signed.ipa` 离线检查重签包是否包含 `aps-environment`。
