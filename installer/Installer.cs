using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Principal;
using System.ServiceProcess;
using System.Threading.Tasks;
using System.Windows.Forms;
using System.Web.Script.Serialization;
using Microsoft.Win32;

[assembly: AssemblyVersion("1.10.0.0")]
[assembly: AssemblyFileVersion("1.10.0.0")]
[assembly: AssemblyInformationalVersion("1.10.0")]

namespace MihomoKillSwitchSetup
{
    internal static class NativeDwm
    {
        [DllImport("dwmapi.dll")]
        internal static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);
    }

    internal static class L10n
    {
        internal static readonly bool IsZh = CultureInfo.CurrentUICulture.Name.StartsWith("zh", StringComparison.OrdinalIgnoreCase);

        internal const string AppTitle = "Clash Kill Switch";
        internal const string LegacyTitle = "Mihomo Kill Switch";
        internal static string SetupTitle { get { return AppTitle + (IsZh ? " 安装向导" : " Setup"); } }
        internal static string Subtitle { get { return IsZh ? "Windows WFP 内核级防直连保护 · v1.10.0" : "Windows WFP Kernel-Level Leak Protection · v1.10.0"; } }
        internal static string Desc { get { return IsZh ? "为 Clash Verge Rev 提供整机断流、规则切换保护和指定应用的出口 IP 核验。" : "Protect your PC during Clash Verge Rev mode changes and verify the exit IP for selected apps."; } }
        internal static string PathLabel { get { return IsZh ? "安装位置（受保护目录）" : "Install Location (Protected Directory)"; } }
        internal static string Browse { get { return IsZh ? "浏览..." : "Browse..."; } }
        internal static string OptionsLabel { get { return IsZh ? "安装选项" : "Options"; } }
        internal static string ChkDesktop { get { return IsZh ? "创建桌面快捷方式（管理员启动）" : "Create Desktop shortcut (runs as Admin)"; } }
        internal static string ChkStartMenu { get { return IsZh ? "创建开始菜单快捷方式（含常驻保护应急解除）" : "Create Start Menu shortcuts, including emergency recovery"; } }
        internal static string ChkLaunch { get { return IsZh ? "安装完成后立即启动托盘" : "Launch tray after setup"; } }
        internal static string BtnInstall { get { return IsZh ? "立即安装" : "Install"; } }
        internal static string BtnCancel { get { return IsZh ? "取消" : "Cancel"; } }
        internal static string BtnClose { get { return IsZh ? "完成" : "Finish"; } }
        internal static string Installing { get { return IsZh ? "正在部署并检查托盘，首次系统安全检查可能需要几秒钟…" : "Staging files and checking the tray. Initial security checks may take a few seconds…"; } }
        internal static string InstallOk { get { return IsZh ? "安装已完成！" : "Installation complete!"; } }
        internal static string InstallSubOk { get { return IsZh ? "已登记到 Windows「已安装的应用」。如需保护，请打开托盘手动开启并确认状态。" : "Registered in Windows Installed Apps. If needed, open the tray, turn on protection and verify the status."; } }
        internal static string ErrTitle { get { return IsZh ? "安装出错" : "Setup Error"; } }
        internal static string UninstallTitle { get { return (IsZh ? "卸载 " : "Uninstall ") + AppTitle; } }
        internal static string RecoveryTitle { get { return IsZh ? "解除常驻严格保护" : "Release Resident Strict Protection"; } }
        internal static string UninstallAsk { get { return IsZh ? "确定要卸载 Clash Kill Switch 吗？\n仅清理本安装归属的文件、快捷方式和计划任务，保留第三方文件。" : "Uninstall Clash Kill Switch?\nOnly files, shortcuts, and tasks owned by this install will be removed."; } }
        internal static string UninstallNoReceipt { get { return IsZh ? "未找到有效的安装登记收据（HKLM 卸载项或 install-manifest.txt），已拒绝卸载以防止误删文件。" : "No valid installation receipt (HKLM entry or install-manifest.txt) found. Uninstall aborted safely."; } }
        internal static string UninstallDone { get { return IsZh ? "Clash Kill Switch 已卸载。" : "Clash Kill Switch has been uninstalled."; } }
    }

    internal sealed class ProgressRing : Control
    {
        private float angle = 0f;
        public ProgressRing()
        {
            SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw | ControlStyles.UserPaint | ControlStyles.SupportsTransparentBackColor, true);
            BackColor = Color.Transparent;
        }
        public void Step(float delta) { angle = (angle + delta) % 360f; Invalidate(); }
        protected override void OnPaint(PaintEventArgs e)
        {
            e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
            RectangleF r = new RectangleF(2f, 2f, Width - 4f, Height - 4f);
            using (Pen track = new Pen(Color.FromArgb(226, 226, 226), 2.2f)) e.Graphics.DrawEllipse(track, r);
            using (Pen arc = new Pen(Color.FromArgb(0, 103, 192), 2.2f))
            {
                arc.StartCap = LineCap.Round;
                arc.EndCap = LineCap.Round;
                e.Graphics.DrawArc(arc, r, angle, 110f);
            }
        }
    }

    internal sealed class SetupForm : Form
    {
        private static readonly Color WinBg = Color.FromArgb(243, 243, 243);
        private static readonly Color CardBg = Color.White;
        private static readonly Color BorderCol = Color.FromArgb(226, 226, 226);
        private static readonly Color AccentBlue = Color.FromArgb(0, 103, 192);
        private static readonly Color AccentHover = Color.FromArgb(0, 90, 168);
        private static readonly Color TextPrimary = Color.FromArgb(26, 26, 26);
        private static readonly Color TextMuted = Color.FromArgb(95, 95, 95);
        private static readonly Color OkGreen = Color.FromArgb(15, 123, 15);

        private TextBox pathBox;
        private Button browseBtn;
        private CheckBox chkDesktop;
        private CheckBox chkStartMenu;
        private CheckBox chkLaunch;
        private Button installBtn;
        private Button cancelBtn;
        private Button removeBtn;
        private readonly string registeredDir;
        private readonly string registeredVersion;
        private ProgressRing ring;
        private Label statusLbl;
        private SizeF displayScale;
        private bool finished = false;
        private string installedDir = "";

        public SetupForm() : this(Program.ReadInstallation()) { }

        internal SetupForm(Tuple<string, string> registration)
        {
            registeredDir = registration.Item1;
            registeredVersion = registration.Item2;
            SuspendLayout();
            AutoScaleMode = AutoScaleMode.None;
            Text = registeredDir == null ? L10n.SetupTitle :
                L10n.AppTitle + (L10n.IsZh ? " 维护" : " Maintenance");
            ClientSize = new Size(540, 438);
            BackColor = WinBg;
            ForeColor = TextPrimary;
            StartPosition = FormStartPosition.CenterScreen;
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            Font = new Font(L10n.IsZh ? "Microsoft YaHei UI" : "Segoe UI", 10f);
            Icon = LoadEmbeddedIcon() ?? SystemIcons.Shield;

            HandleCreated += (s, e) =>
            {
                try { int pref = 2; NativeDwm.DwmSetWindowAttribute(Handle, 33, ref pref, 4); } catch { }
            };

            BuildUi();
            using (Graphics g = Graphics.FromHwnd(IntPtr.Zero))
                displayScale = new SizeF(g.DpiX / 96f, g.DpiY / 96f);
            Scale(displayScale);
            ResumeLayout(true);
        }

        private void SetScaledBounds(Control control, int x, int y, int width, int height)
        {
            control.Bounds = Rectangle.Round(new RectangleF(
                x * displayScale.Width, y * displayScale.Height,
                width * displayScale.Width, height * displayScale.Height));
        }

        private static Icon LoadEmbeddedIcon()
        {
            try
            {
                using (Stream st = Assembly.GetExecutingAssembly().GetManifestResourceStream("MihomoGuard.ico"))
                {
                    if (st != null) return new Icon(st);
                }
            }
            catch { }
            return null;
        }

        private static Bitmap CreateShieldBitmap()
        {
            Bitmap bmp = new Bitmap(72, 72);
            using (Graphics g = Graphics.FromImage(bmp))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.Clear(Color.Transparent);
                PointF[] pts = new PointF[]
                {
                    new PointF(36, 6), new PointF(62, 16), new PointF(60, 38),
                    new PointF(36, 65), new PointF(12, 38), new PointF(10, 16)
                };
                using (GraphicsPath gp = new GraphicsPath())
                using (SolidBrush br = new SolidBrush(AccentBlue))
                using (Pen pen = new Pen(Color.White, 5.5f) { StartCap = LineCap.Round, EndCap = LineCap.Round, LineJoin = LineJoin.Round })
                {
                    gp.AddPolygon(pts);
                    g.FillPath(br, gp);
                    g.DrawLines(pen, new PointF[] { new PointF(24, 36), new PointF(33, 45), new PointF(49, 27) });
                }
            }
            return bmp;
        }

        private static void PaintCardBorder(object s, PaintEventArgs e)
        {
            Panel p = (Panel)s;
            using (Pen pen = new Pen(BorderCol, 1f)) e.Graphics.DrawRectangle(pen, 0, 0, p.Width - 1, p.Height - 1);
        }

        private void BuildUi()
        {
            Panel header = new Panel { BackColor = CardBg };
            header.SetBounds(0, 0, 540, 74);
            header.Paint += (s, e) => { using (Pen p = new Pen(BorderCol, 1f)) e.Graphics.DrawLine(p, 0, header.Height - 1, header.Width, header.Height - 1); };
            Controls.Add(header);

            PictureBox pic = new PictureBox { SizeMode = PictureBoxSizeMode.Zoom, Image = CreateShieldBitmap() };
            pic.SetBounds(20, 19, 36, 36);
            header.Controls.Add(pic);

            Label title = new Label { Text = L10n.AppTitle, Font = new Font(Font.FontFamily, 14f, FontStyle.Bold), ForeColor = TextPrimary };
            title.SetBounds(66, 14, 450, 26);
            header.Controls.Add(title);

            Label sub = new Label { Text = L10n.Subtitle, Font = new Font(Font.FontFamily, 10f), ForeColor = TextMuted };
            sub.SetBounds(67, 42, 450, 20);
            header.Controls.Add(sub);

            Label desc = new Label { Text = L10n.Desc, ForeColor = TextMuted };
            desc.SetBounds(22, 84, 496, 42);
            Controls.Add(desc);

            Panel pathCard = new Panel { BackColor = CardBg };
            pathCard.SetBounds(20, 126, 500, 76);
            pathCard.Paint += PaintCardBorder;
            Controls.Add(pathCard);

            Label pathTitle = new Label { Text = L10n.PathLabel, Font = new Font(Font.FontFamily, 9f, FontStyle.Bold) };
            pathTitle.SetBounds(14, 10, 320, 20);
            pathCard.Controls.Add(pathTitle);

            pathBox = new TextBox
            {
                Text = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "Mihomo-Kill-Switch"),
                BorderStyle = BorderStyle.FixedSingle
            };
            pathBox.SetBounds(14, 36, 378, 24);
            pathCard.Controls.Add(pathBox);

            browseBtn = new Button { Text = L10n.Browse, FlatStyle = FlatStyle.Flat, BackColor = CardBg, Cursor = Cursors.Hand };
            browseBtn.FlatAppearance.BorderSize = 1;
            browseBtn.FlatAppearance.BorderColor = Color.FromArgb(209, 209, 209);
            browseBtn.SetBounds(400, 35, 86, 26);
            browseBtn.Click += (s, e) =>
            {
                using (FolderBrowserDialog fbd = new FolderBrowserDialog { SelectedPath = pathBox.Text })
                {
                    if (fbd.ShowDialog(this) == DialogResult.OK)
                    {
                        string sel = fbd.SelectedPath;
                        if (!sel.EndsWith("Mihomo-Kill-Switch", StringComparison.OrdinalIgnoreCase))
                            sel = Path.Combine(sel, "Mihomo-Kill-Switch");
                        pathBox.Text = sel;
                    }
                }
            };
            pathCard.Controls.Add(browseBtn);

            Panel optsCard = new Panel { BackColor = CardBg };
            optsCard.SetBounds(20, 212, 500, 140);
            optsCard.Paint += PaintCardBorder;
            Controls.Add(optsCard);

            Label optsTitle = new Label { Text = L10n.OptionsLabel, Font = new Font(Font.FontFamily, 9f, FontStyle.Bold) };
            optsTitle.SetBounds(14, 10, 200, 20);
            optsCard.Controls.Add(optsTitle);

            chkDesktop = new CheckBox { Text = L10n.ChkDesktop, Checked = true };
            chkDesktop.SetBounds(14, 34, 470, 22);
            optsCard.Controls.Add(chkDesktop);

            chkStartMenu = new CheckBox { Text = L10n.ChkStartMenu, Checked = true };
            chkStartMenu.SetBounds(14, 58, 470, 22);
            optsCard.Controls.Add(chkStartMenu);

            chkLaunch = new CheckBox { Text = L10n.ChkLaunch, Checked = true };
            chkLaunch.SetBounds(14, 82, 470, 22);
            optsCard.Controls.Add(chkLaunch);

            Label separate = new Label {
                Text = L10n.IsZh ? "Claude 专项保护需单独下载，安装后可从托盘进入。"
                                 : "Claude protection is a separate download in the tray.",
                AutoEllipsis = true
            };
            separate.SetBounds(14, 106, 470, 24);
            optsCard.Controls.Add(separate);

            Panel footerDiv = new Panel { BackColor = BorderCol };
            footerDiv.SetBounds(0, 368, 540, 1);
            Controls.Add(footerDiv);

            ring = new ProgressRing { Visible = false };
            ring.SetBounds(20, 392, 16, 16);
            Controls.Add(ring);

            statusLbl = new Label { Text = "", ForeColor = TextMuted, AutoEllipsis = true };
            statusLbl.SetBounds(20, 391, 290, 20);
            Controls.Add(statusLbl);

            installBtn = new Button
            {
                Text = L10n.BtnInstall,
                FlatStyle = FlatStyle.Flat,
                BackColor = AccentBlue,
                ForeColor = Color.White,
                Font = new Font(Font.FontFamily, 9f, FontStyle.Bold),
                Cursor = Cursors.Hand
            };
            installBtn.FlatAppearance.BorderSize = 0;
            installBtn.FlatAppearance.MouseOverBackColor = AccentHover;
            installBtn.SetBounds(326, 384, 96, 34);
            installBtn.Click += OnInstallClick;
            Controls.Add(installBtn);

            cancelBtn = new Button
            {
                Text = L10n.BtnCancel,
                FlatStyle = FlatStyle.Flat,
                BackColor = CardBg,
                ForeColor = TextPrimary,
                Cursor = Cursors.Hand
            };
            cancelBtn.FlatAppearance.BorderSize = 1;
            cancelBtn.FlatAppearance.BorderColor = Color.FromArgb(209, 209, 209);
            cancelBtn.SetBounds(430, 384, 90, 34);
            cancelBtn.Click += (s, e) => Close();
            Controls.Add(cancelBtn);

            if (registeredDir != null)
            {
                pathBox.Text = registeredDir;
                pathBox.ReadOnly = true;
                browseBtn.Enabled = false;
                bool upgrade = Program.IsUpgrade(registeredVersion);
                desc.Text = L10n.IsZh
                    ? "已安装 v" + registeredVersion + "。升级或修复会重新部署程序和服务，保留现有配置。卸载前会检查保护状态和原核心。"
                    : "Installed v" + registeredVersion + ". Upgrade or repair reinstalls the app and service, keeping settings. Removal checks protection and the original core.";
                installBtn.Text = upgrade ? (L10n.IsZh ? "升级" : "Upgrade") : (L10n.IsZh ? "修复安装" : "Repair");
                chkDesktop.Checked = File.Exists(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonDesktopDirectory), L10n.AppTitle + ".lnk"));
                removeBtn = new Button { Text = L10n.IsZh ? "卸载" : "Uninstall",
                    FlatStyle = FlatStyle.Flat, BackColor = CardBg, Cursor = Cursors.Hand };
                removeBtn.FlatAppearance.BorderColor = cancelBtn.FlatAppearance.BorderColor;
                removeBtn.SetBounds(20, 384, 102, 34);
                removeBtn.Click += (sender, args) => {
                    try { if (Program.RunUninstallEntry()) Close(); }
                    catch (Exception ex) { MessageBox.Show(this, ex.Message, L10n.UninstallTitle, MessageBoxButtons.OK, MessageBoxIcon.Error); }
                };
                Controls.Add(removeBtn);
                statusLbl.SetBounds(132, 391, 184, 20);
            }
        }

        private bool applyUpdate;
        private bool installing;

        internal void PrepareAppUpdate()
        {
            applyUpdate = true;
            chkStartMenu.Checked = File.Exists(Path.Combine(Environment.GetFolderPath(
                Environment.SpecialFolder.CommonPrograms), L10n.AppTitle, L10n.AppTitle + ".lnk"));
            chkLaunch.Checked = true;
            chkLaunch.Enabled = false;
            Shown += (sender, args) => OnInstallClick(sender, args);
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            base.OnFormClosing(e);
            if (installing) e.Cancel = true;
        }

        private async void OnInstallClick(object sender, EventArgs e)
        {
            if (installing) return;
            if (finished)
            {
                if (chkLaunch.Checked) LaunchTray(installedDir);
                Close();
                return;
            }

            string targetDir = pathBox.Text.Trim();
            if (string.IsNullOrEmpty(targetDir)) return;

            bool makeDesktop = chkDesktop.Checked;
            bool makeStartMenu = chkStartMenu.Checked;

            if (removeBtn != null) removeBtn.Visible = false;
            installBtn.Enabled = false;
            cancelBtn.Enabled = false;
            browseBtn.Enabled = false;
            pathBox.Enabled = false;
            chkDesktop.Enabled = false;
            chkStartMenu.Enabled = false;
            ring.Visible = true;
            SetScaledBounds(statusLbl, 42, 391, 276, 20);
            statusLbl.ForeColor = TextPrimary;
            statusLbl.Text = L10n.Installing;

            Timer spin = new Timer { Interval = 25 };
            spin.Tick += (ts, te) => ring.Step(12f);
            spin.Start();
            installing = true;

            try
            {
                bool legacy = await Task.Run(() => {
                    Program.CheckProtectionOffBeforeInstall();
                    return Program.RequiresLegacyBrowserNotice(ValidateProtectedTarget(targetDir));
                });
                if (legacy && MessageBox.Show(this, L10n.IsZh
                    ? "升级会移除旧外链组件，保留旧专用 Firefox 和资料。迁移完成前请勿启动该浏览器。是否继续？"
                    : "Upgrade retires the old dispatcher and preserves Firefox and its data. Do not use that browser before migration. Continue?",
                    L10n.SetupTitle, MessageBoxButtons.YesNo, MessageBoxIcon.Warning, MessageBoxDefaultButton.Button2) != DialogResult.Yes)
                    throw new OperationCanceledException(L10n.IsZh ? "已取消" : "Cancelled");
                await Task.Run(() => PerformInstall(targetDir, makeDesktop, makeStartMenu, legacy,
                    applyUpdate ? registeredVersion : null));
                installedDir = targetDir;
                finished = true;
                spin.Stop();
                ring.Visible = false;
                SetScaledBounds(statusLbl, 20, 391, 296, 20);
                statusLbl.ForeColor = OkGreen;
                statusLbl.Text = L10n.InstallOk;
                installBtn.Text = L10n.BtnClose;
                installBtn.Enabled = true;
                cancelBtn.Visible = false;
                SetScaledBounds(installBtn, 420, 384, 100, 34);
                if (applyUpdate)
                {
                    // Installation has committed. A failed tray launch must never retry the install.
                    try
                    {
                        using (Process tray = LaunchTray(installedDir))
                            if (tray == null) throw new IOException("Tray did not start.");
                    }
                    catch (Exception)
                    {
                        MessageBox.Show(this, L10n.IsZh ? "更新已完成，请手动打开托盘并确认保护状态。"
                            : "Update installed. Open the tray and verify protection.", L10n.AppTitle,
                            MessageBoxButtons.OK, MessageBoxIcon.Warning);
                    }
                    BeginInvoke((Action)Close);
                }
                else MessageBox.Show(this, L10n.InstallOk + "\n" + L10n.InstallSubOk, L10n.SetupTitle, MessageBoxButtons.OK, MessageBoxIcon.Information);
            }
            catch (Exception ex)
            {
                spin.Stop();
                ring.Visible = false;
                SetScaledBounds(statusLbl, 20, 391, 296, 20);
                statusLbl.ForeColor = Color.FromArgb(196, 43, 28);
                statusLbl.Text = ex.Message;
                installBtn.Enabled = true;
                cancelBtn.Enabled = true;
                if (removeBtn != null)
                {
                    removeBtn.Visible = true;
                    SetScaledBounds(statusLbl, 132, 391, 184, 20);
                }
                browseBtn.Enabled = registeredDir == null;
                pathBox.Enabled = true;
                chkDesktop.Enabled = true;
                chkStartMenu.Enabled = true;
                // A relaunched tray can cover the rollback message while Setup is waiting for OK.
                if (applyUpdate) TopMost = true;
                if (!(ex is OperationCanceledException)) MessageBox.Show(this, ex.Message, L10n.ErrTitle, MessageBoxButtons.OK, MessageBoxIcon.Error);
                if (applyUpdate) { Environment.ExitCode = 1; BeginInvoke((Action)Close); }
            }
            finally
            {
                installing = false;
                spin.Dispose();
            }
        }

        internal static string ValidateProtectedTarget(string rawTarget)
        {
            string full = Path.GetFullPath(rawTarget).TrimEnd('\\');
            string root = Path.GetPathRoot(full).TrimEnd('\\');
            if (string.Equals(full, root, StringComparison.OrdinalIgnoreCase))
                throw new InvalidOperationException("Refusing to install to a drive root.");

            string pf64 = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles).TrimEnd('\\');
            string pf86 = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86).TrimEnd('\\');
            bool underPf = full.StartsWith(pf64 + "\\", StringComparison.OrdinalIgnoreCase) ||
                           (!string.IsNullOrEmpty(pf86) && full.StartsWith(pf86 + "\\", StringComparison.OrdinalIgnoreCase));
            if (!underPf)
                throw new InvalidOperationException("Install path must be inside Program Files to protect elevated scripts from non-admin modification.");

            string other = Path.Combine(pf64, "ClaudeDesktopProtection") + "\\";
            if ((full + "\\").StartsWith(other, StringComparison.OrdinalIgnoreCase) ||
                other.StartsWith(full + "\\", StringComparison.OrdinalIgnoreCase))
                throw new InvalidOperationException("Choose a dedicated installation folder outside Claude Desktop Protection.");
            DirectoryInfo cur = new DirectoryInfo(full);
            while (cur != null)
            {
                if (cur.Exists && (cur.Attributes & FileAttributes.ReparsePoint) != 0)
                    throw new InvalidOperationException("Refusing reparse point in install path: " + cur.FullName);
                cur = cur.Parent;
            }
            return full;
        }

        internal static void ApplyProtectedAcl(string dirPath)
        {
            DirectorySecurity sec = new DirectorySecurity();
            sec.SetAccessRuleProtection(true, false);
            sec.AddAccessRule(new FileSystemAccessRule(new SecurityIdentifier(WellKnownSidType.LocalSystemSid, null), FileSystemRights.FullControl, InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit, PropagationFlags.None, AccessControlType.Allow));
            sec.AddAccessRule(new FileSystemAccessRule(new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid, null), FileSystemRights.FullControl, InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit, PropagationFlags.None, AccessControlType.Allow));
            sec.AddAccessRule(new FileSystemAccessRule(new SecurityIdentifier(WellKnownSidType.BuiltinUsersSid, null), FileSystemRights.ReadAndExecute, InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit, PropagationFlags.None, AccessControlType.Allow));
            Directory.SetAccessControl(dirPath, sec);
        }

        internal const string UninstallerFileName = "Uninstall.exe";

        internal static void ClearUninstallerReadOnly(string path)
        {
            if (!File.Exists(path)) return;
            FileAttributes attributes = File.GetAttributes(path);
            if ((attributes & FileAttributes.ReparsePoint) != 0)
                throw new InvalidOperationException("Refusing a reparse point for the uninstaller: " + path);
            if ((attributes & FileAttributes.ReadOnly) == 0) return;
            attributes &= ~FileAttributes.ReadOnly;
            File.SetAttributes(path, attributes == 0 ? FileAttributes.Normal : attributes);
        }

        internal static void PerformInstall(string rawTargetDir, bool desktopShortcut, bool startMenuShortcut, bool legacyConsent = false,
            string expectedVersion = null)
        {
            using (ClashPrivacy.PrivacyStore.Lock())
            {
                if (expectedVersion != null)
                    Program.RequireAppUpgrade(Program.ReadInstallation(), rawTargetDir, expectedVersion);
                InstallLocked(rawTargetDir, desktopShortcut, startMenuShortcut, legacyConsent, expectedVersion != null);
            }
        }

        private static void InstallLocked(string rawTargetDir, bool desktopShortcut, bool startMenuShortcut, bool legacyConsent, bool requireTrayReply)
        {
            string targetDir = ValidateProtectedTarget(rawTargetDir);
            Program.CheckInstallTarget(targetDir);
            Program.CheckPendingFiles(targetDir);
            if (!legacyConsent && Program.RequiresLegacyBrowserNotice(targetDir))
                throw new InvalidOperationException("The previous installation changed. Reopen Setup.");
            Program.CheckAppGuardServiceLocation(targetDir);
            string[] legacy = Program.LegacyFiles(targetDir);
            string tag = Guid.NewGuid().ToString("N").Substring(0, 8);
            // Only run the installation check from a fresh directory under Program Files.
            string stagingDir = ValidateProtectedTarget(Path.Combine(Environment.GetFolderPath(
                Environment.SpecialFolder.ProgramFiles), "ClashKill.staging-" + Guid.NewGuid().ToString("N")));
            if (Directory.Exists(stagingDir)) throw new InvalidOperationException("Staging directory already exists.");
            string backupDir = ValidateProtectedTarget(targetDir + ".backup-" + tag);
            if (Directory.Exists(backupDir) || File.Exists(backupDir))
                throw new InvalidOperationException("Backup path already exists.");
            List<string> installedFiles = new List<string>();
            var backedUpFiles = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            var changedFiles = new List<string>();
            var undoPublication = new Stack<Action>();
            bool hadExistingDir = Directory.Exists(targetDir);
            string originalAccess = hadExistingDir ? Directory.GetAccessControl(targetDir, AccessControlSections.Access)
                .GetSecurityDescriptorSddlForm(AccessControlSections.Access) : null;
            bool accessChanged = false;
            bool keepBackup = false;
            bool trayClosed = false;
            bool restartOnRollback = false;
            bool serviceWasOwned = false;
            bool registrationAttempted = false;

            try
            {
                bool preserveResident = Program.ReadResidentForUpgrade();
                Directory.CreateDirectory(stagingDir);
                ApplyProtectedAcl(stagingDir);
                using (Stream zipStream = Assembly.GetExecutingAssembly().GetManifestResourceStream("payload.zip"))
                {
                    if (zipStream == null) throw new InvalidOperationException("Missing embedded payload.");
                    using (ZipArchive archive = new ZipArchive(zipStream, ZipArchiveMode.Read))
                    {
                        foreach (ZipArchiveEntry entry in archive.Entries)
                        {
                            if (string.IsNullOrEmpty(entry.Name)) continue;
                            string dest = Path.GetFullPath(Path.Combine(stagingDir, entry.Name));
                            if (!dest.StartsWith(stagingDir + "\\", StringComparison.OrdinalIgnoreCase))
                                throw new InvalidOperationException("Invalid archive entry path.");
                            entry.ExtractToFile(dest, true);
                            installedFiles.Add(entry.Name);
                        }
                    }
                }
                if (installedFiles.Count == 0) throw new InvalidOperationException("Embedded payload was empty.");
                Program.VerifyManagedCorePayload(stagingDir);
                Program.VerifyStagedTray(stagingDir);
                // The installer can be launched from a read-only ISO. Its installed copy must remain replaceable.
                string stagedUninstaller = Path.Combine(stagingDir, UninstallerFileName);
                File.Copy(Assembly.GetExecutingAssembly().Location, stagedUninstaller, false);
                ClearUninstallerReadOnly(stagedUninstaller);

                if (hadExistingDir)
                {
                    Directory.CreateDirectory(backupDir);
                    foreach (string fp in Directory.GetFiles(targetDir))
                    {
                        string nm = Path.GetFileName(fp);
                        backedUpFiles.Add(nm, Program.BackupInstallFile(fp, Path.Combine(backupDir, nm)));
                    }
                }

                var applications = new Program.ApplicationUpgrade(
                    Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "MihomoKillSwitch", "app-policy.json"),
                    Path.Combine(targetDir, Program.AppGuardExeName), Path.Combine(stagingDir, Program.AppGuardExeName));

                // Resident standby is independent of Global and Rule sessions. Leave both boot and
                // persistent filters in place throughout staging, service replacement and rollback.
                Program.RequireResidentState(preserveResident);

                // Recheck after staging and immediately before any change to the existing tray.
                Program.CheckProtectionOffBeforeInstall();
                Program.CheckAppGuardServiceLocation(targetDir);

                try
                {
                    using (Program.LockCoreForRemoval())
                    {
                        Program.CheckProtectionOffBeforeInstall();
                        applications.Require(false, false);
                        Program.CheckPendingFiles(targetDir);
                        Program.StopRunningTrayForInstallDir(targetDir, requireTrayReply);
                        trayClosed = requireTrayReply;
                        Program.CheckProtectionOffBeforeInstall();
                        Program.RequireResidentState(preserveResident);
                    }
                    // Upgrade: stopping the service leaves persistent application rules in place (fail closed).
                    applications.Require(false, false);
                    serviceWasOwned = Program.AppGuardServiceOwnedBy(targetDir);
                    Program.StopAppGuardService(targetDir, delegate { restartOnRollback = true; });
                    Program.RequireServiceStopped(targetDir, serviceWasOwned);
                    // Session hosts and protected proxies hold image files open; they exit with the tray but asynchronously.
                    Program.StopProductProcesses(targetDir);
                    Program.CheckProtectionOffBeforeInstall();
                    Program.RequireResidentState(preserveResident);
                    applications.Require(true, false);
                    Program.CheckPendingFiles(targetDir);
                    Directory.CreateDirectory(targetDir);
                    accessChanged = true;
                    ApplyProtectedAcl(targetDir);

                    if (legacy.Length != 0) Program.CheckWebLinkRegistrations(targetDir);
                    foreach (string name in legacy)
                    {
                        if (!backedUpFiles.ContainsKey(name)) throw new IOException("Missing legacy backup.");
                        changedFiles.Add(name);
                        File.Delete(Path.Combine(targetDir, name));
                    }
                    foreach (string name in installedFiles)
                    {
                        changedFiles.Add(name);
                        File.Copy(Path.Combine(stagingDir, name), Path.Combine(targetDir, name), true);
                    }

                    string uninstallExe = Path.Combine(targetDir, UninstallerFileName);
                    changedFiles.Add(UninstallerFileName);
                    ClearUninstallerReadOnly(uninstallExe);
                    File.Copy(stagedUninstaller, uninstallExe, true);
                    installedFiles.Add(UninstallerFileName);
                    installedFiles.Add("install-manifest.txt");

                    string manifestPath = Path.Combine(targetDir, "install-manifest.txt");
                    changedFiles.Add("install-manifest.txt");
                    File.WriteAllLines(manifestPath, installedFiles.ToArray());

                    Program.CheckProtectionOffBeforeInstall();
                    Program.RequireResidentState(preserveResident);
                    applications.Require(true, true);
                    Program.VerifyManagedCorePayload(targetDir);
                    Program.CheckPendingFiles(targetDir);
                    Program.RequireServiceStopped(targetDir, serviceWasOwned);
                    if (installedFiles.Contains(Program.AppGuardExeName))
                    {
                        registrationAttempted = true;
                        Program.RegisterAppGuardService(Path.Combine(targetDir, Program.AppGuardExeName));
                    }

                    Program.RequireResidentState(preserveResident);
                    applications.Require(false, true);

                    string trayEntry = Path.Combine(targetDir, "TrayEntry.ps1");
                    string icoPath = Path.Combine(targetDir, "MihomoGuard.ico");
                    string psArgs = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File \"" + trayEntry + "\"";

                    if (desktopShortcut)
                    {
                        string lnk = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonDesktopDirectory), L10n.AppTitle + ".lnk");
                        SaveShortcutForRollback(lnk, undoPublication);
                        CreateShortcut(lnk, Program.SystemPsExe, psArgs, targetDir, icoPath, true);
                    }

                    if (startMenuShortcut)
                    {
                        string smDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonPrograms), L10n.AppTitle);
                        if (!Directory.Exists(smDir))
                            undoPublication.Push(() => RemoveEmptyDirectory(smDir));
                        Directory.CreateDirectory(smDir);
                        string startLink = Path.Combine(smDir, L10n.AppTitle + ".lnk");
                        string uninstallLink = Path.Combine(smDir, L10n.UninstallTitle + ".lnk");
                        SaveShortcutForRollback(startLink, undoPublication);
                        CreateShortcut(startLink, Program.SystemPsExe, psArgs, targetDir, icoPath, true);
                        SaveShortcutForRollback(uninstallLink, undoPublication);
                        CreateShortcut(uninstallLink, uninstallExe, "--uninstall", targetDir, icoPath, true);
                        string maintenanceLink = Path.Combine(smDir, "Clash Kill Switch Maintenance.lnk");
                    SaveShortcutForRollback(maintenanceLink, undoPublication);
                    CreateShortcut(maintenanceLink, uninstallExe, "--maintenance", targetDir, icoPath, true);
                    string recoveryLink = Path.Combine(smDir, L10n.RecoveryTitle + ".lnk");
                        SaveShortcutForRollback(recoveryLink, undoPublication);
                        CreateShortcut(recoveryLink, uninstallExe, Program.ResidentRecoveryArg, targetDir, icoPath, true);
                    }

                    SaveReceiptForRollback(undoPublication);
                    using (RegistryKey key = Registry.LocalMachine.CreateSubKey(Program.UninstallRegPath))
                    {
                        key.SetValue("DisplayName", L10n.AppTitle);
                        key.SetValue("DisplayVersion", "1.10.0");
                        key.SetValue("Publisher", L10n.AppTitle);
                        key.SetValue("InstallLocation", targetDir);
                        key.SetValue("DisplayIcon", icoPath);
                        key.SetValue("UninstallString", "\"" + uninstallExe + "\" --uninstall");
                        key.SetValue("ModifyPath", "\"" + uninstallExe + "\" --maintenance");
                    key.SetValue("NoModify", 0, RegistryValueKind.DWord);
                        key.SetValue("NoRepair", 1, RegistryValueKind.DWord);
                        if (installedFiles.Contains(Program.AppGuardExeName)) key.SetValue("AppGuardService", Program.AppGuardServiceName);
                    }
                    Program.RequireResidentState(preserveResident);
                    applications.Require(false, true);
                    Program.VerifyManagedCorePayload(targetDir);
                    Program.CheckPendingFiles(targetDir);
                }
                catch (Exception installEx)
                {
                    var rollbackFailures = new List<string>();
                    // The failed candidate may have started. Stop it before restoring the old executable.
                    if (serviceWasOwned && registrationAttempted)
                    {
                        try
                        {
                            Program.StopAppGuardService(targetDir);
                            Program.RequireServiceStopped(targetDir, true);
                        }
                        catch (Exception ex) { rollbackFailures.Add(ex.Message); }
                    }
                    else if (registrationAttempted)
                    {
                        try
                        {
                            string failure = Program.RemoveAppGuardService(targetDir);
                            if (failure != null) rollbackFailures.Add(failure);
                        }
                        catch (Exception ex) { rollbackFailures.Add(ex.Message); }
                    }
                    if (rollbackFailures.Count == 0)
                    {
                        foreach (string nm in changedFiles)
                        {
                            try
                            {
                                string path = Path.Combine(targetDir, nm);
                                if (nm.Equals(UninstallerFileName, StringComparison.OrdinalIgnoreCase))
                                    ClearUninstallerReadOnly(path);
                                string originalHash;
                                if (backedUpFiles.TryGetValue(nm, out originalHash))
                                    Program.RestoreInstallFile(Path.Combine(backupDir, nm), path, originalHash);
                                else File.Delete(path);
                            }
                            catch (Exception ex) { rollbackFailures.Add(nm + ": " + ex.Message); }
                        }
                        try
                        {
                            if (accessChanged && originalAccess != null)
                            {
                                var restoredAccess = new DirectorySecurity();
                                restoredAccess.SetSecurityDescriptorSddlForm(originalAccess, AccessControlSections.Access);
                                Directory.SetAccessControl(targetDir, restoredAccess);
                            }
                            if (!hadExistingDir) RemoveEmptyDirectory(targetDir);
                        }
                        catch (Exception ex) { rollbackFailures.Add(ex.Message); }
                        foreach (Action undo in undoPublication)
                        {
                            try { undo(); }
                            catch (Exception ex) { rollbackFailures.Add(ex.Message); }
                        }
                    }
                    if (rollbackFailures.Count == 0)
                    {
                        try
                        {
                            // A timed-out stop may still be completing. Resolve it before
                            // checking the restored rules, without sending a second stop.
                            if (restartOnRollback) Program.RequireServiceStopped(targetDir, true, waitForPending: true);
                            Program.ResumeAfterRollback(applications, preserveResident, restartOnRollback,
                                delegate
                                {
                                    Program.CheckPendingFiles(targetDir);
                                    Program.CheckProtectionOffBeforeInstall();
                                }, delegate
                                {
                                    Program.RequireServiceStopped(targetDir, true);
                                    Program.StartAppGuardService();
                                });
                        }
                        catch (Exception ex) { rollbackFailures.Add(ex.Message); }
                    }
                    if (trayClosed && rollbackFailures.Count == 0)
                    {
                        try
                        {
                            Program.VerifyStagedTray(targetDir);
                            using (Process restored = LaunchTray(targetDir))
                                if (restored == null) throw new IOException("Could not reopen the previous tray.");
                        }
                        catch (Exception ex) { rollbackFailures.Add(ex.Message); }
                        if (rollbackFailures.Count == 0)
                            throw new InvalidOperationException((L10n.IsZh
                                ? "更新失败，已恢复原版本并重新启动托盘。请关闭占用文件的程序后再次检查更新。"
                                : "Update failed. The previous version was restored and its tray restarted. Close any app using the files and check again.") +
                                Environment.NewLine + installEx.Message, installEx);
                    }
                    if (rollbackFailures.Count > 0)
                    {
                        keepBackup = true;
                        string backup = Directory.Exists(backupDir) ? " Backup preserved at: " + backupDir + "." : "";
                        throw new InvalidOperationException(installEx.Message + " (Rollback incomplete." + backup + " " +
                            string.Join(" ", rollbackFailures.ToArray()) + ")", installEx);
                    }
                    throw;
                }
            }
            finally
            {
                try { if (Directory.Exists(stagingDir)) Directory.Delete(stagingDir, true); } catch { }
                if (!keepBackup)
                {
                    try
                    {
                        ClearUninstallerReadOnly(Path.Combine(backupDir, UninstallerFileName));
                        if (Directory.Exists(backupDir)) Directory.Delete(backupDir, true);
                    }
                    catch { }
                }
            }
        }

        private static void RemoveEmptyDirectory(string path)
        {
            if (Directory.Exists(path) && Directory.GetFileSystemEntries(path).Length == 0)
                Directory.Delete(path);
        }

        private static void SaveShortcutForRollback(string path, Stack<Action> undo)
        {
            byte[] previous = File.Exists(path) ? File.ReadAllBytes(path) : null;
            undo.Push(() => { if (previous == null) File.Delete(path); else File.WriteAllBytes(path, previous); });
        }

        private static void SaveReceiptForRollback(Stack<Action> undo)
        {
            using (RegistryKey previous = Registry.LocalMachine.OpenSubKey(Program.UninstallRegPath))
            {
                if (previous == null)
                {
                    undo.Push(() => Registry.LocalMachine.DeleteSubKey(Program.UninstallRegPath, false));
                    return;
                }
                foreach (string name in new[] { "DisplayName", "DisplayVersion", "Publisher", "InstallLocation", "DisplayIcon",
                    "UninstallString", "ModifyPath", "NoModify", "NoRepair", "AppGuardService" })
                {
                    object value = previous.GetValue(name, null, RegistryValueOptions.DoNotExpandEnvironmentNames);
                    RegistryValueKind kind = value == null ? RegistryValueKind.Unknown : previous.GetValueKind(name);
                    undo.Push(() => {
                        using (RegistryKey receipt = Registry.LocalMachine.OpenSubKey(Program.UninstallRegPath, true))
                        {
                            if (value == null) receipt.DeleteValue(name, false);
                            else receipt.SetValue(name, value, kind);
                        }
                    });
                }
            }
        }

        private static void CreateShortcut(string lnkPath, string target, string args, string workDir, string iconPath, bool runAsAdmin)
        {
            Type shellType = Type.GetTypeFromProgID("WScript.Shell");
            object shell = Activator.CreateInstance(shellType);
            try
            {
                object sc = shellType.InvokeMember("CreateShortcut", BindingFlags.InvokeMethod, null, shell, new object[] { lnkPath });
                Type scType = sc.GetType();
                scType.InvokeMember("TargetPath", BindingFlags.SetProperty, null, sc, new object[] { target });
                scType.InvokeMember("Arguments", BindingFlags.SetProperty, null, sc, new object[] { args });
                scType.InvokeMember("WorkingDirectory", BindingFlags.SetProperty, null, sc, new object[] { workDir });
                if (File.Exists(iconPath))
                    scType.InvokeMember("IconLocation", BindingFlags.SetProperty, null, sc, new object[] { iconPath });
                scType.InvokeMember("Save", BindingFlags.InvokeMethod, null, sc, null);
                Marshal.FinalReleaseComObject(sc);
            }
            finally
            {
                Marshal.FinalReleaseComObject(shell);
            }

            if (runAsAdmin && File.Exists(lnkPath))
            {
                byte[] bytes = File.ReadAllBytes(lnkPath);
                if (bytes.Length > 21)
                {
                    bytes[21] = (byte)(bytes[21] | 0x20);
                    File.WriteAllBytes(lnkPath, bytes);
                }
            }
        }

        internal static Process LaunchTray(string targetDir)
        {
            string trayEntry = Path.Combine(targetDir, "TrayEntry.ps1");
            if (!File.Exists(trayEntry)) return null;
            return Process.Start(new ProcessStartInfo
            {
                FileName = Program.SystemPsExe,
                Arguments = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File \"" + trayEntry + "\"",
                WorkingDirectory = targetDir,
                WindowStyle = ProcessWindowStyle.Hidden,
                CreateNoWindow = true,
                UseShellExecute = false
            });
        }
    }

    internal static partial class Program
    {
        internal const string ResidentRecoveryArg = "--emergency-release-resident";
        internal const string UninstallRegPath = @"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\MihomoKillSwitch";
        internal static string SystemPsExe { get { return Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe"); } }

        [DllImport("fwpuclnt.dll")] private static extern uint FwpmEngineOpen0(string s, uint auth, IntPtr id, IntPtr sess, out IntPtr engine);
        [DllImport("fwpuclnt.dll")] private static extern uint FwpmEngineClose0(IntPtr engine);
        [DllImport("fwpuclnt.dll")] private static extern uint FwpmSubLayerGetByKey0(IntPtr engine, ref Guid key, out IntPtr sublayer);
        [DllImport("fwpuclnt.dll")] private static extern uint FwpmSubLayerDeleteByKey0(IntPtr engine, ref Guid key);
        [DllImport("fwpuclnt.dll")] private static extern void FwpmFreeMemory0(ref IntPtr mem);

        [STAThread]
        private static void Main(string[] args)
        {
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);

            if (args.Length == 1 && args[0] == ResidentRecoveryArg)
            {
                Environment.ExitCode = RunResidentRecovery();
                return;
            }

            // Explicit unattended operations are restricted to the default protected target.
            if (args.Length == 2 && args[1] == "--quiet" && (args[0] == "--install" || args[0] == "--uninstall"))
            {
                Environment.ExitCode = 1;
                try
                {
                    string dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "Mihomo-Kill-Switch");
                    using (RegistryKey key = Registry.LocalMachine.OpenSubKey(UninstallRegPath))
                    {
                        if (key != null && !String.Equals(key.GetValue("InstallLocation") as string, dir, StringComparison.OrdinalIgnoreCase)) return;
                        if (args[0] == "--uninstall" && key == null) return;
                    }
                    if (args[0] == "--install")
                    {
                        if (RequiresLegacyBrowserNotice(dir)) return; // explicitly confirm retirement of legacy components
                        CheckProtectionOffBeforeInstall();
                        SetupForm.PerformInstall(dir, false, false);
                    }
                    else
                    {
                        if (Assembly.GetExecutingAssembly().Location.StartsWith(dir + "\\", StringComparison.OrdinalIgnoreCase)) return;
                        PerformUninstall(dir, true);
                    }
                    Environment.ExitCode = 0;
                }
                catch (Exception ex) { Console.Error.WriteLine(ex.Message); }
                return;
            }
            try
            {
                if (args.Length == 2 && args[0] == "--uninstall-worker")
                {
                    if (!IsMaintenanceWorker()) throw new InvalidOperationException("Invalid uninstall worker.");
                    PerformUninstall(args[1]);
                    return;
                }
                if (args.Length == 1 && args[0] == "--apply-update")
                {
                    if (!IsMaintenanceWorker()) throw new InvalidOperationException("Invalid update worker.");
                    var prior = ReadInstallation();
                    RequireAppUpgrade(prior, prior.Item1, prior.Item2);
                    using (var form = new SetupForm(prior))
                    {
                        form.PrepareAppUpdate();
                        Application.Run(form);
                    }
                    return;
                }
                bool maintenance = args.Length == 1 && args[0] == "--maintenance";
                bool remove = args.Length == 1 && args[0] == "--uninstall";
                if (args.Length > 0 && !maintenance && !remove) { Environment.ExitCode = 2; return; }
                var installed = ReadInstallation();
                bool localCopy = IsInstalledCopy(Assembly.GetExecutingAssembly().Location, installed.Item1);
                if (remove || (args.Length == 0 && localCopy))
                {
                    if (!RunUninstallEntry()) Environment.ExitCode = 1;
                    return;
                }
                if (maintenance && installed.Item1 == null) throw new InvalidOperationException(L10n.UninstallNoReceipt);
                if (localCopy) { StartMaintenanceWorker("--maintenance"); return; }
                Application.Run(new SetupForm(installed));
            }
            catch (Exception ex)
            {
                Environment.ExitCode = 1;
                MessageBox.Show(ex.Message, L10n.AppTitle, MessageBoxButtons.OK, MessageBoxIcon.Error);
            }
            finally { CleanupMaintenanceWorker(); }
        }

        // An older release may own a web dispatcher. Never orphan a registered handler.
        // Only retire flat files explicitly listed in that install's receipt. Never touch a browser or a profile.
        internal static bool RequiresLegacyBrowserNotice(string directory)
        {
            // A retained personal browser folder by itself does not mean there are
            // still components to migrate on every subsequent upgrade.
            return Directory.Exists(Path.Combine(directory, "protected", "ClaudeFirefox")) &&
                   LegacyFiles(directory).Length != 0;
        }

        internal static string[] LegacyFiles(string directory)
        {
            string manifest = Path.Combine(directory, "install-manifest.txt");
            if (!File.Exists(manifest)) return new string[0];
            CheckWebLinkRegistrations(directory);
            var owned = new HashSet<string>(File.ReadAllLines(manifest), StringComparer.OrdinalIgnoreCase);
            var retire = new List<string>();
            foreach (string name in new[] { "ClaudeWebLinkDispatcher.exe", "ClaudeWebLinkDispatcher.sha256",
                "Manage-Dispatcher.ps1", "Install-ClaudeFirefox.ps1", "ClaudeFirefox-policies.json" })
            {
                string file = Path.Combine(directory, name);
                if (!owned.Contains(name) || !File.Exists(file)) continue;
                if ((File.GetAttributes(file) & FileAttributes.ReparsePoint) != 0)
                    throw new IOException("Refusing a redirected legacy file.");
                retire.Add(name);
            }
            return retire.ToArray();
        }

        internal static void CheckProtectionOffBeforeInstall()
        {
            CheckProtectionOffBeforeInstall(() => ReadWfpSublayerActive(true) || ReadModeProtectionPolicyActive());
        }

        internal static void CheckProtectionOffBeforeInstall(Func<bool> readProtectionActive)
        {
            if (readProtectionActive())
            {
                throw new InvalidOperationException(L10n.IsZh
                    ? "升级已暂停。请先关闭敏感应用，再在托盘中停止全局、规则或会话保护。若已启用常驻严格保护，请保留它并转入待命。升级后请恢复原保护模式并确认就绪。"
                    : "Setup paused. Close sensitive apps, then stop Global, Rule or session protection. Keep resident strict protection enabled in standby. Restore and verify your previous mode after the upgrade.");
            }
        }

        internal static void ResumeAfterRollback(ApplicationUpgrade applications, bool resident, bool restart,
            Action checkInactive, Action startService)
        {
            // Confirm the restored image and both protection layers before
            // starting the old service, then check again before opening the tray.
            checkInactive();
            RequireResidentState(resident);
            applications.Require(restart, false);
            if (!restart) return;
            startService();
            checkInactive();
            RequireResidentState(resident);
            applications.Require(false, false);
        }

        internal static bool ReadResidentForUpgrade()
        {
            bool present = ClashKillSwitch.ResidentHasObjects();
            RequireResidentState(present);
            return present;
        }

        internal static void RequireResidentState(bool expected)
        {
            if (!ClashKillSwitch.ResidentStandbyMatches(expected))
                throw new InvalidOperationException(L10n.IsZh
                    ? "无法核实原有常驻状态。请暂停敏感传输，检查待命规则和临时许可。"
                    : "Original always-on state unverified. Pause sensitive traffic and check standby filters and temporary permits.");
        }

        private static int RunResidentRecovery()
        {
            try
            {
                using (WindowsIdentity identity = WindowsIdentity.GetCurrent())
                    if (!new WindowsPrincipal(identity).IsInRole(WindowsBuiltInRole.Administrator))
                        throw new UnauthorizedAccessException(L10n.IsZh ? "请以管理员身份运行。" : "Run as administrator.");

                if (!ReleaseResidentAfterConfirmation(() => MessageBox.Show(L10n.IsZh
                    ? "解除后整机可能立即恢复直连，重启后也不会自动恢复常驻保护。请先关闭敏感应用。\n\n只解除常驻严格保护，保留其他保护和安装文件。确定继续吗？"
                    : "Direct connections may resume immediately. Resident protection will stay off after restart. Close sensitive apps first.\n\nOnly resident strict protection will be removed. Other protections and installed files will stay in place. Continue?",
                    L10n.RecoveryTitle, MessageBoxButtons.YesNo, MessageBoxIcon.Warning, MessageBoxDefaultButton.Button2) == DialogResult.Yes))
                    return 2;
                MessageBox.Show(L10n.IsZh
                    ? "常驻严格保护已关闭。其他保护可能仍在阻断网络。"
                    : "Resident strict protection is off. Other protections may still block traffic.",
                    L10n.RecoveryTitle, MessageBoxButtons.OK, MessageBoxIcon.Information);
                return 0;
            }
            catch (Exception ex)
            {
                MessageBox.Show((L10n.IsZh ? "未确认解除，请检查保护状态。\n" : "Release was not confirmed. Check protection status.\n") + ex.Message,
                    L10n.RecoveryTitle, MessageBoxButtons.OK, MessageBoxIcon.Error);
                return 1;
            }
        }

        // Compiled into setup and its installed copy. Works without the tray, service or installed scripts.
        internal static bool ReleaseResidentAfterConfirmation(Func<bool> confirm)
        {
            if (!confirm()) return false;
            ClashKillSwitch.SetResident(false);
            ClashKillSwitch.PruneResidentSublayer();
            if (ClashKillSwitch.ResidentHasObjects())
                throw new InvalidOperationException(L10n.IsZh ? "仍有常驻规则。" : "Resident filters remain.");
            return true;
        }

        internal static void CheckResidentBeforeUninstall()
        {
            if (ClashKillSwitch.ResidentHasObjects())
                throw new InvalidOperationException(L10n.IsZh
                    ? "检测到常驻严格保护规则，卸载已暂停。请先关闭敏感应用，再在托盘中关闭常驻严格保护。托盘不可用时，请在开始菜单运行「解除常驻严格保护」，或以管理员身份运行安装包并附加 --emergency-release-resident，确认后重试。"
                    : "Resident strict protection filters detected. Uninstall paused. Close sensitive apps and disable resident strict protection in the tray. If the tray is unavailable, choose Release Resident Strict Protection from Start or run the installer with --emergency-release-resident as administrator, confirm and retry.");
        }

        internal static void RequireTrayCheck(int exitCode, string output, string errors)
        {
            if (exitCode != 0 || !string.IsNullOrWhiteSpace(errors) || (output ?? "").Trim() != "CLASHKILL_TRAY_OK")
                throw new InvalidOperationException(L10n.IsZh
                    ? "托盘启动检查未通过。请检查系统脚本策略与安装包，原安装未改动。"
                    : "The tray check failed. Check the script policy and installer. The previous installation was not changed.");
        }

        // Perform normal PowerShell and tray trust checks before stopping anything on upgrade.
        internal static void VerifyStagedTray(string directory)
        {
            string system = Path.GetDirectoryName(SystemPsExe);
            var start = new ProcessStartInfo {
                FileName = SystemPsExe,
                Arguments = "-NoLogo -NoProfile -NonInteractive -STA -WindowStyle Hidden -ExecutionPolicy RemoteSigned -File \"" +
                    Path.Combine(directory, "TrayEntry.ps1") + "\" -CheckInstallation",
                WorkingDirectory = system, UseShellExecute = false, CreateNoWindow = true,
                RedirectStandardOutput = true, RedirectStandardError = true
            };
            start.EnvironmentVariables["PSModulePath"] = Path.Combine(system, "Modules");
            using (Process process = Process.Start(start))
            {
                if (process == null) throw new InvalidOperationException("Could not start Windows PowerShell.");
                var output = process.StandardOutput.ReadToEndAsync();
                var errors = process.StandardError.ReadToEndAsync();
                if (!process.WaitForExit(60000))
                {
                    try { process.Kill(); process.WaitForExit(5000); } catch (InvalidOperationException) { }
                    throw new InvalidOperationException(L10n.IsZh ? "托盘启动检查超时，原安装未改动。" :
                        "Tray check timed out. The previous installation was not changed.");
                }
                if (!Task.WaitAll(new Task[] { output, errors }, 2000))
                    throw new InvalidOperationException("Could not read the tray check result.");
                RequireTrayCheck(process.ExitCode, output.Result, errors.Result);
            }
        }

        internal static void VerifyManagedCorePayload(string directory)
        {
            string manifest = Path.Combine(directory, "managed-core.sha256");
            string core = Path.Combine(directory, "verge-mihomo.exe");
            bool haveManifest = File.Exists(manifest), haveCore = File.Exists(core);
            if (!haveManifest && !haveCore) return;
            if (!haveManifest || !haveCore || !File.Exists(Path.Combine(directory, AppGuardExeName)) ||
                new FileInfo(manifest).Length > 80)
                throw new InvalidDataException("The managed Mihomo payload is incomplete.");
            string expected = File.ReadAllText(manifest).Trim();
            using (var sha = System.Security.Cryptography.SHA256.Create())
            using (var file = File.OpenRead(core))
            {
                string actual = BitConverter.ToString(sha.ComputeHash(file)).Replace("-", "");
                if (!String.Equals(expected, actual, StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException("The managed Mihomo core failed SHA-256 verification.");
            }
        }

        internal static bool ReadModeProtectionPolicyActive()
        {
            string path = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData),
                "MihomoKillSwitch", "mode-interlock.json");
            return ReadModeProtectionPolicyActive(path);
        }

        internal static bool ReadModeProtectionPolicyActive(string path)
        {
            try
            {
                using (var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                {
                    if (stream.Length >= 16384) throw new InvalidDataException("Mode policy is too large.");
                    using (var reader = new StreamReader(stream))
                    {
                        var policy = new JavaScriptSerializer().DeserializeObject(reader.ReadToEnd()) as Dictionary<string, object>;
                        object rawMode;
                        if (policy == null || !policy.TryGetValue("mode", out rawMode) || !(rawMode is string))
                            throw new InvalidDataException("Mode policy is malformed.");
                        return !String.Equals((string)rawMode, "off", StringComparison.Ordinal) || policy.ContainsKey("requested");
                    }
                }
            }
            catch (FileNotFoundException) { return false; }
            catch (DirectoryNotFoundException) { return false; }
            catch (Exception ex)
            {
                throw new InvalidOperationException(L10n.IsZh
                    ? "无法核对模式保护状态。请先在托盘确认已关闭保护。"
                    : "The mode protection state could not be checked. Confirm that protection is off in the tray.", ex);
            }
        }

        private static bool ReadWfpSublayerActive(bool includeSession = false)
        {
            IntPtr eng = IntPtr.Zero;
            uint openResult = FwpmEngineOpen0(null, 10, IntPtr.Zero, IntPtr.Zero, out eng);
            if (openResult != 0)
            {
                throw ProtectionStatusUnavailable(openResult);
            }
            try
            {
                Guid slotA = new Guid("f0b8df84-27ae-4c4d-8e27-6666217ecdca");
                Guid slotB = new Guid("f0b8df84-27ae-4c4d-8e27-6666217ecdcb");
                Guid modeGate = new Guid("73801f58-7eef-4aba-8a1a-be9645f02780");
                Guid ruleBoundary = new Guid("a5f91ee7-942d-48c3-967f-304ceffbab02");
                foreach (Guid g in includeSession ? new[] { slotA, slotB, modeGate, ruleBoundary, AppProtectionSublayers[1] } :
                    new[] { slotA, slotB, modeGate, ruleBoundary })
                {
                    Guid k = g;
                    IntPtr sub = IntPtr.Zero;
                    uint result = FwpmSubLayerGetByKey0(eng, ref k, out sub);
                    if (result == 0 && sub != IntPtr.Zero)
                    {
                        FwpmFreeMemory0(ref sub);
                        if (g == ruleBoundary)
                        {
                            // WFP refuses to delete a sublayer referenced by even one active filter.
                            // This only collects the empty container left by an exited dynamic session.
                            uint cleanup = FwpmSubLayerDeleteByKey0(eng, ref k);
                            if (cleanup == 0 || cleanup == 0x80320007) continue;
                            if (cleanup != 0x8032000A) throw ProtectionStatusUnavailable(cleanup);
                        }
                        return true;
                    }
                    if (result != 0x80320007)
                        throw ProtectionStatusUnavailable(result);
                }
                return false;
            }
            finally { FwpmEngineClose0(eng); }
        }

        internal const string AppGuardServiceName = "MihomoAppGuard";
        internal const string AppGuardExeName = "MihomoAppGuard.exe";
        internal static string ScExe { get { return Path.Combine(Environment.SystemDirectory, "sc.exe"); } }

        // Application Protection objects (persistent and session sublayers, and the experimental prototype sublayer).
        private static readonly Guid[] AppProtectionSublayers = {
            new Guid("0eab61bb-6874-4726-a348-8c3f7db5b8a7"),
            new Guid("c51d616a-dcc3-44e0-ae0b-bcf2fe470f54"),
            new Guid("cb19999a-d0fb-4f5f-be64-481db47f5800")
        };

        internal static bool ReadAppProtectionObjectsPresent()
        {
            IntPtr eng = IntPtr.Zero;
            uint openResult = FwpmEngineOpen0(null, 10, IntPtr.Zero, IntPtr.Zero, out eng);
            if (openResult != 0) throw ProtectionStatusUnavailable(openResult);
            try
            {
                foreach (Guid g in AppProtectionSublayers)
                {
                    Guid k = g;
                    IntPtr sub = IntPtr.Zero;
                    uint result = FwpmSubLayerGetByKey0(eng, ref k, out sub);
                    if (result == 0 && sub != IntPtr.Zero) { FwpmFreeMemory0(ref sub); return true; }
                    if (result != 0x80320007) throw ProtectionStatusUnavailable(result);
                }
                return false;
            }
            finally { FwpmEngineClose0(eng); }
        }

        private static bool ReadOwnedDnsRoutePresent()
        {
            const string script = @"
$ErrorActionPreference = 'Stop'
Import-Module ([IO.Path]::Combine($PSHOME, 'Modules', 'DnsClient', 'DnsClient.psd1'))
$owned = @(DnsClient\Get-DnsClientNrptRule | Where-Object {
    $_.DisplayName -ceq 'Mihomo App Guard loopback DNS' -and
    $_.Comment -ceq 'MihomoAppGuard SystemDnsPolicy 65ef8eca-b338-43c1-834d-c4a2224c4028'
})
if ($owned.Count) { [Console]::WriteLine('PRESENT') } else { [Console]::WriteLine('ABSENT') }
";
            string directory = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0");
            var start = new ProcessStartInfo {
                FileName = Path.Combine(directory, "powershell.exe"),
                Arguments = "-NoLogo -NoProfile -NonInteractive -EncodedCommand " +
                    Convert.ToBase64String(System.Text.Encoding.Unicode.GetBytes(script)),
                WorkingDirectory = directory, UseShellExecute = false, CreateNoWindow = true,
                RedirectStandardOutput = true, RedirectStandardError = true
            };
            start.EnvironmentVariables["PSModulePath"] = Path.Combine(directory, "Modules");
            try
            {
                using (Process process = Process.Start(start))
                {
                    if (process == null) throw new InvalidOperationException("Could not start Windows PowerShell.");
                    var stdout = process.StandardOutput.ReadToEndAsync();
                    var stderr = process.StandardError.ReadToEndAsync();
                    if (!process.WaitForExit(12000))
                    {
                        try { process.Kill(); } catch (InvalidOperationException) { }
                        throw new InvalidOperationException("DNS policy inspection timed out.");
                    }
                    if (!Task.WaitAll(new Task[] { stdout, stderr }, 2000) || process.ExitCode != 0)
                        throw new InvalidOperationException("DNS policy inspection failed.");
                    string output = stdout.Result.Trim();
                    if (output == "PRESENT") return true;
                    if (output == "ABSENT") return false;
                    throw new InvalidOperationException("Unexpected DNS policy inspection result.");
                }
            }
            catch (Exception ex)
            {
                throw new InvalidOperationException(L10n.IsZh
                    ? "无法确认应用保护的 DNS 路由已清理。请运行紧急恢复后重试卸载。"
                    : "Could not confirm cleanup of the Application Protection DNS route. Run emergency recovery before retrying uninstall.", ex);
            }
        }

        // These IDs are also used by the service's PackageTagPolicy. Check even when
        // there are no WFP filters, since a failed cleanup may leave an App Control policy.
        private static bool ReadPackageTagPoliciesPresent()
        {
            string ciTool = Path.Combine(Environment.SystemDirectory, "CiTool.exe");
            if (!File.Exists(ciTool)) return false;
            try
            {
                using (Process process = Process.Start(new ProcessStartInfo {
                    FileName = ciTool, Arguments = "-lp -json", WorkingDirectory = Environment.SystemDirectory,
                    UseShellExecute = false, CreateNoWindow = true,
                    RedirectStandardOutput = true, RedirectStandardError = true
                }))
                {
                    if (process == null) throw new InvalidOperationException("Could not start CiTool.");
                    var stdout = process.StandardOutput.ReadToEndAsync();
                    var stderr = process.StandardError.ReadToEndAsync();
                    if (!process.WaitForExit(20000))
                    {
                        try { process.Kill(); } catch (InvalidOperationException) { }
                        throw new InvalidOperationException("CiTool did not return policy status in time.");
                    }
                    if (!Task.WaitAll(new Task[] { stdout, stderr }, 5000) || process.ExitCode != 0)
                        throw new InvalidOperationException("CiTool could not list policies.");
                    var reply = new JavaScriptSerializer().DeserializeObject(stdout.Result) as Dictionary<string, object>;
                    object value;
                    if (reply == null || !reply.TryGetValue("Policies", out value) || !(value is object[]))
                        throw new InvalidOperationException("Unexpected CiTool policy inventory.");
                    foreach (object item in (object[])value)
                    {
                        var entry = item as Dictionary<string, object>;
                        Guid id;
                        if (entry == null || !entry.TryGetValue("PolicyID", out value) ||
                            !Guid.TryParse(value as string, out id))
                            throw new InvalidOperationException("Unexpected CiTool policy identifier.");
                        if (id == new Guid("76ef638d-a057-422c-9862-e39e61ec137e") ||
                            id == new Guid("515668c3-1ea5-4d72-bce9-6744ef03b3f1")) return true;
                    }
                    return false;
                }
            }
            catch (Exception ex)
            {
                throw new InvalidOperationException(L10n.IsZh
                    ? "无法确认应用标签策略已清理，已停止卸载。请检查应用保护状态后重试。"
                    : "Could not confirm that application tag policies were removed. Check Application Protection before retrying uninstall.", ex);
            }
        }

        internal static int RunSc(string arguments, out string output)
        {
            using (Process p = Process.Start(new ProcessStartInfo
            {
                FileName = ScExe,
                Arguments = arguments,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                CreateNoWindow = true,
                UseShellExecute = false,
                WindowStyle = ProcessWindowStyle.Hidden
            }))
            {
                var stdout = p.StandardOutput.ReadToEndAsync();
                var stderr = p.StandardError.ReadToEndAsync();
                if (!p.WaitForExit(20000))
                {
                    try { p.Kill(); } catch (InvalidOperationException) { }
                    output = "Service control command timed out.";
                    return -1;
                }
                output = stdout.GetAwaiter().GetResult() + stderr.GetAwaiter().GetResult();
                return p.ExitCode;
            }
        }

        internal static bool AppGuardServiceOwnedBy(string installDir)
        {
            string expected = "\"" + Path.Combine(installDir, AppGuardExeName) + "\"";
            using (RegistryKey service = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Services\" + AppGuardServiceName))
            {
                string image = service == null ? null : service.GetValue("ImagePath") as string;
                return string.Equals(image, expected, StringComparison.OrdinalIgnoreCase);
            }
        }

        internal static void CheckAppGuardServiceLocation(string installDir)
        {
            using (RegistryKey service = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Services\" + AppGuardServiceName))
            {
                if (service != null && !AppGuardServiceOwnedBy(installDir))
                    throw new InvalidOperationException("A " + AppGuardServiceName + " service from another install location exists. Uninstall it first; it was not modified.");
            }
        }

        /// <summary>Stops the product service if it belongs to this install. Rules stay in place.</summary>
        /// <returns>True when a service that was running or stopping reached Stopped.</returns>
        internal static bool StopAppGuardService(string installDir, Action stopRequested = null)
        {
            if (!AppGuardServiceOwnedBy(installDir)) return false;
            using (var service = new ServiceController(AppGuardServiceName))
            {
                return StopForMaintenance(service.Status, service.Stop, stopRequested,
                    delegate { service.WaitForStatus(ServiceControllerStatus.Stopped, TimeSpan.FromSeconds(30)); });
            }
        }

        internal static bool StopForMaintenance(ServiceControllerStatus status, Action stop, Action stopRequested, Action wait)
        {
            if (status == ServiceControllerStatus.Stopped) return false;
            if (status != ServiceControllerStatus.StopPending)
            {
                stop();
                // Record our accepted request even if waiting for Stopped throws.
                if (stopRequested != null) stopRequested();
            }
            wait();
            return true;
        }

        internal static void RequireServiceStopped(string installDir, bool expectedOwner, bool waitForPending = false)
        {
            CheckAppGuardServiceLocation(installDir);
            if (AppGuardServiceOwnedBy(installDir) != expectedOwner)
                throw new InvalidOperationException("Service registration changed during setup.");
            if (!expectedOwner) return;
            using (var service = new ServiceController(AppGuardServiceName))
            {
                if (waitForPending && service.Status == ServiceControllerStatus.StopPending)
                    service.WaitForStatus(ServiceControllerStatus.Stopped, TimeSpan.FromSeconds(5));
                if (service.Status != ServiceControllerStatus.Stopped)
                    throw new InvalidOperationException("Application protection service stop not confirmed.");
            }
        }

        internal static void RegisterAppGuardService(string exePath)
        {
            string o;
            string bin = "binPath= \"\\\"" + exePath + "\\\"\"";
            bool exists = RunSc("query " + AppGuardServiceName, out o) == 0;
            if (exists) CheckAppGuardServiceLocation(Path.GetDirectoryName(exePath));
            int rc = exists
                ? RunSc("config " + AppGuardServiceName + " " + bin + " start= auto depend= BFE DisplayName= \"Clash Kill Switch Application Protection\"", out o)
                : RunSc("create " + AppGuardServiceName + " " + bin + " start= auto depend= BFE obj= LocalSystem DisplayName= \"Clash Kill Switch Application Protection\"", out o);
            if (rc != 0) throw new InvalidOperationException("Service registration failed: " + o.Trim());
            RunSc("description " + AppGuardServiceName + " \"Manages Clash Kill Switch application rules. Stopping the service leaves rules in place. Disable protection in the tray to remove them.\"", out o);
            // Restart after a crash; a crash never removes rules.
            RunSc("failure " + AppGuardServiceName + " reset= 86400 actions= restart/5000/restart/5000/restart/30000", out o);
            RunSc("failureflag " + AppGuardServiceName + " 1", out o);
            StartAppGuardService();
        }

        internal static void StartAppGuardService()
        {
            using (var service = new ServiceController(AppGuardServiceName))
            {
                ServiceControllerStatus status = service.Status;
                if (status == ServiceControllerStatus.Running) return;
                if (status != ServiceControllerStatus.StartPending) service.Start();

                var watch = Stopwatch.StartNew();
                while (watch.Elapsed < TimeSpan.FromSeconds(305))
                {
                    service.Refresh();
                    status = service.Status;
                    if (status == ServiceControllerStatus.Running) return;
                    if (status == ServiceControllerStatus.Stopped)
                        throw new InvalidOperationException(AppGuardServiceName + " stopped during startup.");
                    System.Threading.Thread.Sleep(250);
                }
                throw new InvalidOperationException(AppGuardServiceName + " did not reach Running.");
            }
        }

        /// <summary>Returns null on success, or a failure line. Only touches the service if it points into installDir.</summary>
        internal static string RemoveAppGuardService(string installDir, bool uninstall = false)
        {
            bool owned = AppGuardServiceOwnedBy(installDir);
            bool stopped = false;
            try
            {
                if (owned) stopped = StopAppGuardService(installDir);
                if (uninstall)
                {
                    // Close a race with an enable request accepted after the initial preflight.
                    RequireIdleForRemoval();
                    ClashKillSwitch.PruneResidentSublayer();
                }
                if (!owned) return null;
            }
            catch (Exception ex)
            {
                if (stopped)
                {
                    try { StartAppGuardService(); }
                    catch (Exception restart) { return ex.Message + "\n" + restart.Message; }
                }
                return "Service: " + AppGuardServiceName + " (" + ex.Message + ")";
            }
            string output;
            if (RunSc("delete " + AppGuardServiceName, out output) != 0)
                return "Service: " + AppGuardServiceName + " (" + output.Trim() + ")";
            return null;
        }

        /// <summary>Stops remaining product session hosts; their supervised proxies end with them.</summary>
        internal static void StopProductProcesses(string installDir)
        {
            string expected = Path.Combine(installDir, AppGuardExeName);
            foreach (Process p in Process.GetProcesses())
            {
                using (p)
                {
                    string image = null;
                    try { image = p.MainModule.FileName; } catch { }
                    if (!string.Equals(image, expected, StringComparison.OrdinalIgnoreCase)) continue;
                    try { p.Kill(); p.WaitForExit(5000); } catch { }
                }
            }
        }

        /// <summary>Removes machine state the service wrote. User-provided protected proxy files are kept.</summary>
        internal static bool RemoveAppGuardMachineState(List<string> failures)
        {
            string dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "MihomoKillSwitch");
            try { return CleanMachineDirectory(dir); }
            catch (Exception ex) { failures.Add(dir + " (" + ex.Message + ")"); return false; }
        }

        private static InvalidOperationException ProtectionStatusUnavailable(uint errorCode)
        {
            string message = L10n.IsZh
                ? "无法确认断线保护状态，安装已暂停。请检查托盘状态后重试。"
                : "Setup could not verify the kill switch state and has paused. Check the tray and retry.";
            return new InvalidOperationException(message + " (WFP 0x" + errorCode.ToString("X8") + ")");
        }

        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern bool MoveFileEx(string lpExistingFileName, string lpNewFileName, int dwFlags);

        internal static void StopRunningTrayForInstallDir(string installDir, bool requireTrayReply = false)
        {
            ContactTray(installDir, false, false, requireTrayReply);
        }

        private static void StopLegacyTray(string installDir)
        {
            if (!Directory.Exists(installDir)) return;
            // Older trays cannot acknowledge an idle close. Never tear down a temporary block.
            foreach (var layer in ClashKillSwitch.AuditHighWeightSublayers(UInt16.MaxValue))
                if (layer.Name == "Clash Kill Switch mode transition")
                    throw new InvalidOperationException(L10n.IsZh ? "临时阻断仍在生效，已暂停维护。"
                        : "A temporary traffic block is active. Maintenance paused.");
            string escapedDir = installDir.TrimEnd('\\').Replace("'", "''");
            string script = "$ErrorActionPreference='Stop'; $pat = '\\s-File\\s+\"?' + [regex]::Escape('" + escapedDir +
                "') + '\\\\(?:TrayEntry\\.ps1\"?|Clash-Kill-Switch\\.ps1\"?\\s+-Tray)(?:\\s+-AutoEnable)?\\s*$'; " +
                "$procs = @(Get-CimInstance Win32_Process -Filter \"Name='powershell.exe'\" | Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -and $_.CommandLine -match $pat }); " +
                "foreach ($pr in $procs) { Stop-Process -Id $pr.ProcessId -Force -ErrorAction Stop }; " +
                "Start-Sleep -Milliseconds 300; " +
                "$rem = @(Get-CimInstance Win32_Process -Filter \"Name='powershell.exe'\" | Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -and $_.CommandLine -match $pat }); " +
                "if ($rem.Count -gt 0) { throw 'Failed to stop running tray process for target directory.' }";
            string enc = Convert.ToBase64String(System.Text.Encoding.Unicode.GetBytes(script));
            using (Process p = Process.Start(new ProcessStartInfo
            {
                FileName = SystemPsExe,
                Arguments = "-NoProfile -NonInteractive -EncodedCommand " + enc,
                WindowStyle = ProcessWindowStyle.Hidden,
                CreateNoWindow = true,
                UseShellExecute = false
            }))
            {
                if (p == null || !p.WaitForExit(10000) || p.ExitCode != 0)
                    throw new InvalidOperationException("Could not cleanly stop the running tray process for " + installDir);
            }
        }

        private static bool ShortcutPointsInside(string lnkPath, string installDir)
        {
            if (!File.Exists(lnkPath)) return false;
            try
            {
                Type shellType = Type.GetTypeFromProgID("WScript.Shell");
                object shell = Activator.CreateInstance(shellType);
                try
                {
                    object sc = shellType.InvokeMember("CreateShortcut", BindingFlags.InvokeMethod, null, shell, new object[] { lnkPath });
                    Type scType = sc.GetType();
                    string tgt = (scType.InvokeMember("TargetPath", BindingFlags.GetProperty, null, sc, null) as string) ?? "";
                    string arg = (scType.InvokeMember("Arguments", BindingFlags.GetProperty, null, sc, null) as string) ?? "";
                    Marshal.FinalReleaseComObject(sc);
                    return OwnedShortcut(tgt, arg, installDir);
                }
                finally { Marshal.FinalReleaseComObject(shell); }
            }
            catch (Exception ex) { throw new IOException("Could not verify shortcut: " + lnkPath, ex); }
        }

        // Keep the protocol handler installed as long as an account may still select it.
        internal static void CheckWebLinkRegistrations(string installDir)
        {
            if (!File.Exists(Path.Combine(installDir, "ClaudeWebLinkDispatcher.exe"))) return;

            const string handler = "MihomoKillSwitch.WebLinkDispatcher.Url";
            const string browserChoice = @"Software\Microsoft\Windows\Shell\Associations\UrlAssociations\";
            using (var profiles = Registry.LocalMachine.OpenSubKey(@"SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList"))
            {
                if (profiles == null) throw new InvalidOperationException("Windows user profiles could not be checked.");
                foreach (string sid in profiles.GetSubKeyNames())
                {
                    using (var profile = profiles.OpenSubKey(sid))
                    {
                        string home = profile == null ? null : profile.GetValue("ProfileImagePath") as string;
                        if (!String.IsNullOrEmpty(home) &&
                            File.Exists(Path.Combine(home, @"AppData\Local\MihomoKillSwitch\WebLinks.registered")))
                            throw BrowserRegistrationInUse();
                    }
                }
            }

            foreach (string sid in Registry.Users.GetSubKeyNames())
            {
                if (!sid.StartsWith("S-1-", StringComparison.Ordinal) || sid.EndsWith("_Classes", StringComparison.Ordinal)) continue;
                foreach (string scheme in new[] { "http", "https" })
                {
                    foreach (string style in new[] { @"UserChoiceLatest\ProgId", "UserChoiceLatest", "UserChoice" })
                    {
                        using (var choice = Registry.Users.OpenSubKey(sid + "\\" + browserChoice + scheme + "\\" + style))
                        {
                            string progId = choice == null ? null : choice.GetValue("ProgId") as string;
                            if (String.IsNullOrEmpty(progId)) continue;
                            if (String.Equals(progId, handler, StringComparison.OrdinalIgnoreCase)) throw BrowserRegistrationInUse();
                            break;
                        }
                    }
                }
            }
        }

        private static InvalidOperationException BrowserRegistrationInUse()
        {
            return new InvalidOperationException(L10n.IsZh
                ? "仍有 Windows 账户注册了 Claude 外链分派。请登录该账户，将 HTTP 和 HTTPS 恢复给 Edge，然后运行 Manage-Dispatcher.ps1 -Action Remove，再重试卸载。"
                : "A Windows account still has Claude link routing registered. Sign into that account, restore HTTP and HTTPS to Edge, then run Manage-Dispatcher.ps1 -Action Remove before uninstalling.");
        }
        private static void UninstallNotice(bool quiet, string message, string caption, MessageBoxButtons buttons, MessageBoxIcon icon)
        {
            if (icon != MessageBoxIcon.Information) Environment.ExitCode = 1;
            if (!quiet) MessageBox.Show(message, caption, buttons, icon);
            else if (icon != MessageBoxIcon.Information) throw new InvalidOperationException(message);
        }

        private static void PerformUninstall(string argInstallDir, bool quiet = false)
        {
            try
            {
                using (ClashPrivacy.PrivacyStore.Lock()) UninstallLocked(argInstallDir, quiet);
            }
            catch (Exception ex)
            {
                if (quiet) throw;
                UninstallNotice(false, (L10n.IsZh ? "卸载未完成。请处理下列问题后重试，必要时用原安装包修复。\n" :
                    "Uninstall incomplete. Resolve the issue below and retry, or repair from the original installer.\n") +
                    ex.Message, L10n.UninstallTitle, MessageBoxButtons.OK, MessageBoxIcon.Error);
            }
        }

        private static void UninstallLocked(string argInstallDir, bool quiet)
        {
            System.Threading.Thread.Sleep(500);
            string hklmDir = null;
            using (RegistryKey key = Registry.LocalMachine.OpenSubKey(UninstallRegPath))
            {
                if (key != null) hklmDir = key.GetValue("InstallLocation") as string;
            }
            if (string.IsNullOrEmpty(hklmDir) || string.IsNullOrEmpty(argInstallDir) ||
                !string.Equals(Path.GetFullPath(argInstallDir).TrimEnd('\\'), Path.GetFullPath(hklmDir).TrimEnd('\\'), StringComparison.OrdinalIgnoreCase))
            {
                UninstallNotice(quiet, L10n.UninstallNoReceipt, L10n.UninstallTitle, MessageBoxButtons.OK, MessageBoxIcon.Error);
                return;
            }
            string installDir = SetupForm.ValidateProtectedTarget(hklmDir);
            CheckInstallTarget(installDir);
            string manifestPath = Path.Combine(installDir, "install-manifest.txt");
            if (!Directory.Exists(installDir) || !File.Exists(manifestPath))
            {
                UninstallNotice(quiet, L10n.UninstallNoReceipt, L10n.UninstallTitle, MessageBoxButtons.OK, MessageBoxIcon.Error);
                return;
            }

            string[] ownedFiles;
            string[] ownedNames;
            try
            {
                ownedFiles = File.ReadAllLines(manifestPath);
                var packaged = PackagedNames();
                ownedNames = ReadOwnedUninstallNames(ownedFiles, packaged);
                var listed = new HashSet<string>(ownedNames, StringComparer.OrdinalIgnoreCase);
                foreach (string item in packaged)
                    if (!listed.Contains(item) && File.Exists(Path.Combine(installDir, item)))
                        throw new ArgumentException(L10n.UninstallNoReceipt);
            }
            catch (Exception ex)
            {
                if (!(ex is IOException) && !(ex is UnauthorizedAccessException) && !(ex is ArgumentException))
                    throw;
                UninstallNotice(quiet, L10n.UninstallNoReceipt, L10n.UninstallTitle, MessageBoxButtons.OK, MessageBoxIcon.Error);
                return;
            }

            List<string> failures = new List<string>();
            bool globalRulesPresent, appRulesPresent;
            try
            {
                CheckAppGuardServiceLocation(installDir);
                try { CheckWebLinkRegistrations(installDir); }
                catch (UnauthorizedAccessException ex)
                {
                    throw new InvalidOperationException("Windows web link registrations could not be checked. No files were removed.", ex);
                }
                catch (System.Security.SecurityException ex)
                {
                    throw new InvalidOperationException("Windows web link registrations could not be checked. No files were removed.", ex);
                }
                CheckResidentBeforeUninstall();
                globalRulesPresent = ReadWfpSublayerActive() || ReadModeProtectionPolicyActive();
                appRulesPresent = ReadAppProtectionObjectsPresent() || ReadPackageTagPoliciesPresent() || ReadOwnedDnsRoutePresent();
            }
            catch (InvalidOperationException ex)
            {
                UninstallNotice(quiet, ex.Message, L10n.UninstallTitle, MessageBoxButtons.OK, MessageBoxIcon.Error);
                return;
            }
            if (appRulesPresent)
            {
                UninstallNotice(quiet, L10n.IsZh
                    ? "应用保护仍处于开启状态，已拒绝卸载，原有规则保留。请先在托盘「应用保护」中关闭，或以管理员身份运行：\n\"" + Path.Combine(installDir, AppGuardExeName) + "\" --emergency-remove\n然后重试卸载。"
                    : "Application Protection is still enabled, so uninstall stopped and kept its rules. Disable it on the tray's App Protection tab, or run as administrator:\n\"" + Path.Combine(installDir, AppGuardExeName) + "\" --emergency-remove\nThen retry uninstall.",
                    L10n.UninstallTitle, MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return;
            }
            if (globalRulesPresent)
            {
                UninstallNotice(quiet, L10n.IsZh
                    ? "全局或规则保护仍处于开启状态，已暂停卸载。请先关闭需要防直连的应用，在托盘中关闭模式保护，再重试卸载。"
                    : "Global or Rule protection is active. Close apps that must not connect directly, turn off mode protection in the tray, then retry uninstall.",
                    L10n.UninstallTitle, MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return;
            }
            CheckRemovableFiles(installDir, ownedNames, false);
            string logon = ReadLogonXml();
            using (var identity = WindowsIdentity.GetCurrent())
                if (!OwnsLogonTask(logon, installDir, identity.User.Value, identity.Name)) logon = null;
            // Never leave persistent browser blocks without their recovery UI.
            var privacy = new ClashPrivacy.PrivacyStore(new ClashPrivacy.Machine(), L10n.IsZh);
            if (privacy.HasChanges())
            {
                if (!quiet && MessageBox.Show(L10n.IsZh
                        ? "卸载会恢复本工具管理的浏览器设置、UDP 限制和 IPv6 设置，保留外部改动。请先关闭敏感应用。浏览器需要重开，系统级更改需重启 Windows。继续卸载吗？"
                        : "Uninstall will restore owned browser, UDP and IPv6 settings, keeping external edits. Close sensitive apps first. Restart browsers and reboot after system changes. Continue?",
                    L10n.UninstallTitle, MessageBoxButtons.YesNo, MessageBoxIcon.Warning, MessageBoxDefaultButton.Button2) != DialogResult.Yes)
                    return;
            }
            if (CheckCore(installDir)) ContactTray(installDir, true, quiet);
            using (LockCoreForRemoval())
            {
                if (CheckCore(installDir)) throw CoreUnconfirmed();
                FinishRemoval(installDir, ownedNames, logon, quiet, failures, privacy);
            }
        }

        static void FinishRemoval(string installDir, string[] ownedNames, string logon, bool quiet, List<string> failures,
            ClashPrivacy.PrivacyStore privacy)
        {
            RequireIdleForRemoval();
            StopRunningTrayForInstallDir(installDir);
            RequireIdleForRemoval();
            if (privacy.HasChanges()) privacy.RestoreAll();
            RemoveVerifiedTask(logon, ReadLogonXml, DeleteLogonTask);
            string serviceFailure = RemoveAppGuardService(installDir, true);
            if (serviceFailure != null)
            {
                UninstallNotice(quiet, serviceFailure, L10n.UninstallTitle, MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return;
            }
            StopProductProcesses(installDir);

            CheckRemovableFiles(installDir, ownedNames, true);
            if (CheckCore(installDir)) throw CoreUnconfirmed();

            // Older releases used localized desktop links and a different Start menu folder.
            string desktop = Environment.GetFolderPath(Environment.SpecialFolder.CommonDesktopDirectory);
            foreach (string title in new[] { L10n.AppTitle, L10n.LegacyTitle, "Mihomo 断线保护" })
            {
                string lnk = Path.Combine(desktop, title + ".lnk");
                if (ShortcutPointsInside(lnk, installDir))
                {
                    try { File.Delete(lnk); } catch { failures.Add(lnk); }
                }
            }

            foreach (string title in new[] { L10n.AppTitle, L10n.LegacyTitle })
            {
                string smDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonPrograms), title);
                if (!Directory.Exists(smDir)) continue;
                foreach (string lnk in Directory.GetFiles(smDir, "*.lnk"))
                {
                    if (ShortcutPointsInside(lnk, installDir))
                    {
                        try { File.Delete(lnk); } catch { failures.Add(lnk); }
                    }
                }
                try { if (Directory.GetFileSystemEntries(smDir).Length == 0) Directory.Delete(smDir, false); } catch { }
            }

            bool keptCache = failures.Count == 0 && RemoveAppGuardMachineState(failures);
            if (failures.Count != 0) throw new IOException(String.Join("\n", failures.ToArray()));
            RemoveCoreCache(installDir);
            RemovePayload(installDir, ownedNames);
            CommitRemoval(installDir, () => Registry.LocalMachine.DeleteSubKeyTree(UninstallRegPath, true));

            string message = L10n.UninstallDone;
            if (keptCache)
            {
                string path = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData),
                    "MihomoKillSwitch", "protected-run", "cache.db");
                message += (L10n.IsZh
                    ? "\n\n下列文件可能是旧版代理缓存。因无法确认归属，已保留。请核实来源后再处理，勿公开文件内容。\n"
                    : "\n\nThis file may be a legacy proxy cache. Setup kept it because ownership is unknown. Check its origin before removal and keep its contents private.\n") + path;
            }
            try
            {
                if (Directory.GetFileSystemEntries(installDir).Length == 0) Directory.Delete(installDir, false);
                else message += (L10n.IsZh ? "\n已保留个人配置或其他文件，位置为\n" : "\nSettings or other files kept in\n") + installDir;
            }
            catch (IOException) { message += "\n" + installDir; }
            catch (UnauthorizedAccessException) { message += "\n" + installDir; }
            UninstallNotice(quiet, message, L10n.UninstallTitle, MessageBoxButtons.OK, MessageBoxIcon.Information);
        }
    }
}
