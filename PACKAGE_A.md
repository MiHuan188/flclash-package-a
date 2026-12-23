# 套餐A 定制构建

这是基于 [FlClash](https://github.com/concord-net/FlClash) v0.9.7 的 Android 非官方修改版，按
[GPL-3.0](LICENSE) 发布。它不是 FlClash 官方发行包。

## 与上游的差异

- 在「工具 → 设备下发」显示设备码；设备码由 Android ID 与应用内固定盐值经 HMAC-SHA256 派生。
  同一台手机、同一 Android 用户、同一签名安装包卸载重装后设备码不变；换手机、换签名或恢复出厂设置后会变。
- 启动、回到前台、网络恢复和点击「检查更新 / 立即同步」时，向
  `https://flclash-push-7e3b.pages.dev/api/v1/sync` 报告设备状态并获取管理员设置的订阅链接与显示名称。
  后台由 Cloudflare Pages Functions 和 D1 提供。
- 订阅由手机直接从管理员下发的 HTTPS 地址下载，不经过 Cloudflare 代理。下载后删除四个提示代理及其分组引用，
  再由 Concord 核心校验并保存为本地配置；真实节点、分组和规则保持原样。
- 使用订阅响应头 `subscription-userinfo` 显示实时剩余流量；响应头不可用时，使用删除前提示代理中的
  “剩余流量”文本作为回退。最近一次流量统计会随下一次同步上报后台。
- 管理员在后台修改显示名称后，受管配置的名称随之更新；其他用户配置不会被修改。
- 页面只支持 Android；桌面端保持上游行为。

## 设备身份与限制

- 身份只用于识别设备与管理员下发的配置，不是账号系统。Android ID 不会上传、落盘或显示。
- 设备使用同一把发布密钥签名才能覆盖升级并保持 Android ID 与设备码。首次从官方版切换时必须先卸载官方版
  （签名不同，无法直接覆盖），这会删除官方版的应用数据，请先自行备份需要的配置。
- 由于 Android 的后台限制，本版本只在启动、前台恢复、网络恢复及手动点击时同步；完全关闭时不保证立即收到。
- 应用内原有的上游 FlClash 更新检查未改动；如提示安装官方发行版，因签名不同将无法覆盖安装。定制版更新需由
  管理员提供使用同一签名密钥构建的新 APK。

## 构建

仓库仅保留 `.github/workflows/package-a.yml`。在 GitHub Actions 中手动触发即可生成 arm64 发布 APK。
构建需要四个仓库 Secret：`KEYSTORE`（发布 keystore 的 base64）、`KEY_ALIAS`、`STORE_PASSWORD`、`KEY_PASSWORD`。
签名密钥不在源码或构建产物中。工作流会运行 `flutter gen-l10n`，通过 `dart tool/package.dart android --arch arm64 --env stable -v`
生成 `dist/` 中的 APK 与校验文件，并作为 Actions 工件上传。

## 许可

修改后的源码按 GPL-3.0 提供，原始版权与许可声明保留在仓库和 `LICENSE` 中。
