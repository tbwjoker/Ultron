# Ultron 路线

目标是对齐 Claude Duet、Muse、ChatGPT dots 这类主动助理。后端能力以实际运行的 Hermes 版本为准，动手前先核对。

## 后端现状（2026-12-14 只读核对，Hermes v1.0.3）

| 能力 | 后端 | 客户端缺什么 |
|---|---|---|
| 审批、追问 | 服务端向客户端发 JSON-RPC 请求，客户端声明 `client.capabilities {server_requests: true}` 后按 id 回复；审批另有 `approval.respond`、`approval.pending` | 现在只认旧事件并提示不支持 |
| 定时任务 | `/api/cron/jobs` 增删改、暂停、立即执行、运行记录；`hermes pause` 全局暂停 | 没有界面 |
| 云端桌面与接管 | `display.status/start/observe`、`display.lease.acquire/release`、`/api/display/ws`（原始 RFB）；带 Chromium，桌面组件未装 | 没有查看器 |
| 手机数据按需读取 | 现有设备桥只面向桌面电脑（终端与文件） | 需要服务端插件加客户端处理 |
| 跨会话检索 | 有 `session_search` 和记忆 | 是否启用待核对 |

## 顺序

1. **审批与追问卡**：只改客户端。后面放权、按需读取都依赖这套请求应答。
2. **例行任务与主动晨报**：客户端加列表、暂停、全部暂停。任务由用户在界面里建。通知通道待定（Telegram 或 Bark）；现有签名拿不到 APNs 推送密钥。
3. **任务页分区**：等你处理、进行中、历史。
4. **本机对话记录接入**：Mac 端采集 Claude Code、Codex、Antigravity 的对话，只取用户消息和最终回答，丢掉工具输出，脱敏后同步到服务器供 Hermes 检索。可按项目排除。
5. **云端浏览器与接管**：服务器装桌面组件；客户端做 RFB 查看器与“接管 / 交还”。
6. **按需读写手机数据**：服务端插件向手机发请求，手机端逐类授权后返回。提醒事项要让 Hermes 能勾选完成和新建，写操作走审批卡。

## 进度

- 2026-12-14：第 1、3 项客户端代码完成，模拟器预览和 `check-sessions.sh` 通过；还没有在真机上对真实后端触发过审批。

## 边界

- 保持单 Target，不做小组件、手表、实时活动。
- 服务器上的写操作逐项确认后再做。
- 对话记录和手机数据会经 Hermes 发给模型服务商，采集范围由用户决定。
