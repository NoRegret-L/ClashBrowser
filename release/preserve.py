#!/usr/bin/env python3
"""Preserve exact existing artifacts, never publish or approve release."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import zipfile

SHA = "105d3683545c55e651201e0d3d52dbb934ba6ce0"
NATIVE = 46556719280
FAST = 46556719287
ARTIFACTS = {
    15444026991: ("clashbrowser-native-probe-android", "6f3f0ae1f6baa0bd02671c6b0b6e070517054876e8f8eb071975b8ccac50a2f2"),
    15444586057: ("clashbrowser-native-probe-harmonyos", "660b6d5510bf33fd4b4e64c4ffd75207d7186099521df6a18109fd00844a0322"),
    15444792487: ("clashbrowser-native-probe-ios", "7c92fb8fc462ba75f70bf8a97de2b158f474e9fd624a2f731f0f6f4228cacd62"),
    15442804282: ("mihomo-android-sdk-experimental", "0bb2f2a1b774c7305c212bd6af6ab0015c6d89f5feac0695a3b167694631cb28"),
    15443962056: ("mihomo-harmonyos-sdk-experimental", "a885689575ff31be773b98cecb36f193f24d5d36800905911523d13409fdc613"),
    15445250770: ("mihomo-ios-sdk-experimental", "05d24fba53ef5de2e2731a382cc56e873a75751177903e7ccebfc5fef6096192"),
    15443672522: ("clashbrowser-builtin-rules", "87785232d4735b47dfdf4f8f9fd8deddacc394746842157e352eb0a407c762bd"),
}

def require(condition, message):
    if not condition:
        raise SystemExit(message)

def api(path):
    return json.loads(subprocess.check_output(["gh", "api", path]))

def digest(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()

def write_json(path, data):
    path.write_text(json.dumps(data, sort_keys=True, indent=2) + "\n")

def main():
    root = Path(sys.argv[1]).resolve()
    out = root / "preserved"
    out.mkdir(parents=True, exist_ok=False)
    zips = out / "original-artifacts"
    zips.mkdir()
    repo = os.environ["GITHUB_REPOSITORY"]
    require(repo == "NoRegret-L/ClashBrowser", "Unexpected repository")
    for run_id, name in [(NATIVE, "Mihomo native SDK"), (FAST, "Fast Dart feedback")]:
        run = api(f"repos/{repo}/actions/runs/{run_id}")
        require(run["head_sha"] == SHA and run["conclusion"] == "success" and run["name"] == name, "Run mismatch")
        write_json(out / f"run-{run_id}.json", run)
    jobs = api(f"repos/{repo}/actions/runs/{NATIVE}/jobs?per_page=100")["jobs"]
    require(len(jobs) == 9 and all(j["conclusion"] == "success" for j in jobs), "Incomplete native gate")
    write_json(out / "native-jobs.json", jobs)
    manifest = []
    for aid, (name, expected) in ARTIFACTS.items():
        item = api(f"repos/{repo}/actions/artifacts/{aid}")
        require(item["name"] == name and not item["expired"] and item["digest"] == "sha256:" + expected, f"Artifact metadata mismatch: {aid}")
        require(item["workflow_run"]["id"] == NATIVE and item["workflow_run"]["head_sha"] == SHA, f"Artifact run mismatch: {aid}")
        path = zips / (name + ".zip")
        # gh api follows the authenticated artifact redirect; stdout is binary.
        with path.open("wb") as f:
            subprocess.run(["gh", "api", f"repos/{repo}/actions/artifacts/{aid}/zip"], stdout=f, check=True)
        require(digest(path) == expected, f"Downloaded artifact digest mismatch: {name}")
        with zipfile.ZipFile(path) as z:
            require(z.testzip() is None, f"Corrupt ZIP: {name}")
        manifest.append({"id": aid, "name": name, "sha256": expected, "size": path.stat().st_size})
    write_json(out / "artifact-manifest.json", manifest)
    subprocess.run(["git", "archive", "--format=tar.gz", "-o", str(out / "exact-build-source.tar.gz"), SHA], check=True)
    for name in ["LICENSE", "NOTICE"]:
        shutil.copy2(name, out / name)
    shutil.copytree("release/licenses", out / "licenses")
    (out / "PUBLICATION-HOLD.txt").write_text("Audit-only original build artifacts; not a release. Corresponding-source, dependency license and device-security review remain open. Preparation license/notice do not mean the binaries were rebuilt.\n")
    files = sorted(p for p in out.rglob("*") if p.is_file())
    (out / "SHA256SUMS").write_text("".join(f"{digest(p)}  {p.relative_to(out)}\n" for p in files))
    print("Verified and preserved", len(manifest), "original artifacts from", SHA)

if __name__ == "__main__":
    main()
