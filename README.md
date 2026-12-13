# Ultron

一个用 SwiftUI 编写的个人助理客户端，连接自己托管的 Hermes。支持 iPhone 和 Apple Silicon Mac。当前版本 0.8.1，仍处于个人测试阶段。

<img src="Preview.png" width="290" alt="Ultron 对话示例"> <img src="History.png" width="290" alt="最近对话">

截图来自独立模拟器演示构建，使用虚构对话，不代表已接入日历。

## 使用方式

- 打开应用即可预览。输入一条待办，或以「记住」开头添加偏好。今天和记忆页只保存在内存中，退出进程即清空。
- 配置自己的服务后，从右上角进入连接设置。系统浏览器通过 self-hosted OIDC 登录，回环回调校验 state 和 PKCE。应用使用设备钥匙串存放登录凭据。清除本机登录不会撤销服务器授权。
- 聊天仅通过内置 Tailscale。先在连接设置中授权 Tailscale，检测私网后使用 Authentik 登录。开始登录前会检查私网 TLS 和服务身份。旧版公网偏好不再生效。
- 令牌兑换、刷新、取票和消息经应用内 tsnet，断线不会自动降级为公网或重发消息。浏览器授权仍需通过原始 HTTPS 域名访问 GET /auth/native/authorize、GET /auth/callback 和身份提供方。公网代理可关闭 Dashboard 和全部业务 API。私网状态检测在节点启动时等待设备列表，瞬时不可用时最多自动检测 3 次，拒绝授权不重试。应用不安装系统 VPN，也不能保证底层网络不受其他 VPN 影响。

## 对话记录与恢复

登录后点左上角打开对话记录，右下角新建，上方图标同步当前会话，右上角进入设置。支持会话管理的网关分别读取 stored 与 live 列表，按会话 ID 合并，重复时采用活动记录，按最近活动时间排序。最近 100 条记录按日期分组，支持搜索标题与摘要。没有标题时优先使用首句。兼容的服务端最多为 8 条缺少摘要的记录补读前三行，不载入图片，不为生成标题调用模型。仍缺内容时显示短编号。升级自 0.3.0 后首次使用请先选择一条记录。应用把上次选择的持久化会话 ID 存在当前设备的登录钥匙串中。不会把消息正文写入本地历史库。退出登录会清除此设备的续聊指针，服务器记录保留。

明确标记 0 条消息且没有摘要的记录放在「空对话」，不清空数据。左滑或长按后确认移入「垃圾桶」，在垃圾桶中点按恢复。垃圾桶是服务器的归档列表，包含其他客户端归档的会话，显示最近 100 条。会话归档可能影响同一对话的压缩链。没有永久删除功能。恢复时若投影为空，支持 session.transcript 的服务会补读最近一页（上限 100 行）。

使用 session.list、session.resume 和原有的 WebSocket。私网空闲切网时，先给原连接 2 秒执行只读 session.list，通过后直接复用。流式回复遇到切网时，最多等待 5 秒取得新文本，超时关闭连接，按原有策略同步历史。前台恢复或旧连接失效后按持久化 ID 重新获取服务器快照，后续提交使用新连接返回的运行时 ID。一次同步失败最多额外重试两次，服务器仍在生成时最多再检查六次。没有收到发送确认时请先核对记录，客户端不会重发。恢复失败时可以手动同步或新建对话。

支持行内 Markdown、围栏代码块和基础管道表格。长按可复制整条消息，代码可单独复制。流式生成期间显示纯文本，结束后再排版。

## 本地构建

开发环境采用 Apple Silicon、Xcode 27.2、Go 1.27.5。最低系统目标为 iOS 17 和 macOS 15。首次构建需要网络和足够的 Go 缓存空间。

```sh
./Scripts/build-network.sh
open PersonalAssistant.xcodeproj
```

选择 Ultron scheme。真机需配置自己的签名团队和 Bundle ID。网络脚本从固定的 libtailscale 提交导出源码，在本机缓存目录加入 Network 下的桥接代码，以 ts_omit_logtail 标签编译三个 arm64 静态库。缓存路径为 ~/Library/Caches/PersonalAssistant。首次运行会下载 Go 模块，未包含预编译二进制。

## 私有配置

缺少配置时仅提供本机预览。在 App/Local.json 中填写自己的公开连接参数。该文件被 Git 忽略，但会打包进应用，禁止放入密钥、口令、OAuth 客户端秘密或 Tailscale 授权密钥。

```json
{
  "root": "https://assistant.example.org",
  "pin": "SHA256_HEX_OF_TAILSCALE_STABLE_NODE_ID",
  "cert": "BASE64_DER_OF_PUBLIC_SERVER_CERTIFICATE"
}
```

root 只填写 HTTPS 源站，不加结尾斜杠。pin 为目标节点状态中 Self.ID 原始字符串的 SHA-256 小写十六进制，不含换行。cert 是私网 TLS 证书的 DER 字节以 Base64 编码，证书须包含 DNS SAN zhaoxi.internal。更新节点身份或证书后需重新构建。节点状态保存在本应用的 Application Support/ZhaoxiTailnet，排除系统备份。移除设备需到自己的 Tailscale 控制台撤销。

可选字段 `relayPin` 使用与 pin 相同的算法标识腾讯中继。配置时每次私网建连先尝试该节点的 TCP 8443，等待 TCP 与 TLS 握手最多 2.5 秒。节点不可见、连接超时或建连中断时尝试原私网入口。证书验证失败、收到 HTTP 拒绝或请求已经发出时不重试。中继只透传到目标节点 TCP 8443，TLS 在源站终止。设置页显示本次状态请求的路径，已有 WebSocket 在重连前保持原路径。底层 Tailscale 仍可能使用 DERP。

私网服务约定为目标节点的 TCP 8443、TLS 1.3、HTTP/1.1 和 WebSocket。独立代理的基本路由是 GET /api/status、POST /auth/native/token、POST /auth/native/refresh、POST /api/auth/ws-ticket 和 GET /api/ws。垃圾桶另需两条经认证的私网 GET。/api/ultron-trash 固定转发到 /api/sessions?archived=only&order=recent&limit=100，不接收额外参数。/api/sessions/{id}/mutation-snapshot 仅用于读取版本，ID 限 1 至 192 个英文字母、数字、下划线或短横线。归档与恢复通过 WebSocket 的 session.mutate archive 和版本号执行，旧协议使用 session.archive。取票与升级必须验证身份，代理应保留鉴权头、查询参数和升级头，关闭访问日志。只允许受信设备访问，勿开启 Funnel。客户端按节点身份选择私网地址，固定 TLS 服务名和独立信任证书，拒绝重定向。

## 验证

```sh
./Scripts/check-network.sh
./Scripts/check-channel.sh
./Scripts/check-sessions.sh
# 如需在已启动的独立模拟器复测基础连接
SIM_DEVICE=UDID ./Scripts/check-network.sh
SIM_DEVICE=UDID ./Scripts/check-sessions.sh
```

测试使用本地临时控制服务及合成节点，覆盖 PKCE、模拟授权、目标识别、探测、断线拒绝、证书不匹配、匿名拒绝、三节点中继优先、私网备用、HTTPS 取票和 WebSocket 回显。会话探针使用两种协议的模拟回复，检查历史切换、流式、中断不重发、旧登录格式和 Markdown 解析。测试不访问正式 Hermes。

## 当前限制

原生推送、后台任务管理与审批尚未实现。服务端可能持久化真实聊天并产生模型费用。聊天页按接收到的增量事件更新，设置中可查看非空增量帧数。切到后台后空闲连接会关闭。正式私网的续聊和网络切换仍需真机验证。消息上限为单帧 4 MiB，没有实现超长记录分页。不会显示工具调用过程或推理内容。

依赖包括 [libtailscale](https://github.com/tailscale/libtailscale/tree/6e39932dde8ba75d13a79281cb0792d78e74e79f)、tailscale.com v1.106.3 和 [coder/websocket](https://github.com/coder/websocket/tree/v1.8.15)。对应许可见 LICENSE.libtailscale 与 LICENSE.websocket。分发前还需核对传递依赖的许可。


## 推送前置检查

本版不会发起通知权限请求或上传设备令牌。可以用 python3 Scripts/check-push.py /path/to/signed.ipa 离线检查重签后的主程序是否带有 aps-environment。此脚本不验证团队授权、描述文件有效性或推送送达，不能替代真机注册。请勿提交签名包和密钥。还需要对应 App ID 的推送能力和服务端 APNs 授权。参见 [Apple 注册指南](https://developer.apple.com/documentation/usernotifications/registering-your-app-with-apns) 与 [服务端认证](https://developer.apple.com/help/account/capabilities/communicate-with-apns-using-authentication-tokens)。
