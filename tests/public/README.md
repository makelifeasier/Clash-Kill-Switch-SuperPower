# 双机公网验收

该目录仅供维护者使用。安装包不带测试工具。运行一次需要一台专用 Windows 客机、一台独立的 Linux 接收端及允许对外测试的双栈网络。Windows 脚本会安装候选包、修改**测试副本内**的保护设置、断开网卡、停止服务和核心。请先保存快照。不要在个人电脑上运行 RUN.PS1。接收端没有互联网默认路由。宿主侧 relay.py 只为预设的 Cloudflare HTTPS 和 STUN 目标建立外连，公网对照会让目标看到测试出口。

## 1. 准备本地文件

在 Windows x64 上用 Windows PowerShell 5.1 构建。$out 是本次专用、受限的工作目录，位于仓库之外。使用新目录以免混入前一轮证据。$core 是按项目现有流程准备的配套核心目录。需要与项目兼容的 Go 工具链和 transport/go.sum 固定的依赖。离线时可指定已备好的模块缓存并设置 GOPROXY=off。

~~~powershell
.\tests\Verify-Offline.ps1 -OutputDirectory "$out\offline" -ManagedCoreDirectory $core
.\tests\public\Build-Lab.ps1 -OfflineDirectory "$out\offline" -OutputDirectory "$out\trial" -GoExe $go
~~~

同一次构建会把随机编号编入双端探针，生成两天内可用的测试证书。media 目录用作只读光盘的根目录，卷标为 CKSPUBLIC，光驱为 D。witness 目录的 test.key 仅给接收端，绝不能放入 Windows 光盘、安装包、日志包或 Git。接收端私有证书只在对应探针中受信，公网 HTTPS 独立使用系统信任链。

## 首次开启的时间记录

完整试验的阶段 2 使用独立目标端口 8140 记录新连接。阶段 2 的原有阻断后探针保留。已有连接从请求前开始，按通道和消息序号记录发送时刻。新连接按地址族、协议和来源端口关联。以发送端同一单调时钟记录请求、过滤事务提交返回、首次读回确认和正式规则接管确认。接收时间仅用于定位原始日志，不能用两台机器的时钟差判定在途包。

报告的 `activation` 将请求前、请求到提交、提交到读回、读回到接管和接管后分开统计。确认后发出的禁止直连被独立接收端观察到即为失败。关联不唯一、时间缺失、缺少对照或抓包缺口均不能通过。发送时间记录在应用调用前，不能据此断言数据离开网卡的精确时刻。允许的规则直连仍按各自的对照条件判定。

单独运行 Resident 时，阶段 5 以 8105 记录首次开启，使用 `check_activation(..., resident=True)` 分析该次新连接。完整试验中阶段 5 是已受保护的切换，8105 仍禁止外发。两种记录不可混用。真实窗口计时只认可目标托盘进程可见且可操作的窗口，不包括登录任务的实际触发验证。

离线可运行 `python -I -B tests/public/test_activation.py` 验证时间归类和拒绝缺证的行为。指定 PythonPath 的形式化检查及完整验收会自动运行这些用例。离线结果不计入双机公网验收。

## 2. 连接隔离环境

- 两台测试机只连同一私有虚拟交换机，不接 NAT、桥接或宿主虚拟网卡。所有串口文件均为空白新文件，跨重启时追加写入。不要把云端或个人账户放入测试机。
- Linux x86_64 接收端使用单个 e1000 网卡，MAC 为 00:50:56:00:24:72。准备 ip、stty、可信的系统 CA 根证书、正确的系统时钟和可用的串口。将 cklab、test.der、test.key 放到 /opt，程序设为可执行，密钥仅 root 可读。在这台专用副本内以 root 执行 start.sh。该脚本为私网和测试上游分配地址，程序监听 DNS、DoH、QUIC、回显和代理接口，同时记录入站探针元数据。不保存抓包载荷。
- Linux COM1 输出至 witness.log，COM2 配为由虚拟机创建的本机命名管道，另一端为应用，管道名为 \\.\pipe\ckspub_ 后跟 media/RUN.TXT 中的 16 位编号。启动接收端前在有授权的 Windows 测试主机上启动下方程序。它不监听网络端口，管道关闭后退出。测试两个出口均须可用。
- 建议给 Windows 测试副本分配 4 个逻辑处理器，启动时须保证每路发送和连续采样的最大间隔均小于 4.5 秒。Windows 11 测试副本的 COM1 输出至 `relay.py` 同目录的 `guest.log`，宿主中继只读取本轮启动边界标记。配置 IPv4 192.168.247.4/24，无物理默认路由。脚本补充 fd24:7::4/64。预装可升级的旧版 Kill Switch、配套核心、Clash Verge、Chrome、Edge、Brave 与 Firefox。关闭所有测试浏览器。Clash Verge 需要启用 Meta TUN、规则模式、混合端口 7897 和配套核心的命名管道。GLOBAL 固定选择单一 HTTP 节点 LabPinned，目标 203.0.113.70:18443，经接收端所在的私网路由到达，测试域名经 LabPinned 转发，禁用外部订阅。启动时手动与常驻保护均关闭，隐私选项均关闭，专项应用策略为空或停用。应用探针独占本机端口 18691，专用首跳是私网接收端的 192.168.247.253:3128。不要将用户的设置、订阅及 Cookie 复制进来。

~~~powershell
$id = (Get-Content "$out\trial\media\RUN.TXT" -Raw).Trim()
& $python -I -B "$out\trial\relay.py" $localIPv4 $localIPv6 $id
~~~

等待接收端输出 START ready、连续 CAP 和两次 PUBLIC TEST HTTP/1.1 200 OK。若网络和角色不符，请停止测试并核实拓扑。

## 3. 实测与重启

在隔离 Windows 客机中使用已提升权限的 Windows PowerShell 5.1 运行第一条。等 `guest.log` 出现 `boot-armed` 且 `verified` 为真，接收端出现对应的 `BOUNDARY <编号> 1 0 0 0` 和第一条阶段 1 的 `BOOTCAP` 后，重启**该客机**。保留接收端和两份串口日志，等待客机开机任务写入 `early-online`，确认 `shell` 为假再登录。使用同一张只读光盘运行第二条。缺少任一标记时应保留诊断记录，恢复干净的测试副本重试。

~~~powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File D:\RUN.PS1 Final
# 仅在本次客机重启并收到登录前探测记录后执行
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File D:\RUN.PS1 BootRead
~~~

看到 boot-done 后再等至少两次 CAP，正常关闭 Windows 客机，再关闭接收端。保留两份完整原始日志。观察器丢包、编号不一致、通信对照缺失、测试中断或日志缺损时，先排障，再从快照用新编号重跑。不要复制、拼接或手改证据。Smoke、Wake、Check 等排障命令不计入最终结果。

## 4. 在本机自动判定

~~~powershell
.\formal\Invoke-Assurance.ps1 -TlaJar $jar -OfflineDirectory "$out\offline" -OutputDirectory "$out\verified" -GuestLog "$out\guest.log" -WitnessLog "$out\witness.log" -PythonPath $python -RequirePublic -RcEvidenceDirectory "$out\rc"
~~~

主入口运行[模型和回归检查](../../formal/README.md)，交叉核对试验编号、安装器 SHA-256、19 个已装文件、重启标识、节点与模式、真实发送次数、独立接收、抓包序号、收包计数与丢包。使用本机可信的原始记录，不假设串口日志具有防伪能力。测试判定器还在内存中改动证据进行 66 项自检，原始文件保持只读。summary.json 的 success 与 releaseEligible 均为 true，且 public 为 PASS 时才满足本目录的验收条件。该结果不触发安装或发布。

重启待命单列 `bootVerdict`。只有完整双端验收通过、重启前后四路通信对照成功、开机探针连续运行、跨重启抓包无缺口且无外发 IP 数据时，才计为 PASS 并汇总四路尝试次数。发现待命外发包或启动探针直连成功计为 FAIL。缺证、丢包或整轮未能证明通过时，不给出通过结论。主动发包从开机任务开始，之前由独立接收端持续观察。ARP 和 IPv6 邻居发现单列计数。

| 验收内容 | 覆盖与限制 |
| --- | --- |
| 公网对照 | 客机实发 TLS 请求，由受限通道转到公网 IPv4、IPv6 或代理路径。浏览器使用全新配置，加载 HTTPS 和本地 WebRTC 页面。Chrome、Edge、Brave 的关闭与恢复阶段必须收到真实 STUN 响应。Firefox 的默认行为可能仅产生掩码候选，严格模式须关闭接口。 |
| 协议 | 私网独立接收端实测 IPv4 和 IPv6 的 TCP、UDP、DNS over UDP/TCP、DoH 及 QUIC。QUIC 使用专用测试协议，未覆盖 HTTP/3。UDP 超时不能单独证明拦截。 |
| 保护转换 | 31 个持续探测阶段，含正对照、规则与全局切换、常驻待命和恢复、四类故障、重启前后。持续探针在两种模式切换时包围操作。首次开启按发送时间分别统计已有连接与新建连接。 |
| 常驻保护 | 先验证旧配套核心原位升级、双向切换、真实托盘自动跟随、全局托盘崩溃及规则服务崩溃。分别验证临时许可撤销和对应的重新接管。独立接收端从关机前持续观察到重启后读回待命，核对采集连续性和两端正对照。登录前启动主动探针，记录 IPv4 和 IPv6 的 TCP、UDP 及公网 HTTPS。只在 Windows 开机任务启动后有主动发送记录，未发送的时段只能说明接收端未观察到非预期流量。 |
| TUN 故障 | 规则和全局模式均在故障解除后调用安装版托盘的恢复判断与工作函数，核对断网保护、原节点、模式、过滤规则和公网 HTTPS 恢复。计时从复核开始，不含托盘定时器等待。 |
| 可用性 | 测试仅代表本次系统、浏览器、时间窗口和受控出口。普通全局会话随托盘进程退出而消失。需要跨退出、重启保护时单独启用常驻策略。 |
| 应用保护 | 使用同一程序的两个路径，只保护其一。首次启用必须拒绝正在传输的目标进程，退出后验证代理 HTTPS、直连隔离、监听端口、规则替换、服务与代理重启、配置漂移、停用和应急清理。配置文件已被只读锁定时，先验证写入被拒绝，再仅对测试文件临时禁止服务重新读取。确认服务识别异常、阻断仍在，恢复后核对文件摘要和访问权限。此分支测量读取失败，单列于内容改变场景。系统 DNS 防护保持关闭，原始 DNS 套接字测试单独计分。 |
| 独立范围 | 更多指定应用的身份隔离、路径和故障矩阵见 [guest](../guest/README.md)。此处的浏览器及整机网络测试不能替代该矩阵、跨浏览器版本升级、实机休眠和第三方复现。 |
