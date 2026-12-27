"""Assemble the local release without touching the accepted installer or the working tree."""
import argparse
import hashlib
import io
import json
from pathlib import Path
import re
import shutil
import subprocess
import tarfile
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
CONFIG = ROOT / "release"
PIN = json.loads((CONFIG / "version.json").read_text("utf-8"))
VERSION = PIN["version"]
TAG = "v" + VERSION
SETUP = f"Clash-Kill-Switch-{TAG}-win-x64-Setup.exe"
SOURCE = f"mihomo-kill-switch-windows-{TAG}-source.zip"
CORE = f'Mihomo-v{PIN["core"]}-clashkill-corresponding-source.tar.gz'
CATALOG = "core-v1.json"
DOCS = ("README.md", "README.zh-CN.md", "PRIVACY.md", "installer/Recovery.md",
        "installer/使用与应急恢复.md", "core/UPDATES.md", "CHANGELOG.md")


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def digest(path):
    value = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            value.update(chunk)
    return value.hexdigest().upper()


def files():
    # Include the reviewed working tree even before the first commit of a candidate.
    names = (CONFIG / "source-files.txt").read_text("utf-8-sig").splitlines()
    require(names == sorted(set(names)), "File list must be sorted and unique")
    if (ROOT / ".git").exists():
        listing = subprocess.check_output(
            ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard"], cwd=ROOT)
        diff = set(listing.decode("utf-8").split("\0")[:-1]) ^ set(names)
        require(not diff, f"Review added or removed files before packaging: {sorted(diff)}")
    product = hashlib.sha256()
    for name in names:
        path = ROOT / name
        require(path.is_file() and path.resolve() == path and ROOT in path.resolve().parents
                and "\\" not in name and ":" not in name and ".." not in name.split("/")
                and not name.startswith("/") and not path.is_symlink(), f"Unsafe file: {name}")
        if name.startswith(("installer/", "service/", "privacy/", "core/", "formal/", "tests/", "virtual/")) or "/" not in name:
            if name in ("CHANGELOG.md", "SIGNING.md", "README.zh-CN.md", ".gitignore",
                        "installer/Recovery.md", "installer/使用与应急恢复.md", "core/UPDATES.md"):
                continue
            # Keep text checkouts portable. The installed files are also checked byte for byte.
            data = path.read_bytes()
            if path.suffix != ".ico":
                data = data.replace(b"\r\n", b"\n")
            product.update(name.encode() + b"\0" + hashlib.sha256(data).digest())
    actual = product.hexdigest().upper()
    require(actual == PIN["productTreeSha256"], f"Review candidate source tree: {actual}")
    return names


def source_zip(names):
    output = io.BytesIO()
    with zipfile.ZipFile(output, "w") as bundle:
        for name in names:
            info = zipfile.ZipInfo("mihomo-kill-switch-windows-" + TAG + "/" + name)
            info.create_system = 3
            info.external_attr = (0o100755 if name.endswith(".sh") else 0o100644) << 16
            bundle.writestr(info, (ROOT / name).read_bytes(), compress_type=zipfile.ZIP_STORED)
    return output.getvalue()


def render(path):
    text = path.read_text("utf-8-sig")
    for key, value in {"TAG": TAG, "CACHE": VERSION.replace(".", ""), "SOURCE": SOURCE,
                       "CORE_SOURCE": CORE, "SETUP": SETUP, "SHA256": PIN["installerSha256"]}.items():
        text = text.replace("@" + key + "@", value)
    require(not re.search(r"@[A-Z_]+@", text), f"Unresolved placeholder in {path}")
    if path.suffix == ".html":
        repo = "https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower"
        for asset in (SETUP, "SHA256SUMS.txt", SOURCE, CORE):
            require(f'href="{repo}/releases/download/{TAG}/{asset}"' in text, f"Missing website link {asset}")
        require(f"{repo}/blob/main/release/PRIVACY-NOTICE.md" in text, "Missing website privacy notice")
        for link in re.findall(r'(?:href|src)="([^"]+)"', text):
            if link.startswith(("https://", "/", "#", "mailto:")):
                continue
            target = link.split("?")[0]
            if target.endswith("/"):
                dest = path.parent / target / "index.html"
            elif target.startswith(("images/", "../images/")):
                dest = ROOT / "docs/images" / Path(target).name
            else:
                dest = path.parent / target
            require(dest.is_file(), "Missing website asset " + target)
    return text.encode()


def assemble(args):
    require(re.fullmatch(r"\d+\.\d+\.\d+", VERSION) and re.fullmatch(r"\d+\.\d+\.\d+", PIN["core"]),
            "Expected numeric versions")
    names = files()
    out = args.output.resolve()
    require(out != ROOT and ROOT not in out.parents, "Use a separate output directory")
    dist = out / "dist"
    inputs = {SETUP: "installerSha256", CORE: "coreSourceSha256", CATALOG: "catalogSha256"}
    paths = {file: (dist / file if args.verify else args.catalog if file == CATALOG else args.candidate / file)
             for file in inputs}
    for file, key in inputs.items():
        require(digest(paths[file]) == PIN[key], "Wrong pinned input " + file)
    patch = f'Mihomo-v{PIN["core"]}-interlock.patch'
    with tarfile.open(paths[CORE], "r|gz") as archive:
        for member in archive:
            if member.name == patch:
                require(member.isfile() and archive.extractfile(member).read() == (ROOT / "core" / patch).read_bytes(),
                        "Mismatched interlock patch")
                break
        else:
            raise ValueError("Missing interlock patch")
    if not args.verify:
        dist.mkdir(parents=True, exist_ok=False)
        for file, original in paths.items():
            shutil.copyfile(original, dist / file)
            require(digest(dist / file) == PIN[inputs[file]], "Input changed during staging " + file)
    expected = {f"dist/{item}" for item in paths}

    def emit(file, data):
        expected.add(file)
        target = out / file
        if args.verify:
            require(target.read_bytes() == data, "Content mismatch " + file)
        else:
            target.parent.mkdir(parents=True, exist_ok=True)
            with target.open("xb") as stream:
                stream.write(data)

    emit("dist/" + SOURCE, source_zip(names))
    sums = "".join(f"{digest(dist / file)}  {file}\n" for file in sorted([*inputs, SOURCE]))
    emit("dist/SHA256SUMS.txt", sums.encode("ascii"))
    notes = render(CONFIG / "notes.md")
    url = f"https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/{TAG}/"
    for item in (SETUP, SOURCE, CORE, "SHA256SUMS.txt"):
        require((url + item).encode() in notes, "Missing release notes link " + item)
    require(PIN["installerSha256"].encode() in notes, "Release notes digest mismatch")
    emit("release-notes.md", notes)
    for name in DOCS:
        emit("docs/" + name, (ROOT / name).read_bytes())
    for name in names:
        if name.startswith("release/site/"):
            path = ROOT / name
            emit(name[len("release/"):], render(path) if path.suffix == ".html" else path.read_bytes())
        if name.startswith("docs/images/"):
            emit(name.replace("docs/", "site/", 1), (ROOT / name).read_bytes())
    emit("site/core-v1.json", (dist / CATALOG).read_bytes())
    emit("site/.nojekyll", b"")
    actual = set()
    for path in out.rglob("*"):
        require(path.resolve() == path and not path.is_symlink(), f"Unexpected link {path}")
        if not path.is_dir():
            actual.add(path.relative_to(out).as_posix())
    require(actual == expected, f"Unexpected distribution contents: {sorted(actual ^ expected)}")
    print(f"PASS {TAG} source snapshot ({len(names)} files), core sources, site, notes and public documents")


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--output", type=Path, required=True)
    cli.add_argument("--candidate", type=Path)
    cli.add_argument("--catalog", type=Path)
    cli.add_argument("--verify", action="store_true")
    options = cli.parse_args()
    if not options.verify and (not options.candidate or not options.catalog or options.output.exists()):
        cli.error("Provide --candidate, --catalog and a NEW directory for --output")
    if options.verify:
        assemble(options)
    else:
        destination = options.output.resolve()
        require(ROOT not in destination.parents, "Use a separate output directory")
        destination.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(prefix="clashkill-", dir=destination.parent) as scratch:
            options.output = Path(scratch) / "complete"
            assemble(options)
            options.output.rename(destination)

