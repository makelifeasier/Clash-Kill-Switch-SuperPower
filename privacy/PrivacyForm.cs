using System;
using System.Drawing;
using System.Security.Principal;
using System.Windows.Forms;

namespace ClashPrivacy
{
    internal sealed class PrivacyForm : Form
    {
        private readonly bool zh;
        private readonly PrivacyStore store;
        private readonly Label status, ipv6Status, hint, diagnostic;
        private readonly ComboBox browsers, levels, ipv6;
        private readonly Button apply, test;
        private readonly CheckBox quic, doh, prefetch, review;
        private readonly TabControl tabs;
        private readonly Timer timer = new Timer { Interval = 400 };
        private PrivacyProbe probe;
        private static readonly Color Accent = Color.FromArgb(0, 103, 192);
        private string T(string cn, string en) { return zh ? cn : en; }
        private Browser Selected { get { return Browser.All[browsers.SelectedIndex]; } }

        [STAThread]
        private static void Main(string[] args)
        {
            if (args.Length == 1 && args[0] == "--audit")
            {
                try
                {
                    using (PrivacyStore.Lock())
                        Environment.ExitCode = new PrivacyStore(new Machine(), false).Audit();
                }
                catch (InvalidOperationException) { Environment.ExitCode = 256; } // settings window open
                catch { Environment.ExitCode = 257; }
                return;
            }
            bool zh = Array.IndexOf(args, "--zh") >= 0;
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            try
            {
                using (WindowsIdentity user = WindowsIdentity.GetCurrent())
                    if (!new WindowsPrincipal(user).IsInRole(WindowsBuiltInRole.Administrator))
                        throw new InvalidOperationException(zh ? "请在托盘的防护选项中打开。" : "Open from the elevated tray's Options tab.");
                using (PrivacyStore.Lock())
                using (var form = new PrivacyForm(new Machine(), zh, Array.IndexOf(args, "--ipv6") >= 0))
                    Application.Run(form);
            }
            catch (Exception e) { MessageBox.Show(e.Message, "Clash Kill Switch", MessageBoxButtons.OK, MessageBoxIcon.Warning); }
        }

        internal PrivacyForm(Machine m, bool chinese, bool showIPv6)
        {
            zh = chinese;
            store = new PrivacyStore(m, zh);
            Text = T("防护选项 · 隐私保护", "Options · Privacy") + " — Clash Kill Switch";
            FormBorderStyle = FormBorderStyle.FixedDialog;
            StartPosition = FormStartPosition.CenterScreen;
            MaximizeBox = false;
            AutoScaleMode = AutoScaleMode.Dpi;
            AutoScaleDimensions = new SizeF(96, 96);
            Font = new Font(T("Microsoft YaHei UI", "Segoe UI"), 9f);
            ClientSize = new Size(546, 568);
            BackColor = SystemColors.Control;
            tabs = new TabControl();
            tabs.SetBounds(14, 14, 518, 498);
            var web = new TabPage(T("浏览器隐私保护", "Browser privacy")) { BackColor = SystemColors.Window };
            var net = new TabPage(T("IPv6 防护策略", "IPv6 protection")) { BackColor = SystemColors.Window };
            tabs.TabPages.AddRange(new[] { web, net });
            Controls.Add(tabs);

            TextAt(web, T("浏览器", "Browser"), 18, 15, 206, 20);
            TextAt(web, T("WebRTC 保护", "WebRTC protection"), 256, 15, 232, 20);
            browsers = SelectAt(web, 18, 38, 218, Array.ConvertAll(Browser.All, b => b.Name));
            levels = SelectAt(web, 256, 38, 236, new[] { T("关闭", "Off"), T("标准保护", "Standard"), T("严格保护", "Strict") });
            status = TextAt(web, "", 18, 78, 474, 44);
            hint = TextAt(web, "", 18, 123, 474, 66);
            quic = CheckAt(web, T("禁用 QUIC / HTTP/3", "Disable QUIC / HTTP/3"), 18, 184, 225);
            doh = CheckAt(web, T("禁用浏览器安全 DNS (DoH)", "Disable browser DoH"), 256, 184, 239);
            prefetch = CheckAt(web, T("禁用 DNS 预读取", "Disable DNS prefetch"), 18, 212, 225);
            review = CheckAt(web, T("托盘自动复查版本和策略", "Review on update in tray"), 256, 212, 239);
            TextAt(web, T("关闭 DoH 后可能使用系统 DNS。关闭预读取也可能减少预连接。自动复查只提醒，不会替你更改策略。",
                "Disabling DoH may use system DNS. Prefetch limits may reduce preconnections. Automatic checks only notify you."), 18, 246, 474, 53);
            apply = ButtonAt(web, T("应用到此浏览器", "Apply to browser"), 18, 304, 166, ApplyBrowser, true);
            ButtonAt(web, T("刷新状态", "Refresh"), 197, 304, 116, ReadAll);
            test = ButtonAt(web, T("复制本地检测链接", "Copy local test URL"), 326, 304, 166, TestBrowser);
            diagnostic = TextAt(web, "", 18, 351, 474, 64);
            TextAt(web, T("仅支持 Program Files 标准安装。Claude 专用 Firefox 单独管理。",
                "Standard Program Files installs only. Dedicated Claude Firefox is excluded."), 18, 421, 474, 44);

            TextAt(net, T("IPv6 出站策略", "IPv6 outbound policy"), 18, 19, 474, 23);
            ipv6 = SelectAt(net, 18, 46, 474, new[] { T("保持现有防护（默认）", "Keep existing protection (default)"),
                T("全局和规则保护均阻止公网 IPv6 直连", "Block direct IPv6 in Global and Rule"),
                T("关闭 Windows 外部 IPv6（高级，需重启）", "Disable external Windows IPv6 (advanced, reboot)") });
            ipv6Status = TextAt(net, "", 18, 89, 474, 45);
            TextAt(net, T("默认档保留全局保护的 IPv6 限制。加强档也拦截规则模式下核心的 IPv6 直连，保留 TUN 和回环，可能导致仅支持 IPv6 的线路不可用。",
                "Default retains Global IPv6 restrictions. The second option also blocks direct IPv6 from the Rule core. TUN and loopback remain usable. IPv6-only routes may fail."), 18, 141, 474, 70);
            TextAt(net, T("系统档同时采用加强档，并在重启后限制整台电脑的 IPv6。即使关闭托盘也会保持，可能影响 Windows 组件、VPN 和远程连接。微软不建议常规禁用。切回其他档会尝试恢复原设置。",
                "Windows mode adds the second option's protection and changes the whole PC after reboot, even with the tray closed. Windows features, VPNs and remote access may break. Microsoft advises against disabling IPv6. Changing back restores the previous value when safe."), 18, 212, 474, 92);
            TextAt(net, T("网络保护档不会写入 Windows IPv6 配置。系统档会备份原值。如果其他程序在此期间更改了系统值，恢复时保留它的改动。",
                "Only Windows mode changes the system IPv6 setting. Its original value is saved. Restore keeps later external changes."), 18, 318, 474, 75);
            ButtonAt(net, T("应用 IPv6 策略", "Apply IPv6 policy"), 18, 411, 172, ApplyIPv6, true);
            ButtonAt(net, T("刷新状态", "Refresh"), 204, 411, 124, ReadAll);
            ButtonAt(this, T("恢复全部隐私设置", "Restore all privacy settings"), 14, 523, 220, Restore);
            var close = ButtonAt(this, T("关闭", "Close"), 422, 523, 110, Close);
            CancelButton = close;
            browsers.SelectedIndexChanged += delegate { Run(ReadBrowser); };
            levels.SelectedIndexChanged += delegate { DescribeLevel(); };
            timer.Tick += delegate { UpdateProbe(); };
            tabs.SelectedIndex = showIPv6 ? 1 : 0;
            Run(ReadAll);
        }

        private static CheckBox CheckAt(Control parent, string title, int x, int y, int w)
        {
            var box = new CheckBox { Text = title, UseMnemonic = false };
            box.SetBounds(x, y, w, 26);
            parent.Controls.Add(box);
            return box;
        }
        private static Label TextAt(Control parent, string title, int x, int y, int w, int h)
        {
            var label = new Label { Text = title, UseMnemonic = false };
            label.SetBounds(x, y, w, h);
            parent.Controls.Add(label);
            return label;
        }
        private static ComboBox SelectAt(Control parent, int x, int y, int w, string[] labels)
        {
            var box = new ComboBox { DropDownStyle = ComboBoxStyle.DropDownList };
            box.Items.AddRange(labels);
            box.SetBounds(x, y, w, 26);
            box.SelectedIndex = 0;
            parent.Controls.Add(box);
            return box;
        }
        private Button ButtonAt(Control parent, string title, int x, int y, int w, Action action, bool primary = false)
        {
            var b = new Button { Text = title };
            b.SetBounds(x, y, w, 32);
            if (primary && !SystemInformation.HighContrast)
            {
                b.FlatStyle = FlatStyle.Flat;
                b.FlatAppearance.BorderSize = 0;
                b.BackColor = Accent;
                b.ForeColor = Color.White;
                b.EnabledChanged += delegate { b.BackColor = b.Enabled ? Accent : SystemColors.Control; };
            }
            b.Click += delegate { Run(action); };
            parent.Controls.Add(b);
            return b;
        }

        private void Run(Action action)
        {
            try { action(); }
            catch (Exception e)
            {
                status.Text = ipv6Status.Text = T("状态未确认，请刷新。", "Not verified. Refresh to recheck.");
                MessageBox.Show(this, e.Message, Text, MessageBoxButtons.OK, MessageBoxIcon.Warning);
            }
        }
        private bool Confirm(string prompt)
        {
            return MessageBox.Show(this, prompt, Text, MessageBoxButtons.YesNo, MessageBoxIcon.Warning,
                MessageBoxDefaultButton.Button2) == DialogResult.Yes;
        }

        private void ReadAll()
        {
            ipv6.SelectedIndex = (int)store.IPv6;
            ipv6Status.Text = store.IPv6Info();
            ReadBrowser();
        }
        private void ReadBrowser()
        {
            EndProbe();
            var b = Selected;
            Plan saved = store.Settings(b);
            Level level = saved.Web;
            quic.Checked = saved.Has(Options.NoQuic);
            doh.Checked = saved.Has(Options.NoDoh);
            prefetch.Checked = saved.Has(Options.NoPrefetch);
            review.Checked = !saved.Has(Options.ManualReview);
            levels.SelectedIndex = (int)level;
            var evidence = store.Inspect(b);
            test.Enabled = evidence != Evidence.Missing;
            apply.Enabled = saved.Active || evidence == Evidence.Off || evidence == Evidence.Changed ||
                (evidence == Evidence.Conflict && !b.Firefox);
            status.ForeColor = evidence == Evidence.Changed || evidence == Evidence.Conflict
                ? SystemColors.HotTrack : SystemColors.ControlText;
            switch (evidence)
            {
                case Evidence.Off: status.Text = T("未接管该浏览器。", "Not managed by Clash Kill Switch."); break;
                case Evidence.Missing: status.Text = T("未找到受支持的安装。", "No supported installation found."); break;
                case Evidence.Conflict: status.Text = b.Firefox ?
                    T("已有 Firefox 策略，未覆盖。", "Existing Firefox policies. No override.") :
                    T("已有 WebRTC 策略。可单独应用未被管理的其他选项。", "WebRTC policy exists. Other unmanaged options remain available."); break;
                case Evidence.Changed:
                    status.Text = store.CanRecreateFirefoxPolicy(b) ?
                        T("Firefox 策略文件已缺失。请退出 Firefox，点「应用到此浏览器」恢复，再重开检测。",
                          "Firefox policy missing. Close Firefox, apply again, then reopen and test.") :
                        T("设置发生变化。先关闭 WebRTC 保护并取消三项限制，应用后核对。",
                          "Settings changed. Set WebRTC to Off, clear all three limits and apply.");
                    break;
                case Evidence.Configured: status.Text = T("策略已写入。请重启浏览器并检测实际效果。", "Policy saved. Restart the browser and test its behavior."); break;
                case Evidence.UdpVerified: status.Text = T("策略已写入，已核对 IPv4 / IPv6 的 UDP 拦截规则。请重开浏览器。", "Policy saved. IPv4 and IPv6 UDP filters verified. Restart browser."); break;
            }
            if ((evidence == Evidence.UdpVerified || evidence == Evidence.Configured) && store.NeedsReview(b))
                status.Text = T("版本变更或无法确认。策略已读回，请重开浏览器核对。确认后重新应用。",
                    "Version changed or unknown. Restart and check the browser. Reapply after review.");
            diagnostic.Text = T("在所选浏览器粘贴检测链接，检查本页候选地址和回环 UDP。核对策略请打开 ",
                "Paste the test URL into this browser to check candidates and local UDP. Review policies at ") + b.Inspect;
            DescribeLevel();
        }
        private void DescribeLevel()
        {
            bool strict = levels.SelectedIndex == 2;
            if (levels.SelectedIndex == 0) hint.Text = T("不限制 WebRTC。下方三项可独立设置。取消所有限制并应用可恢复本浏览器。",
                "WebRTC stays unmanaged. The three limits below work independently. Clear them and apply to restore.");
            else if (Selected.Firefox) hint.Text = strict ?
                T("关闭网页 WebRTC 点对点连接。视频会议、通话和文件传输可能不可用。",
                  "Disables WebRTC peer connections. Meetings, calls and file transfers may fail.") :
                T("隐藏本机候选地址，并要求 WebRTC 使用代理。没有合适的代理时通话可能失败。",
                  "Suppresses local candidates and requires a WebRTC proxy. Calls may fail without one.");
            else hint.Text = strict ?
                T("使用标准策略，并持续阻止该安装的全部 UDP（含 QUIC、局域网和回环）。仍可能使用 TCP。可能影响会议和网页加载。",
                  "Adds a persistent block on all UDP for this installation, including QUIC, LAN and loopback. TCP is still possible. Calls and browsing may be affected.") :
                T("限制 WebRTC 未经代理的 UDP 和本机地址暴露。仍可能通过 TCP 通信。浏览器可能显示“由组织管理”。",
                  "Restricts non-proxied WebRTC UDP and local addresses. TCP is still possible. Browser may show Managed by your organization.");
        }

        private void ApplyBrowser()
        {
            var b = Selected;
            Level next = (Level)levels.SelectedIndex;
            Options extra = (quic.Checked ? Options.NoQuic : Options.None) |
                (doh.Checked ? Options.NoDoh : Options.None) | (prefetch.Checked ? Options.NoPrefetch : Options.None) |
                (review.Checked ? Options.None : Options.ManualReview);
            string changes = "";
            if (quic.Checked) changes += "\n• " + quic.Text;
            if (doh.Checked) changes += "\n• " + doh.Text + T("，系统解析可能暴露域名。", ". System DNS may expose domain names.");
            if (prefetch.Checked) changes += "\n• " + prefetch.Text;
            if (new Plan(next, extra).Active)
                changes += "\n• " + (review.Checked ? T("托盘每 5 分钟复查，变更只提醒。", "Tray checks every five minutes. Alerts only.") :
                    T("仅手动复查。", "Manual review only."));
            else changes = T("\n将恢复本工具接管的设置并保留外部改动。", "\nRestore managed changes and preserve external edits.");
            string scope = b.Firefox ? T("该安装的所有用户和配置文件", "All users and profiles of this install") :
                T("该品牌浏览器的所有用户和配置文件，UDP 规则仅限下列程序", "Browser policy for all users/profiles. UDP rules only for this image");
            if (!Confirm(b.Name + " · WebRTC " + levels.Text + "\n" + scope + "\n" + (store.Installed(b) ?? b.Image) + "\n\n" + hint.Text + changes +
                T("\n\n此设置独立于模式保护，退出托盘仍会保留。请完全退出并重开浏览器。继续吗？",
                  "\n\nIndependent of mode protection. Persists after tray exit. Fully restart the browser. Continue?"))) return;
            store.SetBrowser(b, next, extra);
            ReadBrowser();
        }
        private void ApplyIPv6()
        {
            var next = (IPv6Choice)ipv6.SelectedIndex;
            if (!Confirm(ipv6.Text + "\n\n" + (next == IPv6Choice.Windows ?
                T("此高级选项会更改整机网络，可能导致远程断开或 Windows 功能异常。需自行重启才生效。确定禁用 Windows 外部 IPv6 吗？",
                  "System-wide change. Remote access or Windows features may break. Restart Windows manually to apply. Disable external Windows IPv6?") :
                T("可能中断 IPv6 连接。如曾选择系统档，将恢复原系统值并需要重启。继续吗？",
                  "IPv6 connections may drop. Leaving Windows mode restores its prior value and needs a restart. Continue?")))) return;
            store.SetIPv6(next);
            ReadAll();
        }
        private void Restore()
        {
            if (!Confirm(T("恢复本工具设置的所有浏览器策略、UDP 限制和 IPv6 选项？将保留外部改动。请重启浏览器，系统级改动需要重启 Windows。",
                "Restore browser policies, UDP filters and IPv6 settings managed here? External changes are preserved. Restart browsers and reboot after system changes."))) return;
            store.RestoreAll();
            ReadAll();
        }

        private void TestBrowser()
        {
            EndProbe();
            probe = new PrivacyProbe(Selected, zh);
            Clipboard.SetText(probe.Url);
            diagnostic.Text = T("本地链接已复制。两分钟内粘贴到 ", "Copied. Within two minutes paste into ") + Selected.Name +
                T(" 地址栏。请保持此窗口开启。只测试本机，不验证公网出口。", ". Keep this window open. Local test only, no public exit verification.");
            timer.Start();
        }
        private void UpdateProbe()
        {
            if (probe == null) return;
            switch (probe.Result)
            {
                case "disabled": diagnostic.Text = T("实测本页未提供点对点连接接口。", "Peer connection API unavailable on this page."); break;
                case "literal": diagnostic.Text = T("注意，网页仍可读取候选 IP 地址。请检查策略和扩展。", "Warning. A candidate IP is visible. Check effective policy and extensions."); break;
                case "udp": diagnostic.Text = T("本机收到 WebRTC UDP 请求，请检查例外。", "Local WebRTC UDP observed. Check for exceptions."); break;
                case "wrong": diagnostic.Text = T("请在所选浏览器中重新检测。", "Retry in the selected browser."); break;
                case "failed": diagnostic.Text = T("检测未完成，请检查浏览器。", "Probe failed. Check the browser."); break;
                case "masked": diagnostic.Text = T("仅发现掩码候选地址。UDP 限制尚未确认。", "Only masked addresses observed. UDP limit unconfirmed."); break;
                case "empty": diagnostic.Text = T("本次未收到候选地址，结果不确定。请核对 ", "No candidates. Inconclusive. Review ") + Selected.Inspect; break;
                case "available": diagnostic.Text = T("本页仍能发起点对点连接，未确认策略。", "Peer connection API available. Policy not confirmed."); break;
                default:
                    if (!probe.Expired) return;
                    diagnostic.Text = T("本地检测超时，结果未确认。", "Local check timed out. Unconfirmed."); break;
            }
            if (probe.Expired) timer.Stop();
        }
        private void EndProbe()
        {
            timer.Stop();
            if (probe != null) probe.Dispose();
            probe = null;
        }
        protected override void Dispose(bool disposing)
        {
            if (disposing) { EndProbe(); timer.Dispose(); }
            base.Dispose(disposing);
        }
    }
}
