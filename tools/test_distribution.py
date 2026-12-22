"""Isolated regression checks for the Windows distribution gate. No installer execution."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


TOOLS = Path(__file__).resolve().parent
PIN = json.loads((TOOLS.parent / "release/version.json").read_text("utf-8"))
VERSION = PIN["version"]


def main():
    cli = argparse.ArgumentParser()
    cli.add_argument("--stage", type=Path, required=True)
    cli.add_argument("--offline", type=Path, required=True)
    args = cli.parse_args()
    executable = Path(os.environ["SystemRoot"]) / "System32/WindowsPowerShell/v1.0/powershell.exe"
    powershell = [executable, "-NoProfile", "-NonInteractive", "-File"]
    passed = []

    def check(name, command, cause=None):
        # Windows PowerShell must discover its own modules even when Python was started by pwsh 7.
        env = {k: v for k, v in os.environ.items() if k.upper() != "PSMODULEPATH"}
        result = subprocess.run(command, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        text = result.stdout.decode(errors="replace")
        if (cause is None and result.returncode) or (cause and (not result.returncode or cause not in text)):
            raise RuntimeError(f"{name} did not yield the expected result\n{text[-1300:]}")
        passed.append(name)

    with tempfile.TemporaryDirectory(prefix="ClashKill-dist-") as temp:
        work = Path(temp)
        stage = work / "stage"
        dist = stage / "dist"
        shutil.copytree(args.stage, stage)
        sync = powershell + [TOOLS / "Test-ReleaseSync.ps1", "-Version", VERSION, "-ReleaseDirectory", dist,
                             "-SiteDirectory", stage / "site", "-DocumentationDirectory", stage / "docs"]
        gate = powershell + [TOOLS / "Test-Distribution.ps1", "-Stage", stage, "-OfflineDirectory", args.offline,
                             "-PythonPath", sys.executable]
        verify = [sys.executable, "-I", "-B", TOOLS / "distribution.py", "--output", stage, "--verify"]
        check("source-and-stage", verify)
        check("synchronized", sync)
        tests = [
            ("stale-link", "site/zh/index.html", b'\n<a href="https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/tag/v1.0.0">old</a>', sync, "Stale release link"),
            ("changed-preview", "site/images/options-en.png", b"x", sync, "Website preview"),
            ("different-catalog", "site/core-v1.json", b" ", sync, "Catalog mismatch"),
            ("notes", "release-notes.md", b"bad", verify, "Content mismatch"),
            ("extra-asset", "dist/stray.log", b"x", sync, "Unexpected release"),
            ("document", "docs/installer/Recovery.md", b"bad", verify, "Content mismatch"),
        ]
        for name, rel, suffix, cmd, reason in tests:
            item = stage / rel
            original = item.read_bytes() if item.exists() else None
            item.write_bytes((original or b"") + suffix)
            check(name, cmd, reason)
            if original is None:
                item.unlink()
            else:
                item.write_bytes(original)
        sums = dist / "SHA256SUMS.txt"
        saved = sums.read_bytes()
        lines = saved.splitlines(keepends=True)
        sums.write_bytes(b"".join([lines[1], *lines[1:]]))
        check("duplicate-checksum", sync, "Checksum mismatch")
        sums.write_bytes(saved)
        for extension in ("*.zip", "*.exe", "*.tar.gz"):
            item = next(dist.glob(extension))
            size = item.stat().st_size
            with item.open("ab") as stream:
                stream.write(b"x")
            check("changed-" + extension[2:], verify, "Content mismatch" if extension == "*.zip" else "Wrong pinned input")
            with item.open("rb+") as stream:
                stream.truncate(size)
        channels = {"Preview": None, "GitHub": "Public evidence and TLA+ tools are required"}
        if PIN["authenticode"] == "unsigned":
            channels["Store"] = "Store blocked"
        for channel, cause in channels.items():
            report = work / channel
            check(channel, gate + ["-ReportDirectory", report, "-Channel", channel], cause)
            state = json.loads((report / "distribution.json").read_text("utf-8-sig"))
            if (state["releaseEligible"] is not False or state["completed"] != (cause is None)
                    or state["package"] != "PASS" or state["public"] != "NOT_TESTED"):
                raise RuntimeError(f"Unexpected gate state {state}")
    print(json.dumps(dict(passed=passed, count=len(passed), version=VERSION)))


if __name__ == "__main__":
    main()

