#!/usr/bin/env python3
"""Review already archived Alpha evidence; no rebuild or publication."""
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import unittest
import zipfile

REPO = "NoRegret-L/ClashBrowser"
RUN = 46561986391
SHA = "ef9b929d4b426e3d02eeec334aca73e827d42f05"
ARCHIVES = {
    "preserved": (15445703221, "alpha-frozen-build-evidence", "24531c3f471e6bf1776c97c50a05730db1f7f543eccfca5b744aa6c29681f17c"),
    "reconstructed": (15445768290, "alpha-corresponding-source-review", "752fe19bdf044f4330aebf26da574cc82d30a6bf58ae61ca3ad9394663a28e56"),
}

def require(ok, reason):
    if not ok:
        raise ValueError(reason)

def digest(path):
    with path.open("rb") as file:
        return hashlib.file_digest(file, "sha256").hexdigest()

def safe_path(name):
    p = PurePosixPath(name)
    require(name and not p.is_absolute() and ".." not in p.parts and "\\" not in name, "Unsafe path: " + name)
    return p

def verify_manifest(root):
    manifest = root / "SHA256SUMS"
    expected = {}
    for line in manifest.read_text().splitlines():
        sha, sep, name = line.partition("  ")
        require(sep and re.fullmatch("[a-f0-9]{64}", sha), "Malformed checksum")
        p = safe_path(name)
        require(p not in expected and p != PurePosixPath("SHA256SUMS"), "Duplicate or self-referential manifest path")
        expected[p] = sha
    actual = {PurePosixPath(p.relative_to(root).as_posix()) for p in root.rglob("*") if p.is_file() and p != manifest}
    require(actual == set(expected), "Manifest file set mismatch")
    for p, sha in expected.items():
        require(digest(root / p) == sha, "Checksum mismatch: " + str(p))
    return len(expected)

def download(root, folder, item):
    aid, name, sha = item
    meta = json.loads(subprocess.check_output(["gh", "api", f"repos/{REPO}/actions/artifacts/{aid}"]))
    require(meta["name"] == name and not meta["expired"] and meta["digest"] == "sha256:" + sha, "Archive metadata mismatch")
    require(meta["workflow_run"]["id"] == RUN and meta["workflow_run"]["head_sha"] == SHA, "Archive provenance mismatch")
    path = root / (folder + ".zip")
    with path.open("wb") as file:
        subprocess.run(["gh", "api", f"repos/{REPO}/actions/artifacts/{aid}/zip"], stdout=file, check=True)
    require(digest(path) == sha, "Outer archive checksum mismatch")
    target = root / folder
    target.mkdir()
    with zipfile.ZipFile(path) as archive:
        for member in archive.infolist():
            p = safe_path(member.filename)
            if member.is_dir():
                (target / p).mkdir(parents=True, exist_ok=True)
            else:
                dest = target / p
                dest.parent.mkdir(parents=True, exist_ok=True)
                with archive.open(member) as src, dest.open("xb") as dst:
                    shutil.copyfileobj(src, dst)
    count = verify_manifest(target)
    path.unlink()
    return {"artifact_id": aid, "sha256": sha, "verified_files": count}

def notice_name(path):
    name = PurePosixPath(path).name.lower()
    if name.endswith((".go", ".py", ".c", ".cc", ".cpp", ".h", ".hpp", ".rs", ".js", ".ts", ".dart", ".java", ".kt", ".swift", ".m", ".mm")):
        return False
    return bool(re.match(r"^(?:licen[cs]es?|copying|notices?|copyrights?|unlicen[cs]e|third[-_]?party[-_]?notices?|mit[-_]licen[cs]e)(?:$|[._-])", name))

class Inventory:
    def __init__(self, root):
        self.root = root
        self.texts = root / "notice-originals"
        self.texts.mkdir()
        self.entries = []
        self.modules = []
    def add(self, source, path, data):
        sha = hashlib.sha256(data).hexdigest()
        target = self.texts / sha
        if not target.exists():
            target.write_bytes(data)
        self.entries.append({"source": source, "path": path, "sha256": sha, "size": len(data)})
    def zip_notices(self, archive, source):
        count = 0
        for info in archive.infolist():
            if not info.is_dir() and notice_name(info.filename):
                self.add(source, info.filename, archive.read(info))
                count += 1
        return count
    def tar_notices(self, path, source):
        with tarfile.open(path, "r|*") as archive:
            for member in archive:
                if member.isfile() and notice_name(member.name):
                    self.add(source, member.name, archive.extractfile(member).read())
    def go_modules(self, path, work):
        with tarfile.open(path, "r|*") as archive:
            for member in archive:
                if not member.isfile() or not member.name.endswith(".zip"):
                    continue
                # One ZIP at a time; never extract untrusted archive paths.
                tmp = work / "module.zip"
                with archive.extractfile(member) as src, tmp.open("wb") as dst:
                    shutil.copyfileobj(src, dst)
                with zipfile.ZipFile(tmp) as module:
                    # Go module paths contain slashes: find actual root using
                    # the version separator rather than the first path segment.
                    candidates = set()
                    for n in module.namelist():
                        m = re.match(r"^(.+?@v[^/]+)/", n)
                        if m:
                            candidates.add(m.group(1))
                    identity = next(iter(candidates)) if len(candidates) == 1 else member.name
                    count = self.zip_notices(module, identity)
                    root_notice = any(not i.is_dir() and i.filename.startswith(identity + "/") and "/" not in i.filename[len(identity)+1:] and notice_name(i.filename) for i in module.infolist())
                    self.modules.append({"module": identity, "archive": member.name, "sha256": digest(tmp), "notice_files": count, "root_notice": root_notice})
                tmp.unlink()

def linked_build_info(preserved, report, work):
    files = preserved / "original-artifacts"
    records = []
    def record(label, archive, member):
        path = work / "linked-core"
        with archive.open(member) as src, path.open("wb") as dst:
            shutil.copyfileobj(src, dst)
        result = subprocess.run(["go", "version", "-m", str(path)], capture_output=True, text=True)
        (report / (label + "-go-build-info.txt")).write_text(result.stdout + result.stderr)
        deps = []
        for line in result.stdout.splitlines():
            fields = line.strip().split("\t")
            if len(fields) >= 3 and fields[0] == "dep":
                deps.append({"module": fields[1], "version": fields[2]})
            elif fields and fields[0] == "=>" and deps:
                deps[-1]["replacement"] = fields[1:]
        records.append({"target": label, "binary_sha256": digest(path), "build_info_available": result.returncode == 0 and bool(deps), "dependencies": deps})
        path.unlink()
    with zipfile.ZipFile(files / "mihomo-android-sdk-experimental.zip") as outer:
        aars = [n for n in outer.namelist() if n.endswith(".aar")]
        require(len(aars) == 1, "Expected one Android AAR")
        aar = work / "android.aar"
        with outer.open(aars[0]) as src, aar.open("wb") as dst:
            shutil.copyfileobj(src, dst)
        with zipfile.ZipFile(aar) as inner:
            for abi in ["arm64-v8a", "armeabi-v7a", "x86_64"]:
                record("android-" + abi, inner, f"jni/{abi}/libclash.so")
    with zipfile.ZipFile(files / "mihomo-harmonyos-sdk-experimental.zip") as outer:
        record("harmonyos-arm64", outer, "libclash.so")
    return records

def application_notices(inv, preserved, work):
    files = preserved / "original-artifacts"
    for platform, extension in [("android", ".apk"), ("harmonyos", ".hap"), ("ios", ".zip")]:
        with zipfile.ZipFile(files / f"clashbrowser-native-probe-{platform}.zip") as outer:
            for member in outer.infolist():
                name = PurePosixPath(member.filename).name
                if notice_name(name) and not member.is_dir():
                    inv.add(platform + "-outer-artifact", member.filename, outer.read(member))
                if member.is_dir() or not name.endswith(extension):
                    continue
                # Experimental HAP remains an audit input only, not a release asset.
                tmp = work / "app.zip"
                with outer.open(member) as src, tmp.open("wb") as dst:
                    shutil.copyfileobj(src, dst)
                with zipfile.ZipFile(tmp) as inner:
                    inv.zip_notices(inner, platform + ":" + member.filename)
                tmp.unlink()

def main():
    require(os.environ["GITHUB_REPOSITORY"] == REPO, "Wrong repository")
    root = Path(sys.argv[1]).resolve()
    root.mkdir(parents=True, exist_ok=False)
    report = root / "report"
    report.mkdir()
    integrity = {folder: download(root, folder, item) for folder, item in ARCHIVES.items()}
    source = root / "reconstructed"
    inv = Inventory(report)
    inv.tar_notices(source / "source/patched-upstreams.tar.gz", "patched-upstreams")
    inv.go_modules(source / "source/go-module-downloads.tar.gz", root)
    for path in sorted((source / "pub").glob("*.tar.gz")):
        inv.tar_notices(path, path.name)
    for path in sorted((root / "preserved/licenses").glob("*")):
        if path.is_file():
            inv.add("pinned-upstream", path.name, path.read_bytes())
    actual = linked_build_info(root / "preserved", report, root)
    module_map = {m["module"]: m for m in inv.modules}
    for build in actual:
        for dep in build["dependencies"]:
            # Local replacement paths need independent patch/source review.
            replacement = dep.get("replacement")
            if replacement and (len(replacement) < 2 or not replacement[1].startswith("v")):
                dep["review"] = "local replacement: verify exact build source"
                continue
            name, version = replacement[:2] if replacement else (dep["module"], dep["version"])
            match = module_map.get(name + "@" + version)
            dep["review"] = "module source found" if match and match["root_notice"] else ("source found; root notice not identified" if match else "source not matched")
    application_notices(inv, root / "preserved", root)
    missing = [m for m in inv.modules if not m["root_notice"]]
    data = {"status": "PUBLICATION_HOLD", "integrity": integrity, "module_count": len(inv.modules), "notice_file_count": len(inv.entries), "modules_without_identified_root_notice": missing, "modules": inv.modules, "actual_linked_build_info": actual, "notices": inv.entries}
    (report / "license-inventory.json").write_text(json.dumps(data, sort_keys=True, indent=2) + "\n")
    (report / "REVIEW-HOLD.md").write_text(
        "# Alpha audit — not publication authorization\n\n"
        f"Verified previous archives: {len(integrity)}. Indexed {len(inv.modules)} reconstructed Go source modules and {len(inv.entries)} original notice files. "
        f"{len(missing)} module archives lack an identified root notice (manual review required; not proof of missing licensing).\n\n"
        "Actual ELF linked build metadata is recorded per Android ABI and HarmonyOS; local replacement paths still require comparison to the original build. "
        "iOS static SDK build graph, exact Pub/Gradle/OHPM locks, engine/C/C++ notices, QuickJS/toolchain and target-specific license compatibility remain outstanding. "
        "Notice inventory is not a license classifier or legal sign-off. Original archives remain preserved; no binary is newly published.\n")
    allfiles = sorted(p for p in report.rglob("*") if p.is_file())
    (report / "SHA256SUMS").write_text("".join(f"{digest(p)}  {p.relative_to(report)}\n" for p in allfiles))
    print(f"Verified archived evidence; {len(inv.modules)} modules, {len(inv.entries)} notices, {len(missing)} root-notice reviews outstanding.")

class Tests(unittest.TestCase):
    def test_manifest_and_tamper(self):
        with tempfile.TemporaryDirectory() as d:
            p = Path(d)
            (p / "data").write_bytes(b"original")
            (p / "SHA256SUMS").write_text(digest(p/"data") + "  data\n")
            self.assertEqual(verify_manifest(p), 1)
            (p / "data").write_bytes(b"changed")
            with self.assertRaises(ValueError):
                verify_manifest(p)
    def test_paths(self):
        for name in ["/absolute", "../outside", "a/../../b", "a\\b"]:
            with self.assertRaises(ValueError):
                safe_path(name)
    def test_notices(self):
        for name in ["LICENSE", "a/COPYING.LESSER", "NOTICE.txt", "assets/flutter_assets/NOTICES.Z", "MIT-LICENSE", "LICENSE-APACHE", "COPYRIGHTS", "THIRD_PARTY_NOTICES.txt", "LICENSE.MIT"]:
            self.assertTrue(notice_name(name))
        for name in ["license_parser.go", "license_helper.py", "notice_generator.dart", "copyright.c", "readme.md"]:
            self.assertFalse(notice_name(name))

if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        unittest.main(argv=[sys.argv[0]])
    else:
        main()
