# 保护状态机的有限模型检查

本目录验证四组状态转换，并把十一条故意错误的执行路径与产品回归测试关联起来。仅开发、测试和 CI 使用。安装包无需携带 Java、TLC 或这些模型。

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

## 同一候选的 RC 补充验收

[rc_review.py](../tests/public/rc_review.py) 只读检查 08、09、13–19 的试验数据和现场复核记录。只使用操作员掌控的本地证据目录。输出写入新文件，不执行安装器。以下命令中的 offline 是同一份完整离线构建，rc 是该候选的证据目录。

~~~powershell
py -3 -I -B tests/public/test_rc_review.py
py -3 -I -B tests/public/rc_review.py --installer "$work\offline\setup-check.exe" --service "$work\offline\payload\MihomoAppGuard.exe" --evidence "$work\rc" --output "$work\rc-result.json"
~~~

返回 0 表示补充数据检查通过，1 表示记录中有失败，2 表示缺证。单独运行始终保留 releaseEligible=false。不要把旧文件、回环标签或模拟故障改写为实测。输入为 UTF-8，摘要字段 imageSha256 统一使用安装器的小写 SHA-256。存档需另保留提交、时间、环境、原始记录、设备与时钟对照。摘要能检查文件一致性，不能独立确认试验真实性，放行前还需维护者复核来源、实际观察和覆盖范围。

| 必需输入 | 检查范围 |
| --- | --- |
| exit-sender.json 与 exit-witness.json | 按[严格出口](../tests/public/RC1-EXIT.md)提交带原生计数器的记录。须覆盖 4T、4U、6T、6U 的新旧连接。分流漏检、旧连接留在 A 或许可键确认缺失不能推定已经隔离 |
| activation-sender.json 与 activation-witness.json | 按[首次开启](../tests/public/TRANSITIONS.md)的逐条 JSONL 格式，包含发送端原始计时和独立观察终点。普通、常驻各 100 轮。旧数组仍可单项评分，不能代替完整日志 |
| upgrade-sender.json 与 upgrade-witness.json | 两个数组。每一对沿用[阶段格式](../tests/public/transition_score.py)，各增加 imageSha256、source=remote、component（app 或 core）、state（active、standby、app、off）。四种初态和两类更新分别覆盖双栈 TCP、UDP 新旧流。每次 trial 唯一 |
| service.jsonl | 在获准运行候选的机器用 [Test-Rc3Resources.ps1](../tests/Test-Rc3Resources.ps1) 指定 -Installer、-ExpectedImageSha256（服务程序摘要）、-DurationSeconds 259200 和新 -OutputFile。记录完整首尾、运行编号、连续序号、进程路径核实和原始 CPU 计数。短测、摘要不符、跨次拼接、间隔超过两倍或缺结尾均不够 |
| performance.json | 见下文，同设备、同节点、同负载交替对照。保留每次独立试验顺序及运行记录 |
| field 子目录 | 现场复核和原始事件对应关系见下文。禁止将未做的试验填为通过 |

升级时 active 用 upgrade-active，验证拒绝与取消。standby 用 upgrade-standby，off 用 upgrade-off。应用保护按实际允许的维护路径选 upgrade-app，预期暂停则选 upgrade-active 并保留 state=app。测试前确定计划。受保护时 data 专指禁止直连，开始前和结束后也要求未到达，pulse 在各段独立验证观察通道。原本关闭时各段均需允许通信对照。每个起始状态须另核对实际操作路径、设置、服务重建、原有策略与授权状态。

performance.json 含 imageSha256、source=measured、sets 数组。每组含 16 位小写十六进制 trial、mode（rule 或 global）、strict 布尔值和 verge、v190、candidate 三组测量值，各含 mbps、rttMs、failures。每种组合至少 5 组，并在其中至少 3 组同时提供 idleCpu（整机百分比）和 idleSeconds（至少 900 秒）。[计算器](../tests/public/rc_metrics.py)对比候选与仅开 Verge 的平均空闲 CPU 和吞吐、往返中位数。达到或超过 0.5 个百分点、5% 损失、2 毫秒增量或存在失败，另需 budget-retest 复测记录。阈值是复核提示，审阅时还要检查内存与句柄趋势、长连接和故障恢复。

field 下每类有同名 .json 复核表和 .log 逐行 JSON 事件。表中含 imageSha256、source=field、trial、logSha256 和 checks。checks 使用下表所列键，每项含 verdict 和 events 数组。事件文件每行含同一 trial、imageSha256、case（检查名）、event（事件编号）、verdict、observation（非空脱敏观测对象）。trial 与事件编号使用 16 位小写十六进制。每一项独立引用实际事件，编号不能重复、漏记或多报。verdict 用 PASS、FAIL 或 INCONCLUSIVE。复核表不得覆盖事件中已确认的失败。

| 文件名 | 所需检查 |
| --- | --- |
| identity | token、access、cache、first-hop、boot、crash、port、revoke、repair、uninstall |
| strict | split、timeout、rate-limit、invalid、expiry、recovery-drift、revoke-failure |
| recovery | double-fault、offline、cancel、repeat、tray-unavailable、explicit-release |
| upgrade | pause、standby、app、off、locked、pending、crash、rollback、retry、core、settings |
| hardware | wake 至少 20 次、wired-to-wifi 和 wifi-to-wired 各至少 15 次，以及 reconnect、multiple-nics、usb、dhcp、ipv6、dual-stack |
| network | dns、clock-forward、clock-back、verge-update、http3-new、http3-existing |
| stability | 72h、workloads、leaks、switching、tun-repair、observer-24h、download，出现性能提示时再加 budget-retest |

未提供双机日志时仍可做离线模型检查。传入 -RcEvidenceDirectory 后将同时重算补充证据。正式发行检查必须同时通过原有的公网矩阵和上述补充检查。缺少外部环境时保留 NOT_TESTED 或 INCONCLUSIVE，不能以手改 summary.json 补证。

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
