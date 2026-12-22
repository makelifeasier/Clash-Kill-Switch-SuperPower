"""Exercise the release documentation gate with isolated, unpublished fixtures."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
NAMES = ("README.md", "README.zh-CN.md", "PRIVACY.md")
TAG = "v" + json.loads((ROOT / "release/version.json").read_text("utf-8"))["version"]
PS = [Path(os.environ["SystemRoot"]) / "System32/WindowsPowerShell/v1.0/powershell.exe",
      "-NoProfile", "-NonInteractive", "-File"]


def main():
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("--installer", type=Path, required=True)
    installer = args.parse_args().installer.resolve(strict=True)
    # No changes to real tags, repository state or the caller's signing configuration.
    env = {k: v for k, v in os.environ.items()
           if not k.upper().startswith("GIT_") and k.upper() != "PSMODULEPATH"}
    env.update(GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL=os.devnull)
    passed = []
    with tempfile.TemporaryDirectory(prefix="ClashKill-docs-") as temp:
        base = Path(temp)
        gate = base / "tools/Test-ReleaseDocuments.ps1"
        for name in (*NAMES, "tools/Test-ReleaseDocuments.ps1", "release/version.json"):
            (base / name).parent.mkdir(exist_ok=True)
            shutil.copyfile(ROOT / name, base / name)

        def git(*parts):
            subprocess.run(["git", "-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                            *parts], cwd=base, env=env, check=True, stdout=subprocess.DEVNULL)

        def test(label, *params, reason=None, script=gate):
            result = subprocess.run([*PS, script, *params], cwd=base, env=env, stdout=subprocess.PIPE,
                                    stderr=subprocess.STDOUT, timeout=90)
            output = result.stdout.decode(errors="replace")
            if (result.returncode == 0) != (reason is None) or (reason and reason not in output):
                raise RuntimeError(f"{label} returned {result.returncode}\n{output[-1000:]}")
            passed.append(label)

        git("init", "-q")
        git("add", "--", *NAMES)
        git("commit", "-qm", "Document fixtures")
        git("tag", "-a", TAG, "-m", TAG)
        archive = base / "fixture.zip"
        prefix = f"mihomo-kill-switch-windows-{TAG}/"

        def bundle(names=NAMES, change=None, directory=prefix):
            with zipfile.ZipFile(archive, "w") as output:
                for name in names:
                    data = (base / name).read_bytes()
                    if name == change:
                        data = bytes([data[0] ^ 1]) + data[1:]
                    output.writestr(directory + name, data)

        bundle()
        test("matching-installer-source-tag", "-Installer", installer, "-SourceArchive", archive, "-VerifyTag")
        bundle(change="README.zh-CN.md")
        test("source-drift", "-SourceArchive", archive, reason="Source ZIP document mismatch")
        bundle(names=NAMES[:2])
        test("missing-privacy", "-SourceArchive", archive, reason="Source ZIP document missing")
        bundle(names=("README.md", "PRIVACY.md"), change="PRIVACY.md", directory="")
        test("embedded-drift", "-PayloadZip", archive, "-OutputExe", base / "wrong.exe",
             reason="Installer document mismatch", script=ROOT / "installer/Build-Installer.ps1")
        for label, name, suffix, reason in (
            ("old-link", "README.md", "https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/tag/v0.0.0", "Stale project link"),
            ("old-setup", "README.zh-CN.md", "Clash-Kill-Switch-v0.0.0-win-x64-Setup.exe", "Stale installer"),
            ("old-version", "PRIVACY.md", "In v0.0.0, open Options.", "Wrong bilingual privacy version"),
            ("preview", "PRIVACY.md", "Development preview", "Pre-release wording"),
        ):
            doc = base / name
            original = doc.read_bytes()
            doc.write_bytes(original + suffix.encode())
            test(label, reason=reason)
            doc.write_bytes(original)
        with (base / "PRIVACY.md").open("ab") as f:
            f.write(b"\nChanged after tagging\n")
        test("tag-drift", "-VerifyTag", reason="Tag document mismatch")
    print(f"PASS {len(passed)} release document checks: {', '.join(passed)}")


if __name__ == "__main__":
    main()
