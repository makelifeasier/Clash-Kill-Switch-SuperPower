# 虚拟网络出站隔离（独立实验模块）

仅供管理员在授权的隔离环境评估。默认操作为只读 `Status`。模块不会随宿主防护、服务、安装或卸载自动执行。它只添加一条本地持久出站 Block 规则，或按原凭据撤销这条规则。**规则持久化后，关闭脚本、停止宿主防护或卸载程序都不会自动解除隔离。** 不设放行例外，不修改既有防火墙配置、网卡、路由、DNS、TUN、代理或 Claude 桌面保护。

## 目标范围

- `Wsl2All` 固定选中微软的 WSL 创建者 ID，影响同一宿主上这个创建者管理的所有来宾，可能包括依赖 WSL 2 的其他应用。无法按用户或发行版选择。
- `HyperVCreator` 还须明确给出 `-CreatorId`。只接受系统登记且有活动 NAT 端口的非 WSL 创建者，整组生效，包括之后创建的端口。**普通 Hyper-V 虚拟机 ID、交换机 ID、网卡 ID 不可代用**。若未在 `Get-NetFirewallHyperVVMCreator` 中登记，就没有适用的策略目标。
- 仅按当前系统报告的 Hyper-V 防火墙端口检查。WSL 1、VMware、桥接、镜像、FSE、其他未登记虚拟机或未枚举的接口均不在验证范围内。没有活动端口、当前存在非 NAT 端口、端口配置文件未知、策略冲突或防火墙状态不明时，拒绝新增。端口变化后应重新检查。
- 依赖 Windows 11 22H2 起的 Hyper-V 防火墙及相应 NetSecurity 命令。需要本机 Windows PowerShell 5.1 和足够的权限。创建者、端口和配置文件均取自系统，无需启动来宾。不会自动启动虚拟机。

## 使用与恢复

先为目标生成一次随机 GUID（`[guid]::NewGuid()`），**在执行隔离前**将其与创建者 ID 一并保存在仅管理员可访问的安全存储中。每次调用使用同一 GUID。下面假设 `$owner` 已从存储中读取，切勿把真实凭据写入脚本、日志或命令历史。操作同一创建者时要串行执行。

```powershell
Import-Module .\virtual\VirtualIsolation.psm1
$selection = @{ Target = 'Wsl2All'; OwnerToken = $owner }
# 其他已核对的整组目标可改用下一行
# $selection = @{ Target = 'HyperVCreator'; CreatorId = $creator; OwnerToken = $owner }

Invoke-VirtualIsolation @selection
Invoke-VirtualIsolation @selection -Action Isolate -WhatIf
```

`-WhatIf` 只显示变更意图，不检查系统是否具备条件。确认整组可以断网后，用 `Invoke-VirtualIsolation @selection -Action Isolate` 并核对交互提示。规则覆盖所有协议、地址、端口和配置文件，优先级 1。只核对本地持久存储与当前有效存储。出现更高或同等优先级的相关允许规则时不确认覆盖。

解除前确认可以恢复原有网络策略，执行 `Invoke-VirtualIsolation @selection -Action Release`。来宾已经关机仍可按该凭据撤销。成功后应看到 `RuleState=Absent`，仅表示该模块的规则不存在，其他策略可能继续阻止联网。

- 规则名含创建者和随机凭据的 SHA-256 标记。释放时按创建者范围枚举，对照规则全名、显示名、来源、目标、启用状态、优先级、方向、动作及全部选择条件。只将匹配的持久存储实例传给删除命令。规则已漂移、重复、来源异常或凭据错误会拒绝删除。此机制防误操作，无法对抗能改写规则的其他管理员。
- 写操作失败会抛错，**可能已写入**。保留凭据并重新执行只读查询。不会因核验失败自动撤销阻断。所有权无法确定或凭据丢失时请管理员逐项核对，不要批量删除规则。系统读写没有事务保证，需避免其他管理工具并发编辑。

## 如何解释状态

| 字段 | 含义 |
| --- | --- |
| `RuleState` | `Active` 仅说明两处规则匹配且 ActiveStore 的 EnforcementStatus 为 OK。其余为缺失、执行未确认或读回异常。 |
| `Coverage` | `NatOutboundRuleOnly` 仅指上述规则与当前已枚举 NAT 端口、三个配置文件的检查通过。其他情况均为 `Unconfirmed`。 |
| `Gap` | `HostLoopbackUnexcluded` 表示未排除宿主回环通路。即使规则有效也可能出现。 `TrafficUntested` 表示尚无流量验证。其余值提示未覆盖原因或系统报错。 |
| `TrafficVerified`、`ProxyVerified` | 始终为 false。没有业务连通、指定代理出口、旧连接断流或整组无泄漏的证明。 |

本模块不关闭宿主回环，不处理 DNS 隧道、来宾调用宿主进程、其他转发器、已有会话或设备直通。没有持续监测或自动重试。需要彻底断网时，不能仅凭这一状态恢复敏感业务。

## 验证

```powershell
powershell.exe -NoProfile -File tests\virtual\Test-VirtualIsolation.ps1
powershell.exe -NoProfile -File tests\virtual\Test-VirtualIsolation.ps1 -CheckBinding
```

默认测试只从语法树提取纯逻辑，读写均由内存替身完成。可选参数读取本机 NetSecurity 命令元数据并生成只有参数绑定的替身，未调用真实防火墙。尚未验证真实提供程序对字段的规范化、实际策略合并、重启后状态及流量。实测需另行授权的环境，记录同一路径隔离前、中、后的独立接收端逐条日志，分别检查 IPv4、IPv6、TCP、UDP、DNS、既有与新连接、宿主中继和非目标来宾。缺有效对照或收包记录的路径保持未知。

微软文档说明了[创建者范围、宿主回环和本地规则合并](https://learn.microsoft.com/en-us/windows/security/operating-system-security/network-security/windows-firewall/hyper-v-firewall)、[优先级和选择条件](https://learn.microsoft.com/en-us/powershell/module/netsecurity/new-netfirewallhypervrule?view=windowsserver2025-ps)及[按创建者查询配置文件](https://learn.microsoft.com/en-us/powershell/module/netsecurity/get-netfirewallhypervprofile?view=windowsserver2025-ps)。
