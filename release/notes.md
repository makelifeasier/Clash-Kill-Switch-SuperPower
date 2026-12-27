### @TAG@ · 指定应用的专用账户隔离

内部开发构建。可选的账户隔离会阻止该专用普通账户下的程序直接联网。只允许指定路径及账户在主程序 SHA-256 核对成功、严格核验有效时连接专用代理。关闭前请退出有关进程。专用虚拟机可额外启用跨账户阻断，对所有身份默认拒绝其他联网请求。此项会中断系统 DNS 和远程管理，仅应在能本地恢复的隔离客机使用。独立的宿主 Hyper-V 网络模块未确认真实来宾流量。

The optional dedicated VM setting blocks other connections across accounts in the guest, including shared DNS and remote management. Use it only in an isolated guest with local console recovery. Host Hyper-V enforcement remains unverified.

普通应用保护无需填写业务回显地址。启用可选的严格出口保护后，需要主观测站和业务域名下的 HTTPS 来源 IP 回显。两站须不同域名，连续两轮返回相同的预期 IP 才临时放行。旧配置须补填业务地址，否则保持隔离。核验只覆盖这两条请求，无法保证其他目标或两次核验之间的出口。整机保护不增加公网轮询。

停用时会取消尚未完成的核验连接。安装器在停服超时后保留恢复旧服务的责任，回退前检查服务归属和保护状态。此版还优化了全局模式的 TCP 下载和严格模式空闲时的资源使用。

[Windows 11 x64 安装器](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/@TAG@/@SETUP@) · 发布后可下载。v1.9.0 的公网双栈及重启待命结果仅适用于原测试包。

### @TAG@ · Dedicated account isolation

Internal engineering build. Optional account isolation blocks direct connections under the dedicated standard account. Only the selected path and account can reach the protected proxy while the image digest and strict checks hold. Exit related programs before disabling protection. The separate virtual networking module has no live guest traffic results.

Basic app protection needs no business URL. Optional strict protection requires a primary observer and an HTTPS IP echo on the business domain. Both hosts must be distinct and report the same expected IP twice in succession. Existing policies stay blocked until you supply the business URL. The checks only cover those requests. Other traffic may take a different route, and exits can change between checks. Whole-PC protection adds no public polling.

Disabling protection cancels pending verification connections. If a service stop times out during an upgrade, Setup retains the restart request and checks service ownership and protection before recovery. This version also optimizes Global TCP downloads and idle resource use in strict mode.

[Windows 11 x64 installer](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/@TAG@/@SETUP@) · Available upon publication. The public dual-stack and reboot standby results for v1.9.0 apply only to that build.

**签名说明 · Signing**　Windows 安装器尚无 Authenticode 签名。程序更新使用项目签名清单。The installer lacks Authenticode signing. The project signs the update manifest. [签名政策 · Signing policy](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/blob/main/SIGNING.md)

<details>
<summary>高级说明 · Checksums and source archives</summary>

[SHA256SUMS.txt](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/@TAG@/SHA256SUMS.txt) · [Project source](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/@TAG@/@SOURCE@) · [Mihomo corresponding source](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/@TAG@/@CORE_SOURCE@) · [Core catalog](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/@TAG@/core-v1.json)

Installer SHA-256

`@SHA256@`

</details>
