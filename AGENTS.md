# Ultron

## 提交

- 按一件事一个提交：功能、修复、重构、文档分开，不把整个版本的改动打包成一个提交。版本号与 build 递增单独提交。
- 提交说明写清改了什么和原因；每个提交都应能单独构建并通过 `./Scripts/check-sessions.sh`，方便回归时定位和回退。

## 约束

- 保持原工程单 Target、原 Bundle ID（`app.zhaoxi.personal`）与既有钥匙串服务名（`app.zhaoxi.personal.hermes`、`app.zhaoxi.personal.mtls`），不新增会破坏个人重签的 `.entitlements` 或独立 Extension。
- 严禁读取、输出或提交 `App/Local.json`、私钥、证书密码、令牌或真实对话内容；不提交构建产物（`Releases/*.ipa`）。
- 不将模拟/预览数据伪装为已实现的真实能力。
- 归档保持可恢复。永久删除只允许用户长按后在确认框里主动操作（目前仅删除频道）；归档、清理和任何自动流程不得永久删除。
