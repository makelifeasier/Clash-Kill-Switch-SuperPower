# 配套核心更新

## 客户端

v2.0.1 可离线适配内置组合。使用配套核心时，规则保护与全局保护之间的切换通过 Clash Verge Rev 的托盘菜单完成，无需重启。更换或恢复核心仍会重启 Clash Verge Rev。其他组合在按需授权或启用跨版维护后从[项目官网](https://makelifeasier.github.io/Clash-Kill-Switch-SuperPower/core-v1.json)获取签名清单。下载请求只包含固定的清单地址或指定版本的 GitHub 资产地址，无需发送节点、订阅或配置。GitHub 可以看到正常下载请求的来源地址。

升级程序后，即使 Clash Verge Rev 仍为 2.6.0，托盘也能在防护空闲时自动更新已核验的旧版配套联锁核心。仅限已同时授权自动维护和跨版本更新的用户，无需重新设置。换核会短暂断网并重启 Clash Verge Rev。请自行恢复保护，确认就绪后再打开敏感应用。

旧设置仅允许恢复同一核准组合。Clash Verge Rev 升级后的跨版本自动维护要求以前成功启用过配套核心、当前是更高版本的官方原核心、用户已确认并且没有保护任务。手动恢复、检测到客户端降级、服务核心身份不符或尚未完成恢复时，不自动覆盖。托盘发现有新组合后按需检查，失败后延迟重试。清单过期不撤销正在运行的核心。

下载前校验 RSA-3072 / SHA-256 签名、签发时间、有效期及本机已收录的最高序号。同序号不得更换内容。按客户端版本及原版文件摘要唯一匹配。限制下载主机及文件大小，复核压缩包长度、两层摘要与核心版本，保护目录中只选择一个核准摘要。原版备份及本机核验记录位于安装目录的 CoreSwitch 子目录。切换失败保持原有保护要求，按[恢复指南](../installer/使用与应急恢复.md)处理。

## 维护者流程

1. 每日 03:37 UTC 及手动运行的 [候选构建](../.github/workflows/core-candidate.yml) 检查 Clash Verge Rev 稳定版。只读任务核对官方安装器摘要，提取稳定核心，定位 Mihomo 标签和提交，尝试应用联锁补丁并运行测试。格式变化、版本未知或测试失败时须人工处理。任务没有发布权限或签名密钥。
2. 核对 candidate.json、原版摘要、补丁及源码包，独立复建。用隔离 Windows 客机验证升级、允许与拒绝、切换失败后回退、WFP 阻断和恢复，再在目标实机验证。未经核准的候选不得发布。
3. 从上一次已核验的 payload 保留仍支持的 entries。每项只取 Verge、Original、Mihomo、Managed、Archive、Bytes，并加上 Release 数字版本。先准备对应 GitHub Release 下的 ClashKill-Mihomo-v<版本>-win-x64.exe.gz、校验值和对应源码。相同资产名必须对应相同内容。
4. 仅在受信任的 Windows 签名账户使用 Windows PowerShell 5.1 运行 tools/Sign-CoreCatalog.ps1 -Entries entries.json -OutputFile next.json -PreviousCatalog core-v1.json -Serial 2。示例序号适用于第一次续签，此后必须逐次增加。默认有效期 120 天，最长 180 天。请在到期前续签，即使支持列表不变。签名密钥由本机 Windows 密钥存储保护，不放进仓库或 CI。密钥丢失须用新版安装器更新固定公钥。
5. 先发布资产并逐一回读，再把相同的清单字节发布到 gh-pages 根目录的 core-v1.json。核对网站、主分支、版本标签、Release、下载链接、SHA256SUMS.txt、签名清单和对应源码。撤回错误条目时发布更高序号清单，避免回放旧文件。撤回不会终止已运行进程。

[内置核心对应源码](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v2.0.1/Mihomo-v1.19.35-clashkill-corresponding-source.tar.gz) · [旧核心对应源码](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v1.3.0/Mihomo-v1.19.33-clashkill-corresponding-source.tar.gz)

发布前及下载回读后，用 Windows PowerShell 5.1 运行 tools/Test-ReleaseSync.ps1 -Version 2.0.1 -ReleaseDirectory <安装包与完整资产目录> -SiteDirectory <网站目录>。网站目录需包含 index.html、zh/index.html、images 下六张预览图及 core-v1.json。此命令核对中英文文档、下载与校验链接、预览图、安装器版本、清单签名和全部发行校验值。


v1.9.0 内置的更新器仍读取更名前的 GitHub Pages 路径。该兼容入口与[现官网签名目录](https://makelifeasier.github.io/Clash-Kill-Switch-SuperPower/core-v1.json)必须提供同一份有效的已签名文件。更新站点时请同时核对两处摘要。
