# Ultron

一个 100% 纯 SwiftUI 编写的个人 AI 私人助理客户端，经由原生 **HTTPS + mTLS** 直连自己托管的 Hermes，并通过私网 VPS 实现跨设备状态与协作文档同步及每日加密备份。支持 iPhone 和 Apple Silicon Mac，融合 Claude Duet、Dot、Muse 与 Grok 的温润纸感、原生 Liquid Glass、沉浸式文档产物与零焦虑伴侣交互。当前版本 **2.1.0 (build 19)**。

<img src="Preview.png" width="290" alt="Ultron 对话示例"> <img src="History.png" width="290" alt="最近对话">

*(上方仓库附带图为早期模拟器演示示意，实际界面以当前 2.1.0 源码为准。)*

## 2.1.0 核心特性

- **Claude Duet 级沉浸式协作文档（Living Documents）与对象化对话交互**：
  - **无闪烁流式文档提取 + 内联芯片**：Hermes 交付长清单、方案或草稿时，流式引擎零 XML 闪烁剥离 `<ultron_doc>` 块（并支持普通长回复启发式一键「收进协作文档」），聊天流只保留 2–3 句人话总结 + 可点击蓝色 **`📄 文档芯片`**、关联 **`○ / ✓ 任务链接`**、文档进度缩略卡，以及对象线程弯线 `╭ 📄 文档名 · 已更新至 vN`。
  - **全屏协作文档 Sheet + iOS 原生 `.zoom` 缩放转场**：顶栏悬浮液态玻璃 `[💬 | 📤 ShareLink | •••]`，支持可折叠 `##` 章节、直接点击打勾 `✓` 的双向 Markdown 复选框、编辑态完整撤销/重做与 64 KB 显式超限保护、以及底部 **`向 Ultron 提出修改请求`** 原地 AI 改稿闭环（不清空聊天草稿、检测并发本地编辑冲突、保留 6 版历史快照与一键撤销）。
  - **Duet「打个勾」任务确认 & 频道中枢 2-up 文档墙**：任务列表左侧圆圈与 `待审阅` 行 **`✓ 确认`** 按钮提供清脆暖翠绿打勾确认动效与 **`✓ 已完成 | 撤销`** 内联 Toast（支持切页/关页安全提交），任务下方用纤细圆角分支线 **`╰`** 挂接关联文档缩略卡；点顶栏频道胶囊进入 **`频道中枢与文档`**，集中展示频道任务与 **`在此创建的内容`** 2-up 文档预览墙。
- **跨设备私网 VPS 云端同步（频道 / 文档 / 任务 / 记忆 / 规则）与每日加密备份**：
  - `CloudSyncEngine` 通过 `GET / PUT /api/ultron-sync/state`（同享 Cloudflare Edge mTLS + Authentik 鉴权）在所有设备间无感三方合并同步，支持端点 + 账户 JWT 哈希双因子命名空间隔离、跨设备文档删除墓碑、旧格式向后兼容防误删、2.5 MB 智能快照预算裁剪，并在服务端自动镜像 `.md` 文档副本与 Hermes `USER.md`，由 VPS 每日加密备份至 Google Drive。
  - Tab 3 **`记忆与规则`**（`book.closed` 精装手账图标）展示实时同步状态、版本号与一键 `立即同步`。
- **零卡死旗舰流畅度（iOS 26 深度性能与手势架构重构）**：
  - 固定 Chat / Tasks / 改稿输入框的唯一结构身份，移除可编辑输入框上的 `matchedGeometry` 与交互玻璃；合并对话横向手势并将时间戳/抽屉位移隔离至独立 `@Observable` 叶子视图（拖动期间 `Home.body` 零重算）；缓存 Markdown 渲染、预编译正则与追问建议（`< 0.2 ms`）；Keychain 写入、文档存储与快照缓存全异步化。
- **Claude Duet 级大号圆润液态玻璃底栏与纯频道模型**：
  - 底部三 Tab 液态玻璃胶囊采用 `58pt` 全圆胶囊与 `21.5pt` 饱满图标，配等高 `58×58pt` 独立圆形玻璃钮与 `52pt` 圆润悬浮输入框（`38pt` 实心主操作圆钮），侧栏置顶永久主频道 **`全部 · 您的主频道`** + 项目频道树 + 折叠 `已归档`。
- **纯原生 Swift · HTTPS + mTLS 极速直连（零内置 Tailscale / Go 依赖）**：
  - 原生 `URLSession`（`.ephemeral`）+ `URLSessionWebSocketTask`，100% 继承系统代理与 HTTP/2 + TLS 1.3，支持系统文件选择器（`.p12 / .pfx / .ultroncert`）与 Base64 剪贴板导入客户端证书，单飞令牌刷新锁 + 401 静默换票重试 1 次 + 严守 `prompt.submit` 绝不重复发送。
- **完整 6 维端侧只读桥接**：
  - 本地只读整合日历、提醒、健康 7 日趋势、通讯录 30 天公/农历生日、粗略城市（`NSLocationDefaultAccuracyReduced = true`）、安静时段、端侧语音听写/朗读回复与原生 `AppIntents`。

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
