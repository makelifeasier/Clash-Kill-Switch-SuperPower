# 保护状态机的有限模型检查

本目录验证四组状态转换，并把九条故意错误的执行路径与产品回归测试关联起来。仅开发、测试和 CI 使用。安装包无需携带 Java、TLC 或这些模型。

## 在本地复现

从仓库根目录使用 Windows PowerShell 5.1 或 PowerShell 7。准备 Java 17 和 [TLA⁺ Tools v1.8.0 的 tla2tools.jar](https://github.com/tlaplus/tlaplus/releases/download/v1.8.0/tla2tools.jar)。[Cases.psd1](Cases.psd1) 固定了校验值。脚本不联网下载工具，不需要管理员权限。每次验证请使用独立、可信任的输出目录。

```powershell
$out = Join-Path $env:TEMP ('ClashKill-proof-' + [guid]::NewGuid().ToString('N'))
$jar = 'C:\Tools\tla2tools.jar'
.\formal\Run-Verification.ps1 -TlaJar $jar -OutputDirectory "$out\formal"
.\tests\Verify-Offline.ps1 -OutputDirectory "$out\offline"
.\formal\Test-Refinement.ps1 -FormalDirectory "$out\formal" -OfflineDirectory "$out\offline" -OutputDirectory "$out\links"
```

将 `$jar` 改为本地文件路径。也可使用 `-JavaPath` 指定 Java。已有同次完整离线构建时，可把最后一条命令中的离线目录改为该构建根目录。离线构建仍遵循项目的配套核心准备流程。每个模型或负向用例默认最多运行 120 秒，超时算失败。

- `formal/summary.json` 列出每个模型的不同状态数、预期结果、退出码、文件摘要和轨迹。保留同目录下的 `tlc-*` 子目录，其中有运行副本和日志。正向模型必须完成全图搜索与时序属性检查。负向模型只替换配置里的 `Fault`，须命中指定属性、退出码和相关执行步骤。解析失败、死锁或任意其他报错均不能替代预期反例。
- `links/summary.json` 记录反例与源码回归组的对应关系。脚本核对本次模型与配置、TLC 日志和反例原文，要求离线检查组完整且全部通过，并对比打包的关键脚本、过滤代码和服务文件。它把测试结果和模型关联起来。它没有证明源码与模型逐步等价，也不能独立证明外部提供的构建可信。
- 只在命令成功且两份摘要均满足 `success=true` 时采纳结果。抓包、外部接收端和系统故障注入仍按 [客机验收规范](../tests/guest/README.md) 独立判定。缺失网络观测不能用模型通过来补足。

## 五个阶段与验收入口

1. 定义模式、临时阻断、持久阻断、连接清理、可用性及用户授权的边界。明确初次激活与切换已有保护的区别。
2. 穷举规则和全局的双向交接，检查不能提前撤销阻断、不能在旧连接未清理时提交。
3. 引入竞争、迟到确认、服务重启、托盘和核心退出，分别验证安全条件与有前提的恢复条件。
4. 将范围扩到常驻策略、配套核心更新和回退、严格应用许可。用十一项故意破坏条件的试验检验模型，逐一关联实现中的回归用例。
5. 联合离线构建、模型检查、真实双机测试和反向证据自检。保留可追溯的原始记录、摘要和每个反例的日志。发现新的失败路径时，先补回归用例再修复。

已有完整离线构建时，一条命令可运行四个模型并比对全部检查。以下命令仅做无副作用的本地验证。

~~~powershell
.\formal\Invoke-Assurance.ps1 -TlaJar $jar -OfflineDirectory "$out\offline" -OutputDirectory "$out\assurance"
~~~

拉取请求、手动检查和 Windows 构建工作流也调用同一入口。未提供双机证据时，即使离线检查成功，摘要也会显示 `public=NOT_TESTED`、`releaseEligible=false`。工作流只证明所测内容，不补填公网结果。脚本不安装产品，不向外传送日志。

本机替换前使用[独立接收端实测](../tests/public/README.md)的完整命令并指定 `-RequirePublic`。遇到泄漏证据标记 `FAIL`，记录缺失或识别失败标记 `INCONCLUSIVE`，两者均以非零退出码结束。先看 `summary.json`，再看 `models/summary.json`、`links/summary.json`、`public.json` 与 `evidence-controls.json`。安装时再次核对同一个安装包的 SHA-256。日志、临时密钥和安装包均保存在仓库外。

## 模型与实际边界

| 模型 | 检查的安全条件 | 实现及假设 |
| --- | --- | --- |
| [ModeSwitch](ModeSwitch.tla) | 双向切换、旧连接清理、接管时目标规则仍在、迟到回执、竞争、托盘/服务/核心先后退出、就绪读回 | [ManagedCore.ps1](../ManagedCore.ps1) 的切换和最终校验、[服务](../service/AppGuard.Service.cs) 的代次及持久阻断、[KillSwitch.cs](../KillSwitch.cs) 的接管事务、[托盘](../Tray.ps1) 的激活与接管 |
| [Resident](Resident.tla) | 持久规则及开机规则只能经用户授权改变，普通关闭或进程丢失不得取消常驻，常驻规则与全局使用不同的会话许可，外部切换等待确认时保持阻断 | `ProtectServiceTransition`、`ChangeResident`、动态会话镜像。把已核准的 WFP 提交视作原子动作，含重新绑定后的状态 |
| [CoreUpdate](CoreUpdate.tla) | 自动维护和规则入口须复核权限、空闲及候选身份，失败回退未核准时保留阻断，规则入口保留外层阻断 | `Invoke-ManagedCoreChange`、[更新策略](../core/UPDATES.md)。每次新请求单独验证，动态阻断所有者在更新期间存活。凭据合法性、镜像校验和互斥锁有效性作为输入 |
| [AppProtection](AppProtection.tla) | 同一有效时期的两次配对结果才能授权。旧的异步结果丢弃，撤销未确认时停止代理，服务重启重新核验 | [严格应用许可](../service/AppGuard.Strict.cs) 的 `StrictProbe`、`StrictTick`、`IsolateLocked`。以看门狗或回调实际发现超时、失配的时刻离散建模，不对第三方代理的下一条连接作保证 |

**切换的起点是已有有效保护。** 待命尚未建立前的首次点击、已发出的数据、策略执行的物理时间及操作系统实现都需实测。规则保护中明确允许的分流与未经授权的绕行分别建模。模式切换的 `ticket` 只区分本次、旧次和缺失，代表服务代次与托盘操作编号的有效性，不模拟 GUID 的具体取值。

核心会在申请阻断前读取代次，首次 `hold` 可以使用这次读取。重复或冲突申请、切换、服务重新启动及提交使旧回执失效。模型把对同一操作串行化、同代控制回执、目标模式与配置核验抽象为阶段转换。重叠请求与持久化失败归为 `Reject`，真实调用顺序由 `ModeReceiptIsolation`、`ModeRestartReceipt` 和 `ModeReleaseBoundary` 补测。模型中的故障可在这些阶段之间发生，未穷举每条机器指令之间的交错。

**普通全局会话有生命周期限制。** 当托盘进程消失，且当时没有持久阻断，动态全局规则会随会话一起消失。模型将其标为 `SessionEnded`，不承诺该区间继续保护。再次进入分析需用户重新建立阻断。需要跨托盘退出和重启的保护，请单独验证已授权的常驻策略。就绪检查针对发布所用的观测，不保证旧界面刷新延迟为零。

**阻断无法核实时必须单独报告。** 切换时若服务仍持有经核验的持久阻断，托盘可以交出临时阻断，但不能报告就绪。自动维护中若动态阻断无法核实，只允许进入恢复流程，重新确认后才尝试回退。模型中的 `AwaitRenewal` 代表尚待处理，仍保留句柄，不能据此推断该时段的真实网络过滤效果。

**恢复有前提。** 每个模型允许任意长的有限故障序列。检查活性时假设故障最终停止，依赖恢复，持续可执行的推进步骤最终得到调度，必要时用户发起重试、修复或重新授权。不保证无限故障下恢复，不规定现实世界的完成时限。应用模型中恢复后的连续观测假设均可成功。四个模型分别检查，模型之间的组合行为还需集成测试。

## 反例如何对应回归测试

| 负向用例 | 故意移除的条件 | 实现测试示例 |
| --- | --- | --- |
| `EARLY_RELEASE` | 核验后目标全局规则消失仍解除阻断 | [ModeReleaseBoundary](../tests/service/ResidentBrokerTests.cs) |
| `STALE_ACK` | 接受上次同模式切换的确认 | [ModeReceiptIsolation 和 ModeRestartReceipt](../tests/service/ResidentBrokerTests.cs)、[托盘激活编号](../tests/Test-ActivationHold.ps1) |
| `LOST_HOLD` | 服务退出丢失持久阻断 | [服务恢复](../tests/service/ResidentBrokerTests.cs)、[切换异常](../tests/Test-HotHandoff.ps1) |
| `SKIP_DRAIN` | 旧连接尚未清理就提交 | [存活连接检查](../tests/Test-HotConnections.ps1) |
| `FALSE_READY` | TUN 消失后仍发布就绪 | [状态读回](../tests/Test-ModeReadback.ps1)、[最终读回](../tests/Test-HotHandoff.ps1) |
| `NO_RETRY` | 健康恢复后仍永久等待 | [新回执重试](../tests/service/ResidentBrokerTests.cs)、[全局重试](../tests/Test-LegacyEntry.ps1) |
| `RESIDENT_OFF` | 托盘退出时误撤持久规则 | [常驻生命周期和授权](../tests/service/ResidentBrokerTests.cs) |
| STALE_RULE | 服务结束后错误保留常驻规则许可 | [模式服务生命周期](../tests/service/ResidentBrokerTests.cs) |
| OPEN_FOLLOW | 收到外部切换请求后过早放行 | [常驻接管检查](../tests/Test-ResidentTray.ps1) |
| `UPDATE_ROLLBACK` | 回退失败时提前释放更新阻断 | [恢复待处理](../tests/Test-RuleCore.ps1)、[兼容状态](../tests/Test-ManagedCore.ps1) |
| `STALE_LEASE` | 把上次策略或代理的观测计入当前许可 | [StrictRestart 和 StrictFailures](../tests/service/StrictExitTests.cs) |

正常模型出现反例时，请保留该次日志，将事件顺序缩减为可复现的产品测试，再修复代码并重跑。只有故意错误模型命中预期反例才算负向检查通过。模型通过不能推出所有真实网络流量都已受控。
