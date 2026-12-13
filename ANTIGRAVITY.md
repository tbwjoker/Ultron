# Ultron 开发交接 · 2026-12-13

这是一个已在本人 iPhone 上使用的 SwiftUI 私人助理。交接基线为 0.8.1 build 10，代码提交 `71ef14c`。先看当前 Git 状态和 [README](README.md)。本文件记录设计意图和验证边界，实际版本以工作区为准。

## 产品方向

英文名固定为 Ultron。参考 Claude Duet、Muse 的简洁感。用户希望打开就能继续说话，随时能找到之前的工作。iPhone 优先，兼顾 Apple Silicon Mac。用中文沟通，交付能直接重签的 IPA。

![早期聊天示意](Preview.png)
![早期历史示意](History.png)

这两张是早期模拟器的虚构内容，当前交互以源码为准。默认保留暖白纸色、深色模式、朱红操作色、低饱和绿状态色和系统排版。建议先做这三处。

1. **聊天**。保留输入和续聊的视觉优先级。空白首页可快速新建或继续上次对话。正在同步、私网暂不可用、确实无消息要能区分。技术诊断放进设置。
2. **历史**。左上角打开记录。突出标题、首句和时间。最近、空对话、垃圾桶都要能找到，空对话可收进次级入口。保留左滑及长按操作。垃圾桶表示服务器归档，支持恢复，切勿改为永久删除。
3. **今天和记忆**。目前为进程内演示，退出会丢失。先清楚标识或收起。晨报、个人数据整合和持续记忆属于后续阶段。不要把虚构日程、健康数据、邮件或任务当作真实接入。

这些是下一轮设计建议。先用虚拟数据展示小屏、深色、键盘弹出和长回复，再决定是否大改布局。不要引入新客户端框架或额外模型调用来做 UI。

## 首先核验的实际问题

- 0.8.0 真机显示垃圾桶 6 条，最近和空对话为空。服务器只读计数发现另有 1 条可见对话含 10 条消息。0.8.1 已合并 session.list 的 stored 和 live 两个范围，按解析后 ID 去重并按活动时间排序。模拟测试通过，**尚未确认真机恢复显示**。先询问这条是否已显示，避免重复修改。若仍缺失，先查两份列表的数量、去重和过滤结果，不记录正文、令牌或会话 ID。
- 用户此前反馈手点约三次才能连上。0.8.0 已等待节点表并自动重试只读检测。真机待测一次点击、Surge 开启、Wi-Fi 与蜂窝互切、休眠唤醒。腾讯优先已实现，尚无手机端同时段对照证明实际提速。
- 用户同意在新版重新登录、聊天、历史和切网验证后退役 Conduit。**上次核对时插件和配对仍保留**，新 App 暂无原生推送或审批。设计工作不涉及卸载或撤权。旧端与新端可能共用 Authentik 浏览器会话，不可注销整台设备。后续运维单独核对本机上级目录的 Hermes.md，不要将该文件上传或纳入客户端仓库。

## 代码地图

| 位置 | 职责 |
|---|---|
| App/Ultron.swift | SwiftUI 主入口、布局、前后台、重连和发送状态 |
| App/HistoryPicker.swift、History.swift | 分组搜索、归档交互、消息解析、网络变化 |
| App/MessageBody.swift、AssistantMark.swift | 消息排版和图形 |
| App/Gateway.swift | 登录换票、WebSocket RPC、流式回复、会话合并与恢复 |
| App/Access.swift、Site.swift | 系统浏览器登录、PKCE、钥匙串及本机参数 |
| App/Tailnet.swift、Channel.swift | 内置节点就绪、状态检测和 Swift 调用入口 |
| Network/channel.go、bridge.go | tsnet、私网目标、证书校验与协议白名单 |
| Config.xcconfig、Scripts、Tests | 版本、构建及回归测试 |

## 不随 UI 改动的约束

- 同一台 Mac 继续用原工程、原 Bundle ID、钥匙串、回调和节点存储路径。历史内部名称用于升级兼容，不做全局替换。不能保证换签名团队后钥匙串仍可读取。
- Hermes v1.0.3 在 Oracle 日本运行。自托管 Authentik、Passkey、OIDC Authorization Code + PKCE S256。Cloudflare 终止浏览器登录 TLS，公网 Hermes 仅保留原生授权和回调 GET。不启用 Nous 登录、Cloudflare Access 或公网业务 API。
- 令牌兑换、刷新、取票和聊天仅走内置 Tailscale，优先腾讯日本 TCP 透传，建连故障才尝试原 Oracle 私网。应用 TLS 终止在 Oracle。证书或身份校验失败即停止。不得重发用户消息、修改 Surge 或接管系统 VPN。
- Google Hydrogen 由服务器调用。客户端没有模型密钥。不要查看或输出 App/Local.json 内容、签名文件、生产凭据、聊天正文或后台日志原文。Git 忽略不等于阻止编辑器读取。只做设计时建议使用随附的纯源码副本或私有仓库新克隆，缺少本机配置时使用预览。
- 不导入私人数据，不改 VPS、Minecraft、代理或认证。额外付费、敏感授权、破坏性操作需先确认。仅清理本轮明确创建的测试会话，优先用可恢复的归档。项目规则见原工作区上级 AGENTS.md。

## 本机验证与交付

进入 PersonalAssistant。工程 PersonalAssistant.xcodeproj，scheme Ultron。工具链和三份静态库已在原 Mac 的 ~/Library/Caches/PersonalAssistant 中。纯 SwiftUI 修改可复用缓存。换机器或 Go 源码变化时先看 README 的网络构建说明，大额下载前确认。

```bash
set -e
bash Scripts/check-sessions.sh
bash Scripts/check-channel.sh
bash Scripts/check-network.sh
xcodebuild -project PersonalAssistant.xcodeproj -scheme Ultron -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$HOME/Library/Caches/PersonalAssistant/DesignBuild" \
  CODE_SIGNING_ALLOWED=NO build
```

发布前再构建 iOS 模拟器和 macOS，递增版本和 build。用原工作区的本机参数构建真机包，核对 Payload/Ultron.app、Info.plist、arm64、CRC 和 SHA256。未签名 IPA 仅放在本机 Releases，交由用户重签。纯源码副本缺少私网配置，不能直接用其预览包覆盖日常客户端。只提交检查过的源码到原私有仓库。记录哪些是模拟结果、哪些由本人在真机验证。
