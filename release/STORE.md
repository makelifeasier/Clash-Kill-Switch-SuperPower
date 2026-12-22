# Microsoft Store 发行评估与提交草案

适用版本为 Clash Kill Switch v1.8.0，Windows 11 x64。本文件用于准备资料，产品尚未提交商店。

## 渠道选择

| 渠道 | 当前判断 | 进入下一步的条件 |
| --- | --- | --- |
| 官网与 GitHub EXE | 保留实测过的独立安装器，公开未签名状态和 SHA-256 | 同一安装器完成独立接收端的公网验收，再由维护者审阅和授权发布 |
| Microsoft Store EXE | 适合保留现有服务和恢复流程。当前缺少 4 个受信任的 Windows 签名 | 取得可用的发布者签名，完成下方检查，重新验收最终字节 |
| Microsoft Store MSIX | 本版暂停。商店可以为通过审核的 MSIX 包签名，现有服务与维护流程需要先改造 | 先向微软确认受限能力可行，再做隔离原型和卸载恢复测试 |

商店为 MSIX 包提供签名。提交传统 EXE 的发布者负责签署安装器和所有 PE，证书链须满足微软受信任根计划的要求。详见[微软签名路线](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/code-signing-options)和[EXE/MSI 提交条件](https://learn.microsoft.com/en-us/windows/apps/publish/publish-your-app/msi/app-package-requirements)。

### MSIX 评估依据

- [安装器](../installer/Installer.cs)通过服务控制管理器注册依赖 BFE 的 LocalSystem 后台服务。MSIX 可声明机器级服务，但此账户同时需要 `packagedServices` 和 `localSystemServices`。微软说明商店通常不批准这些能力。还需评估[管理员启动清单](../installer/app.manifest)和托盘的提权操作。参见[微软受限能力表](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/app-capability-declarations)。
- [本地配置](../Clash-Kill-Switch.ps1)、[核心备份](../ManagedCore.ps1)和[维护请求](../installer/Maintenance.cs)依赖安装目录可写。MSIX 安装目录不支持这些写入，另有注册表隔离行为。参见[微软桌面程序打包准备](https://learn.microsoft.com/en-us/windows/msix/desktop/desktop-to-uwp-prepare)。
- 如有批准途径，先将机器状态和核心备份迁移到仅管理员和服务能写的受保护位置，用户界面只发出受验证的操作请求。验证包更新、用户切换、意外中断、系统卸载与降级时的原核心、WFP、浏览器策略、任务和 IPv6 状态。卸载途中不能遗留锁网或静默解除仍需生效的防护。
- 保留当前权限边界。不要把后台服务改成普通用户可替换的程序，也不要用空壳获取签名。完整迁移前不分发 MSIX。

### EXE 签名与测试顺序

1. 维护者确定发布者身份和证书供应方式。可评估微软 Artifact Signing 的公开信任服务或受信任 CA 签发的代码签名证书。资格、费用和身份核验由服务商确定。自签名只适用于受控测试。参见[微软签名方案](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/code-signing-options)。
2. 在独立构建目录先签署 `MihomoAppGuard.exe`、`MihomoPrivacy.exe` 和 `verge-mihomo.exe`。核验签名、发布者、时间戳、依赖来源和对应源码。重新计算核心摘要并复核内置匹配与更新许可。不得修改旧签名目录里的摘要。
3. 重新组装安装器并签署最外层 EXE。重新核对内部 19 个文件与离线构建的内容。签名会改变字节和摘要。新包使用独立版本地址，更新 `version.json`、签名声明、校验值和验收证据。
4. 按[微软安装器要求](https://learn.microsoft.com/en-us/windows/apps/publish/publish-your-app/msi/app-package-requirements)验证 HTTPS 下载、版本化不可变地址、离线完整安装、静默模式和 UAC。商店专用签名包须重新测试真实安装、升级、同版修复、文件占用、卸载、原核心恢复、重装和公网矩阵。
5. 在干净系统复核证书链及时间戳，再通过 Partner Center 审核。工具显示本机签名有效仅是其中一项。本版未做商店认证测试。提交前复查[商店政策](https://learn.microsoft.com/en-us/windows/apps/publish/store-policies)和第三方授权。

## Partner Center 文案草稿

**名称**　Clash Kill Switch  
**平台与定价**　Windows 11 x64，免费，GPLv3。需要管理员权限和 Windows PowerShell 5.1。使用网络保护需要另行配置 Clash Verge Rev、TUN 和可用代理。  
**支持**　[项目问题跟踪](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/issues) · [中文说明](../README.zh-CN.md) · [隐私说明草稿](PRIVACY-NOTICE.md)

**中文短描述**

为 Windows 11 上的 Clash Verge Rev 提供断线保护，可选规则、全局和常驻保护。可在托盘查看状态、修复或卸载。

**English short description**

Network protection for Clash Verge Rev on Windows 11. Choose Rule, Global or Always-on and manage recovery from the tray.

**功能与限制**

开启保护前请确认 TUN 和节点可用。切换保护模式会临时中断网络。规则模式依照 Clash 的分流规则运行，DIRECT 目标能看到直连地址。常驻严格保护可在重启后保持断网待命。启用前请确保能在本机恢复。浏览器与 IPv6 设置默认不接管。Claude Desktop Protection 由独立项目提供。

**Features and limits**

Set up TUN and a working proxy first. Switching protection can briefly interrupt traffic. DIRECT rules still allow direct access in Rule mode. Always-on can keep the PC offline across restarts. Enable it only when you can recover locally. Browser and IPv6 changes are optional. Claude Desktop Protection is a separate product.

### 审核复现说明

- 在无敏感会话的 Windows 11 x64 测试机上使用外部完整安装器及参数 `--install --quiet`。允许出现 UAC。安装器返回 0 表示成功，1 表示未完成，应先检查活动防护、旧版迁移、路径和占用。安装后确认服务、快捷方式和 Windows 已安装应用的修改、卸载入口。
- 首次启动保护默认关闭。准备 Clash Verge Rev 2.6.0、匹配的官方核心、有效代理和 TUN 后再测试规则保护。安装配套核心会重启客户端。切到全局前选择固定节点。验证就绪、故障阻断和恢复。测试资料不包含订阅、账号或节点凭据。
- 退出敏感程序，按提示关闭相关保护并恢复原核心。需要用户确认时应停止静默流程。使用安装目录外的同版安装包及 `--uninstall --quiet` 复核卸载，另测图形确认。保留个人设置和独立项目。检查服务、快捷方式、任务、规则、代理及网络恢复。
- 实测截图须使用最终签名构建。官网中的模拟状态预览只用来说明操作位置。待审核的版本地址、身份、隐私网页与联系方式在申请时核对。
