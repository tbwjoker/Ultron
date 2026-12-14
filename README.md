# Ultron

一个 100% 纯 SwiftUI 编写的个人 AI 私人助理客户端，经由原生 **HTTPS + mTLS** 直连自己托管的 Hermes，并通过私网 VPS 实现跨设备状态与协作文档同步及每日加密备份。支持 iPhone 和 Apple Silicon Mac，以 Claude Duet 1:1 极简温润纸感、原生 Liquid Glass、无框排版与零焦虑伴侣交互为核心。当前版本 **2.2.1 (build 21)**。

<img src="Preview.png" width="290" alt="Ultron 对话示例"> <img src="History.png" width="290" alt="最近对话">

*(上方仓库附带图为早期模拟器演示示意，实际界面以当前 2.2.0 源码为准。)*

## 2.2.0 核心特性

- **1:1 Claude Duet 极简纸感视觉与无框排版**：
  - **底栏与输入框 1:1 还原**：底部 `58pt` 全圆三 Tab 液态玻璃胶囊（`💬 bubble` / `☑ checklist` / `📝 square.and.pencil`）+ 右侧独立 `58×58pt` 笔记本电脑圆钮 **`💻 laptopcomputer`**（点开 100% 真实的 **`VPS 工作台`**，实时显示私网直连延迟、VPS 云端同步与 Google Drive 每日加密备份及快捷动作）；聊天悬浮输入栏采用裸 `+`、`消息` 占位词与右侧 `🎙️ + ●声波` 组合，任务页采用极简 `添加任务... + ●🎙️`。
  - **顶栏与无框任务/笔记页**：聊天页居中紧凑频道方章胶囊，任务页与 Tab 3 改为纯粗体无胶囊居中标题，三页右侧统一 `[⊞ | U]` 液态双钮胶囊；任务页彻底去卡片框、去彩色标签、去顶部大框，直接在暖白纸面平铺 `重要任务`（琥珀进度环 + 单行副文 + 右侧相对时间）与 `已解决 · N >`；Tab 3 极简无框轻切 **`文档 | 记忆与规则`** + 单行同步状态。
  - **对话流去噪与句子级内联链接**：暖石无框 AI 气泡 + 粉杏用户气泡 + 纯白 `↳` 跟进胶囊 + 纤细暖淡 `新回复` 波浪分隔线；任务与协作文档以 Duet 招牌的**句子级下划线纯文本链接**（`✓ 整理搬家时间清单` / `○ 任务名 •` / `📄 文档标题`）自然嵌在气泡里，零冗余大卡片与彩色徽章。
- **Claude Duet 级沉浸式协作文档（Living Documents）与打勾确认**：
  - **无闪烁流式提取 + 全屏暖白协作文档 Sheet（原生 `.zoom` 缩放转场）**：干净大标题 + 单行灰字元信息 + 顶栏液态玻璃 `[💬 | 📤 | •••]`，支持可折叠 `##` 章节、直接点击打勾的双向 Markdown 复选框、编辑态撤销/重做与 64 KB 保护，以及底部纯净 **`+ 向 Ultron 提出修改请求`** 原地改稿闭环（不清空聊天草稿、保留 6 版历史快照与一键撤销）。
  - **打勾任务确认 & 频道中枢 2-up 文档墙**：任务圆圈点击/右滑均带暖翠绿打勾确认与 **`✓ 已完成 | 撤销`** 内联提示条，关联文档通过纤细 `╰` 分支线轻盈挂接。
- **跨设备私网 VPS 云端同步（频道 / 文档 / 任务 / 记忆 / 规则）与每日加密备份**：
  - `CloudSyncEngine` 通过 `GET / PUT /api/ultron-sync/state`（Cloudflare Edge mTLS + Authentik 鉴权）三方合并同步，按端点 + 账户 JWT 哈希双因子隔离，自动镜像 `.md` 文档副本与 Hermes `USER.md`，由 VPS 每日加密备份至 Google Drive。
- **零卡死旗舰流畅度（iOS 26 深度性能与手势架构）**：
  - 固定全部输入框结构身份、非交互式输入框玻璃、120Hz 隔离手势叶子视图（拖动期间 `Home.body` 零重算）、`< 0.2 ms` 缓存追问与 Markdown 渲染、全异步 Keychain / 缓存 / 文档 I/O。
- **纯原生 Swift · HTTPS + mTLS 极速直连（零内置 Tailscale / Go 依赖）**：
  - 原生 `URLSession`（`.ephemeral`）+ `URLSessionWebSocketTask`，支持系统文件选择器与 Base64 剪贴板导入 `.p12 / .pfx / .ultroncert` 客户端证书，单飞令牌刷新 + 401 静默续期 + 6 维端侧桥接（提醒事项可在确认卡上点按后勾掉/新建，其余只读；日历、提醒、健康 7 日趋势、通讯录生日、粗略城市、安静时段与原生 `AppIntents`）。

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
