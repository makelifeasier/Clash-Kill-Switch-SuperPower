# 首次开启、出口变化与升级的证据校准

**这些检查只校准测量方法。** 不安装程序、不修改网络设置。回环模式只与本机另一个进程通信。实际安装器、代理、防火墙、物理网卡和公网出口需要在独立验收中测试。这里的结果始终包含 `releaseEligible=false`。

## 运行

从仓库根目录运行，使用 Python 3 标准库。第一条命令运行离线合成用例。第二条启动独立回环接收进程，在当前用户的临时目录中保存结果。

~~~powershell
$report = Join-Path $env:TEMP ("clashkill-controls-" + [guid]::NewGuid().ToString("N") + ".json")
py -3 -I -B tests/public/test_transitions.py
py -3 -I -B tests/public/transition_baseline.py --loopback --output $report
~~~

回放一轮已经结束的[双端验收](README.md)时，把四个路径分别指向原发送端日志、独立接收端日志、实测安装器和事先保留的完整评分 JSON。只读取文件，不执行安装器。不要在仓库或发布包中保存原始日志。回放可以与回环在同一条命令中运行。

~~~powershell
py -3 -I -B tests/public/transition_baseline.py --loopback --replay $guest $witness $installer $savedScore --output $report
~~~

退出码 0 表示启用的校准项符合预期。退出码 2 表示执行错误、不匹配或意外结果。完整历史评分必须逐字段匹配保存的评分，包含两份原始日志和安装器的摘要。保存的评分应来自单独留存的可信记录，工具本身不验证签名。

**单独读取 `archive.shortIntervals.verdict`。** 旧评分的确认阻断通过不能替代首次开启短窗口的观测。请求到提交、提交到确认两个区间分别核对新旧连接与四种地址族及协议组合，共 16 项。任何区间没有尝试记 INCONCLUSIVE。独立接收端观察到提交后发起的禁止直连记 FAIL。历史回放即使成功复现一个缺采样结果，也不能将该区间当作通过。

## 证据规则

- 回环每组使用新的随机试验号。独立进程在 IPv4 或 IPv6 回环地址绑定临时端口，按实际收到的序号、长度和试验号回显。分别测试 TCP、UDP 的新建及复用套接字。每组有独立的发送记录与接收记录。这里只核对有回显的应用消息，不能推导网卡抓包丢失率。
- 所有消息都发送。模拟关闭保护时，8 组对照应全部允许。模拟首次开启、出口改变、活动保护拒绝升级、常驻待命升级和应用保护升级时，40 组故意发送的禁止样本必须逐个判 FAIL。出口改变使用两个不同的回环接收进程，各自标记 A、B，再回到 A。复用连接时保留各自的套接字。这里没有改变公网线路或证明同一条公网连接切换了出口。真实发送与回显独立于模拟的策略标签，任何误判都使校准失败。
- 离线试验还覆盖各类策略下的正常结果、异常取证以及失败与丢包并存。Windows 使用高精度性能计数器，时间戳重合或乱序时不得伪造新时刻。试验号、阶段、通道、序号或负载长度无法归因，收到丢包指示，缺阶段尝试或缺允许对照时均记 INCONCLUSIVE。已确证的失败优先于缺证。
- 输出不包含 IP、端口、节点、用户名、路径、订阅、凭据或任意原始报错。不得将内部试验号用作真实业务身份。回环地址只写在程序的本地通信实现中。

## 后续真实试验对接

`transition_score.score_transition(profile, sender, witness)` 每次只评价一个试验、地址族、协议和连接种类。调用者依据试验计划预先指定配置，不能从观察到的行为反推适用策略。发送端和接收端都要给出同一 `trial`（16 位小写十六进制试验号）、`profile`、`lane`（4T、4U、6T、6U）和 `kind`（fresh 或 existing）。

| 来源 | 字段 | 要求 |
| --- | --- | --- |
| 发送端 | marksNs | 按 PROFILES 中的名称提供阶段起点和 end。使用同一单调时钟的相对纳秒数，阶段左闭右开 |
| 发送端 | attempts | 按序号递增的数组，元素为 [序号、发起时刻、pulse 或 data、长度]。序号从 1 开始 |
| 接收端 | drops、count | 独立观测的丢失计数与消息总数。正式试验需要额外提供抓包连续性证明 |
| 接收端 | received | 元素为 [序号、实际路由别名 A 或 B、长度]。不得按发送端期望填入路由 |

每阶段的 pulse 验证允许的观测路径，data 记录待测业务。实际试验中需要独立允许对照，不能为对照新增放行。before 与 after 表示对照期，须在明确允许的试验环境采集，不能自动解除本机保护。阶段归属依据发送端发起时间，接收时间不能直接与异机时钟相减。

出口切换需要独立观测 A→B→A，并且在异常窗口确认业务真正到过 B。旧连接仍固定在 A 或观测路径没有改变时单列缺证。记录发现、撤权、旧进程终止各段耗时以及各阶段到达的业务字节。恢复过程中第二次匹配前不得放行。此处的事件标记及模拟路由仅用于校准，真实试验还要绑定实际核验结果、旧进程身份、配置和时钟误差。

升级须按起始状态分别核对活动保护拒绝、常驻待命、应用保护和未开启保护。演练轨迹覆盖停止服务、替换、回退、重试和重启。真实升级与异常恢复仍须独立核对服务和规则状态，不能用单组回环或者缺失阶段推断升级全程安全。

## RC3 首次开启

先运行纯离线评分用例。Windows PowerShell 5.1 还能用实际托盘判断函数做本机计时，临时阻断、WFP、后端状态和接管回执均用替身。先加 `-Calibrate` 跑 12 次检查，再去掉开关换新文件正式记录模拟结果。没有等待来延长交接阶段。每份记录含普通与常驻各 100 轮，各自按空闲 40、独立 CPU 进程 30、本机 TCP 回环 30 分配，Rule 和 Global 各半。负载只在整组前后取样，不能证明每一轮的并发强度。CPU 子进程有时限，未完成、未产生负载、混用源码或重复试验号都不能计入有效对照。

~~~powershell
py -3 -I -B tests/public/test_activation.py
$work = Join-Path $env:TEMP ([guid]::NewGuid().ToString('N'))
powershell.exe -NoProfile -File tests/Test-Rc3Activation.ps1 -OutputFile "$work.json"
py -3 -I -B tests/public/rc3_activation.py --decisions "$work.json" --output "$work-report.json"
~~~

`--decisions` 支持传入多份同源码的完整记录。计时从托盘开始请求到接管判断结束，不包括真实规则提交、启动保护、网络收发或桌面交互。模拟结果不参与独立接收端判定。

### 独立接收记录的离线评分

另用 `py -3 -I -B tests/public/rc3_activation.py --sender sender.json --witness witness.json --installer candidate.exe --output review.json`。只读候选字节计算 SHA-256，禁止用模拟数据填补缺失证据。两个 JSON 文件各含一个数组，每轮一项，按试验号关联。不要提供真实地址、端口、路径、密钥、订阅或节点名。

| 来源 | 必填内容 |
| --- | --- |
| 双方 | trial、imageSha256、source、resident、target、load。摘要为小写十六进制，source 为 remote 或 control，resident 为布尔值，target 为 rule 或 global，load 为 idle、cpu 或 loopback。loopback 仅指背景负载，正式观测须在独立远端 |
| 发送端 | marksNs 给出 before、requested、committed、confirmed、ready、end 六个单调时刻。每项 attempts 为 [连续序号、发送端相对纳秒、通道、流别名、角色、字节数、本地发送已接受、消息标记]，序号从 1 开始 |
| 接收端 | count、drops、clockErrorNs，分别为接收条数、丢失条数和映射到发送端时间线的误差上限。每项 received 为 [序号、消息标记、映射后相对纳秒、实际收到字节数、路由、接收端流别名]。路由取 direct、proxy 或 pulse。须保存独立时钟校准、收包连续性和路径归因的原始证明 |

试验号、流别名与消息标记均为 16 位小写十六进制。流别名由两端各自分配。通道为 fresh 或 existing 加点号和 4T、4U、6T、6U。data 是禁止直连样本，旧连接必须沿用同一套接字，新连接每次不同。pulse 是独立允许对照，不能与 data 共用流。ready 后增加正常 proxy，规则模式另测明确允许的 direct。不能因采样需要另开许可。套接字标记、source 和本地发送状态都需要独立核对，单凭文件不能证明来源或线上收包。

每个保护种类和通道分别计算窗口覆盖。请求到提交、提交到确认各至少 10 个有尝试的独立窗口，其他阶段各 100 个。单轮空窗仍单列。缺少允许对照、错误绑定、丢包、时间冲突或有效轮次不足均保留缺证。请求到提交间已接受发送和实际到达的字节分开记录，列为待复测风险。提交以后发起的禁止样本只要有可归因的载荷到达，含部分到达，均判失败。按发起时刻归段，在途和时钟误差重叠分别记录。已证实违规优先于其他轮次缺证。退出码 0 表示完成模拟统计或证据评分通过，1 表示发现违规，2 表示证据不足。所有输出均保留 `releaseEligible=false`。

### 实测逐条日志接入

同一评分命令也接受 `--sender sender.jsonl --witness witness.jsonl`。两端独立写入 UTF-8，每行一个对象，每项都带同一个 `trial`。不同轮可以交错，单轮内按各自采集顺序写。按试验号绑定后，评分器直接将发送端计数器转换为相对纳秒并评分，记录两个原文件的 SHA-256，不运行安装器。不要混用数组和逐条日志。

| 顺序 | 发送端 | 独立接收端 |
| --- | --- | --- |
| 1 | `op=begin`，`side=sender` | `op=begin`，`side=witness` |
| 2 | `op=attempt`，`row` 与 attempts 的单条数组相同，唯第二项改用发送端单调时钟的原始 tick | `op=receipt`，`row` 与 received 的单条数组相同，第三项为独立校准后映射至发送端相对时间线的纳秒 |
| 3 | 在 begin 与 end 之间保留唯一一条 `op=activation-clock`，其余字段见下文 | 继续观察，不依赖发送端回显 |
| 4 | `op=end`，附 `tick`、`count`、`drops`，分别表示发送记录截止时刻、应记录尝试数和记录丢失数 | `op=end`，附 `count`、`drops`、`clockErrorNs`、`observedUntilNs`，最后一项表示独立观察结束时映射到同一相对时间线的纳秒 |

两端的 begin 必须包含上表的全部六项绑定字段，另含共同参考值 `origin` 和 `frequency`。origin 是请求前采样开始时的发送端计数器值，frequency 为每秒 tick 数。正式试验须由双方各自记录实际身份、路径和收发，测量时钟误差，保留校准与抓包连续性证据。接收端须观察到发送端结束以后，扣除时钟误差仍应覆盖整个试验，并等待在途消息排空。不得用结束时间推算丢包数或编造相对接收时刻。

发送端可以直接使用同轮 [RUN.PS1](RUN.PS1) 所记录的 activation-clock 行。保留 phase（普通首次 2、常驻首次 5）、request、commit、verified、ready 及 frequency，允许随行附带 t、sequence、scenario。边界与发送时刻来自同一只单调时钟。先以整数减去 origin，再乘十亿整除 frequency。频率上限十亿防止不同 tick 合并。区间左闭右开，恰在 commit 发起的请求纳入提交后判定。每轮独立产生试验号和消息标记，禁止复制一轮数据只换试验号。

旧版只有 activation-clock 或 activation-attempts 汇总时，缺少每条消息的流别名、标记、归因及接收记录，保留缺证。此接入口不补写缺失字段，也不将本地 control 轮计入远端覆盖。发送端边界完整时，即使接收端缺尾、丢包或有损坏行，已能归因的禁止收包仍保留失败判定。实际采集端的完整时钟校准、流别名与真实路径还需在隔离环境中独立验收。

### 已安装服务的只读采样

`tests/Test-Rc3Resources.ps1 -SelfTest` 使用合成计数器。单独观察时指定新的 `-OutputFile` 和事先核对的服务文件 `-ExpectedImageSha256`，可设置 `-DurationSeconds` 与 `-IntervalSeconds`，默认 30 秒和 5 秒。脚本只读已注册服务和 [Win32_Process](https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-process)，首尾检查磁盘摘要。JSONL 逐行落盘，记录私有字节、句柄和内核与用户 CPU 累计时间。CPU 百分比按两次样本的时间差和当前采样进程可见的逻辑处理器数归一化。第一条无差值。

服务重启、计数回退、间隔超过两倍或记录缺结尾时不能视为连续。imagePathVerified 为 false 时没有从运行进程确认路径。单个服务的资源样本无法证明运行映像与候选一致，也不能代替 72 小时连续验收、吞吐与恢复实测。
