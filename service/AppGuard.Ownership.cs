using System;
using System.Collections.Generic;
using System.IO;

namespace MihomoAppGuard
{
    // Historical names remain readable so the original owner can report/disable its
    // own old filters. A generic Apply must never acquire another product's targets.
    internal static class ProtectionOwnership
    {
        internal const string LegacyFamily = "Claude_pzs8sxrjxfjjc";
        internal const string SupportedLaunchFamily = "OpenAI.Codex_2p2nqsd0c76g0";

        internal static bool ReservedImage(string path)
        {
            if (String.IsNullOrEmpty(path)) return false;
            string p = path.Replace('/', '\\').ToLowerInvariant();
            string image = Path.GetFileName(p);
            return image == "claude.exe" || image == "claudecage.exe" || image == "coworkvmservice.exe" ||
                image == "cowork-svc.exe" || image == "claude-ssh-proxy.exe" ||
                image == "claudedesktopprotect.exe" || image == "claudedesktopprotection.exe" ||
                p.Contains(@"\nativeclaudeguard\") || p.Contains(@"\claudedesktopprotection\") ||
                p.Contains(@"\protected\claudefirefox\") || p.Contains(@"\windowsapps\claude_") ||
                p.Contains(@"\claude\") || p.Contains(@"\claudedesktop\") || p.Contains(@"\claude desktop\") ||
                p.Contains(@"\claudecage\") || p.Contains(@"\coworkvmservice\");
        }

        internal sealed class DesktopPorts
        {
            internal int Relay;
            internal int Cage;
        }

        internal static List<string> Conflicts(AppPolicy policy, DesktopPorts ports)
        {
            var reasons = new List<string>();
            foreach (SelectedIdentity app in policy.Applications)
            {
                if (String.Equals(app.PackageFamily, LegacyFamily, StringComparison.OrdinalIgnoreCase))
                    reasons.Add("Reserved desktop package: " + LegacyFamily);
                else if (ReservedImage(app.Path)) reasons.Add("Reserved desktop component: " + app.Path);
            }
            ProtectedProxySettings proxy = policy.ProtectedProxy;
            if (proxy != null)
            {
                if (ReservedImage(proxy.Executable)) reasons.Add("Reserved proxy executable: " + proxy.Executable);
                if (ports != null && proxy.Port == ports.Relay)
                    reasons.Add("Desktop protection already owns relay port " + ports.Relay);
                if (ports != null && proxy.Port == ports.Cage)
                    reasons.Add("Desktop protection already owns Cage port " + ports.Cage);
            }
            return reasons;
        }

        internal static DesktopPorts ConfiguredPorts()
        {
            string path = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData),
                "ClaudeDesktopProtection", "config.json");
            string program = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),
                "ClaudeDesktopProtection", "ClaudeDesktopProtection.exe");
            return InstalledPorts(program, path);
        }

        internal static DesktopPorts InstalledPorts(string program, string path)
        {
            try
            {
                // Uninstall can retain a reusable configuration. A leftover file does
                // not own a port. Live specialized listeners are checked separately.
                File.GetAttributes(program);
                using (var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                {
                    if (stream.Length > 1024 * 1024) throw new PolicyException("Desktop protection configuration is too large.");
                    using (var reader = new StreamReader(stream))
                    {
                        var obj = PolicyJson.ParseValue(reader.ReadToEnd()) as Dictionary<string, object>;
                        object relay, cage;
                        if (obj == null || !obj.TryGetValue("RelayPort", out relay) || !(relay is int) ||
                            !obj.TryGetValue("CagePort", out cage) || !(cage is int) ||
                            (int)relay < 1024 || (int)relay > 65535 || (int)cage < 1024 || (int)cage > 65535 ||
                            (int)cage == (int)relay)
                            throw new PolicyException("Cannot determine the desktop protection relay and Cage ports.");
                        return new DesktopPorts { Relay = (int)relay, Cage = (int)cage };
                    }
                }
            }
            catch (FileNotFoundException) { return null; }
            catch (DirectoryNotFoundException) { return null; }
            catch (Exception) { throw new PolicyException("Cannot verify the desktop protection port configuration."); }
        }

        internal static bool HasLegacyHosts(Dictionary<string, object> policy)
        {
            object value;
            if (policy == null || !policy.TryGetValue("claudeHosts", out value)) return false;
            var hosts = value as System.Collections.IList;
            return hosts == null || hosts.Count != 0;
        }

        internal static bool Ready(string mode, bool legacy, bool held, bool global, bool rule)
        {
            return !legacy && !held && ((mode == "global" && global && !rule) || (mode == "rule" && rule && !global));
        }
    }
}
