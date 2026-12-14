# Ultron

一个 100% 纯 SwiftUI 编写的个人 AI 私人助理客户端，经由原生 **HTTPS + mTLS** 直连自己托管的 Hermes，并通过私网 VPS 实现跨设备状态同步与加密备份。支持 iPhone 和 Apple Silicon Mac，融合 Claude Duet、Dot、Muse 与 Grok 的温润纸感、原生 Liquid Glass 与零焦虑伴侣交互。当前版本 **2.0.0 (build 18)**。

<img src="Preview.png" width="290" alt="Ultron 对话示例"> <img src="History.png" width="290" alt="最近对话">

*(上方仓库附带图为早期模拟器演示示意，实际界面以当前 2.0.0 源码为准。)*

## 2.0.0 核心特性

- **零卡死旗舰流畅度（iOS 26 深度性能与手势架构重构）**：
  - **固定焦点身份**：输入框（Chat 与 Tasks）各自保持唯一稳定的 SwiftUI 结构身份，聚焦/收起底栏绝不卸载重挂 `TextField`，从输入框移除竞争性 matchedGeometry 与交互玻璃，彻底根治点击输入框或右下角按钮引发的焦点/布局死锁。
  - **零重算 120Hz 手势隔离**：合并对话区横向手势（左拖时间戳、右滑单条引用）并严收 `shouldBeRequiredToFailBy` 至宿主纵轴滚轴（排除 `UITextView`）；抽屉位移与时间戳揭露移入独立 `@Observable` 叶子视图，`Home.body` 拖动期间零失效；缓存 Markdown 渲染、预编译正则与追问建议（`FollowUpEngine` 从 ~68 ms 降至 < 0.2 ms）；Keychain 写入与快照缓存全面异步化；消除静默切换频道时的错发竞态。
- **Claude Duet 级大号圆润液态玻璃底栏与纯频道模型**：
  - **更圆更大更舒适的液态底栏**：底部三 Tab 液态玻璃胶囊升级至 `58pt` 全圆胶囊与 `21.5pt` 饱满图标，配等高 `58×58pt` 独立圆形玻璃钮与 `52pt` 圆润悬浮输入框（`38pt` 实心主操作圆钮），在 390pt 小屏与 Pro 大屏均保持清晰间距、零液态桥接粘连。
  - **纯频道侧栏（告别传统 Session 列表）**：置顶永久主频道 **`全部 · 您的主频道`**，下方树形展示自定义项目频道与 **`+ 新建频道`**，底部以可折叠 **`已归档`** 收纳归档频道；不再暴露零散空白对话或旧式 Session 管理负担。
- **跨设备私网 VPS 云端同步与每日加密备份**：
  - 全新 `CloudSyncEngine` 通过 `GET / PUT /api/ultron-sync/state`（同享 Cloudflare Edge mTLS + Authentik 鉴权）在所有设备间无感三方合并同步**频道、任务、长期记忆、行为规则、沟通风格与安静时段**，按端点/账户命名空间隔离，支持 409 冲突自动全量补全合并与服务端版本回退保护。
  - Tab 3 升级为 **`记忆与规则`**（彻底告别「仅存本机」），展示实时 VPS 同步状态、版本号、一键 `立即同步` 与每日加密备份至 Google Drive 说明；同步内容同时镜像至服务端 Hermes `USER.md`。
- **纯原生 Swift · HTTPS + mTLS 极速直连（零内置 Tailscale / Go 依赖）**：
  - 零内置 VPN、零 Go/CGo 运行时与静态库依赖；原生 `URLSession`（`.ephemeral` 无磁盘缓存）+ `URLSessionWebSocketTask`，100% 继承系统代理与 HTTP/2 + TLS 1.3，支持系统文件选择器（`.p12 / .pfx / .ultroncert`）与 Base64 剪贴板导入客户端证书，未签名 IPA 仅 ~4.47 MB。
  - 单飞令牌刷新锁 + 提前 5 分钟静默续期 + 401 自动换票重试 1 次 + 严格遵守 `prompt.submit` 写入后绝不重复发送。
- **完整私人秘书工作台与 6 维端侧只读桥接**：
  - 暖石圆角 AI 气泡、`↳` 上下文快捷跟进胶囊、极简「任务」工作台（`待审阅` / `重要任务` / `一切平静` / `已解决` + `添加任务...` 文本/语音直录）、Dot 风格 Chronicle 记忆时间线、3 档沟通风格（`精炼` / `温和` / `陪伴`）、`PromptQueue` 排队发送、端侧语音听写与朗读回复，以及日历、提醒、健康 7 日趋势、通讯录 30 天公/农历生日、粗略城市（`NSLocationDefaultAccuracyReduced = true`）与原生 `AppIntents`。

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
