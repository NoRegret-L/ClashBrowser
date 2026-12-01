#!/usr/bin/env python3
"""Create a frozen Alpha review bundle, never a public release."""
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tarfile
import urllib.request
import zipfile

spec=importlib.util.spec_from_file_location("supplement",Path(__file__).with_name("supplement-evidence.py"))
sup=importlib.util.module_from_spec(spec); spec.loader.exec_module(sup)
audit=sup.audit
def require(ok,msg): audit.require(ok,msg)
def digest(p): return audit.digest(p)
def write(p,d): p.write_text(json.dumps(d,sort_keys=True,indent=2)+"\n")
def run(args,cwd,env=None): subprocess.run(args,cwd=cwd,env=env,check=True)
def extract_tar(path,dest):
    dest.mkdir(parents=True,exist_ok=True)
    with tarfile.open(path) as t: t.extractall(dest,filter="data")
def copy_member(z,name,path):
    path.parent.mkdir(parents=True,exist_ok=True)
    with z.open(name) as src,path.open("wb") as dst: shutil.copyfileobj(src,dst)
def tree(root):
    require(root.is_dir(),"Missing tree "+str(root))
    return {p.relative_to(root).as_posix():digest(p) for p in sorted(root.rglob("*")) if p.is_file() and not p.is_symlink()}
def diff(a,b):
    return {"removed":sorted(a.keys()-b.keys()),"added":sorted(b.keys()-a.keys()),"changed":sorted(k for k in a.keys()&b.keys() if a[k]!=b[k])}
def exact(a,b,label):
    d=diff(tree(a),tree(b))
    require(not any(d.values()),"Replay mismatch "+label+": "+str(d))
    return d
def module_name(p):
    m=re.search(r"(?m)^module\s+(\S+)",(p/"go.mod").read_text())
    require(m is not None,"Missing module identity")
    return m.group(1).strip('"')
def root_licenses(p):
    return [{"file":q.name,"sha256":digest(q)} for q in sorted(p.iterdir()) if q.is_file() and audit.notice_name(q.name)]

def main():
    require(os.environ["GITHUB_REPOSITORY"]==audit.REPO,"Wrong repository")
    root=Path(sys.argv[1]).resolve(); root.mkdir(parents=True,exist_ok=False)
    report=root/"candidate"; report.mkdir()
    (report/"PUBLICATION-HOLD.txt").write_text("ALPHA REVIEW CANDIDATE ONLY. NOT AUTHORIZED FOR PUBLIC DISTRIBUTION. HTTPS-only static mode; HTTP/LAN/localhost and experimental JS deferred. Full license/corresponding-source and physical-device security review outstanding.\n")
    # Previous archive verification checks pinned outer SHA and all inner files.
    audit.download(root,"preserved",audit.ARCHIVES["preserved"])
    audit.download(root,"reconstructed",audit.ARCHIVES["reconstructed"])
    linked=sup.fetch(root,"linked.zip",15446698298,"alpha-linked-source-evidence","b46295cc8a1fae5193ae026aa6ba325d2294c5dc43438ee8b0fb4e6d2cce941b",46564739326,"89bfe5e2e413ae4779493fad615623b76aed9b31")
    inventory=sup.fetch(root,"inventory.zip",15446386950,"alpha-dependency-license-inventory","2dd73bf8b36149222381979d5aa48977c5cd24d8e2646d23181512949c33dab2",46563176527,"80a0bdd60a82f6c0fd76e2966a9e3a8852f96242")
    src=root/"reconstructed/source"; original=root/"preserved/original-artifacts"
    with zipfile.ZipFile(linked) as z:
        graph=json.loads(z.read("linked-source-match.json"))
        for member in z.infolist():
            if member.is_dir(): continue
            p=audit.safe_path(member.filename)
            copy_member(z,member.filename,report/"evidence/linked"/p)
    audit.verify_manifest(report/"evidence/linked")
    with zipfile.ZipFile(inventory) as z:
        inv=json.loads(z.read("license-inventory.json"))
        for member in z.infolist():
            if member.is_dir(): continue
            copy_member(z,member.filename,report/"evidence/inventory"/audit.safe_path(member.filename))
    audit.verify_manifest(report/"evidence/inventory")
    # Restore exact original project and upstream sources for independent replay.
    replay=root/"replay"
    extract_tar(root/"preserved/exact-build-source.tar.gz",replay)
    recon=root/"recon"
    extract_tar(src/"patched-upstreams.tar.gz",recon)
    modcache=root/"private-modcache"
    extract_tar(src/"go-module-downloads.tar.gz",modcache)
    env=dict(os.environ,GOWORK="off",GOTOOLCHAIN="local",GOMODCACHE=str(modcache),GOPATH=str(root/"gopath"),GOPROXY="off")
    for platform,folder in [("android","android"),("harmonyos","arkclash"),("ios","apple")]:
        with zipfile.ZipFile(original/f"mihomo-{platform}-sdk-experimental.zip") as z:
            p=root/(platform+"-upstream.tar.gz"); copy_member(z,"upstream-source.tar.gz",p)
            extract_tar(p,replay/"vendor"/folder)
    # Reapply original exact pinned overlay scripts without network module downloads.
    for platform in ["android","harmonyos","ios"]:
        run(["bash","ci/install-loopback.sh",platform],replay,env)
    ohos=replay/"vendor/arkclash"; patched=ohos/".toolchain/patched-arm64-v8a"; patched.mkdir(parents=True)
    core=ohos/"core"
    shutil.copy2(core/"go.mod",patched/"go.mod"); shutil.copy2(core/"go.sum",patched/"go.sum")
    run(["go","mod","download","github.com/metacubex/gvisor"],core,env)
    gvisor=subprocess.check_output(["go","list","-m","-f","{{.Dir}}","github.com/metacubex/gvisor"],cwd=core,env=env,text=True).strip()
    shutil.copytree(gvisor,patched/"gvisor")
    run(["chmod","-R","u+w",str(patched/"gvisor")],core)
    with (ohos/"scripts/gvisor-fdbased.patch").open("rb") as f:
        subprocess.run(["patch","-s","-p1","-d",str(patched/"gvisor")],stdin=f,check=True)
    run(["bash",str(ohos/"scripts/prepare-mihomo.sh"),str(patched/"mihomo")],core,env)
    run(["bash",str(ohos/"scripts/prepare-tailscale.sh"),str(patched/"tailscale"),str(patched/"go.mod")],core,env)
    # The 15 independent replacement roots map to 39 actual binary records.
    records={}; counts=0
    for build in graph["actual_linked_targets"]:
        target=build["target"]
        for dep in build["dependencies"]:
            if dep["evidence"]!="local-replacement-review": continue
            counts+=1; path=dep["replacement"][0]
            if target.startswith("android-"):
                require(path.endswith("/vendor/android/src/main/jni/core/.clashbrowser-mihomo"),"Unexpected Android replacement")
                rel="vendor/android/src/main/jni/core/.clashbrowser-mihomo"
            elif target.startswith("harmonyos-"):
                marker="/vendor/arkclash/.toolchain/patched-arm64-v8a/"
                require(marker in path and path.split(marker)[-1] in {"gvisor","mihomo","tailscale"},"Unexpected OHOS replacement")
                rel="vendor/arkclash/.toolchain/patched-arm64-v8a/"+path.split(marker)[-1]
            else:
                require(target.startswith("ios-") and path.startswith("../../"),"Unexpected iOS replacement")
                suffix=path[6:].rstrip("/")
                if suffix: require(suffix.startswith("third_party/") and len(Path(suffix).parts)==2,"Unexpected iOS path")
                rel="vendor/apple"+("/"+suffix if suffix else "")
            a,b=replay/rel,recon/rel
            require(module_name(b)==dep["module"] and module_name(a)==dep["module"],"Replacement module identity mismatch")
            if rel not in records:
                d=diff(tree(a),tree(b))
                if rel=="vendor/apple":
                    # Reconstruction go mod download can extend go.sum, which
                    # is a dependency-record difference, not source-code drift.
                    require(not d["added"] and not d["removed"] and set(d["changed"]) <= {"go.sum","bind/clash/go.sum"},"iOS overlay replay drift "+str(d))
                else: require(not any(d.values()),"Replacement source replay mismatch "+rel+" "+str(d))
                records[rel]={"module":dep["module"],"version":dep["version"],"files":len(tree(b)),"source_manifest_sha256":hashlib.sha256(json.dumps(tree(b),sort_keys=True,separators=(",",":")).encode()).hexdigest(),"license_files":root_licenses(b),"replay_diff":d,"targets":[]}
                require(records[rel]["license_files"],"No identified replacement notice")
            records[rel]["targets"].append(target)
    require(counts==39 and len(records)==15,"Wrong replacement scope")
    write(report/"evidence/local-replacement-review.json",{"status":"replay compared to reconstructed sources; not original build-directory attestation","linked_records":counts,"roots":records})
    print("Verified 39 linked records in 15 roots; only iOS go.sum record differences permitted")
    # Pinned QuickJS source acquisition and exact upstream visibility patch.
    quick=subprocess.check_output(["bash",str(ohos/"scripts/prepare-quickjs.sh")],cwd=ohos,env=env,text=True).strip()
    quickpath=Path(quick); require(quickpath.is_dir() and quickpath.is_relative_to(ohos/".toolchain"),"Unexpected QuickJS path")
    require((quickpath/"quickjs.h").is_file() and 'visibility("hidden")' in (quickpath/"quickjs.h").read_text(),"QuickJS patch absent")
    (report/"source").mkdir()
    with tarfile.open(report/"source/quickjs-patched-source.tar.gz","w:gz") as t: t.add(quickpath,arcname="quickjs")
    print("QuickJS pinned source and patch verified")
    # Copy exact original app binaries only; never select experimental JS HAP.
    binaries=report/"binaries"; binaries.mkdir()
    selections=[("android","app-debug.apk"),("harmonyos","entry-default-unsigned.hap"),("ios","ios-unsigned.zip")]
    app_records=[]
    native=report/"evidence/native";native.mkdir()
    for platform,name in selections:
        with zipfile.ZipFile(original/f"clashbrowser-native-probe-{platform}.zip") as z:
            require(z.namelist().count(name)==1,"Expected exact app artifact")
            copy_member(z,name,binaries/name)
        with zipfile.ZipFile(binaries/name) as app:
            require(app.testzip() is None,"Corrupt app archive")
            members=app.namelist()
            write(native/(platform+"-archive-files.json"),members)
            for member in app.infolist():
                if member.is_dir():continue
                if (platform=="android" and member.filename.startswith("META-INF/") and member.filename.endswith(".version")) or (platform=="harmonyos" and Path(member.filename).name in {"module.json","pack.info","oh-package.json5","oh-package-lock.json5"}) or (platform=="ios" and member.filename.endswith("/Info.plist")):
                    copy_member(app,member.filename,native/platform/audit.safe_path(member.filename))
            if platform=="android":
                require(app.read("META-INF/androidx.webkit_webkit.version").decode().strip()=="1.14.0","AndroidX WebKit version evidence mismatch")
            app_records.append({"platform":platform,"file":name,"sha256":digest(binaries/name),"size":(binaries/name).stat().st_size})
    # Preserve actual sources of versioned linked modules plus originals for
    # local patched modules. Do not copy test-only or unrelated module ZIPs.
    identities=set()
    for b in graph["actual_linked_targets"]:
        for d in b["dependencies"]:
            r=d.get("replacement")
            if d["evidence"]=="sum-match":
                identities.add((r[0]+"@"+r[1]) if r else (d["module"]+"@"+d["version"]))
            elif d["module"]!="github.com/ProjectClash/Clash":
                identities.add(d["module"]+"@"+d["version"])
    require("github.com/RyuaNerin/testingutil@v0.1.0" not in identities,"Unlicensed test helper must not be selected")
    archive_paths={m["module"]:m["archive"] for m in inv["modules"]}
    selected={archive_paths[i].removesuffix(".zip") for i in identities if i in archive_paths}
    included=sorted(i for i in identities if i in archive_paths)
    # iOS vendored replacements are in the patched-upstream archive, so a
    # module ZIP for those local replacements may not exist.
    require(all((d.get("replacement",[d["module"],d["version"]])[0]+"@"+d.get("replacement",[d["module"],d["version"]])[1]) in included for b in graph["actual_linked_targets"] for d in b["dependencies"] if d["evidence"]=="sum-match"),"Missing linked versioned source")
    with tarfile.open(src/"go-module-downloads.tar.gz","r|*") as source, tarfile.open(report/"source/linked-go-module-sources.tar.gz","w:gz") as dest:
        for m in source:
            if m.isfile() and any(m.name==p+s for p in selected for s in (".zip",".ziphash",".mod",".info")):
                dest.addfile(m,source.extractfile(m))
    write(report/"evidence/selected-go-module-sources.json",{"included":included,"local_only_without_module_zip":sorted(identities-set(included)),"excluded_unlicensed_test_helper":"github.com/RyuaNerin/testingutil@v0.1.0"})
    for p in [root/"preserved/exact-build-source.tar.gz",src/"patched-upstreams.tar.gz"]:
        shutil.copy2(p,report/"source"/p.name)
    with zipfile.ZipFile(original/"clashbrowser-builtin-rules.zip") as z:
        for m in z.infolist():
            if not m.is_dir():copy_member(z,m.filename,report/"source/rules"/audit.safe_path(m.filename))
    shutil.copytree("release/licenses",report/"licenses")
    shutil.copy2("LICENSE",report/"LICENSE");shutil.copy2("NOTICE",report/"NOTICE")
    shutil.copy2("release/native-source-pins.json",native/"native-source-pins.json")
    # Actual Gradle/OHPM lockfiles were not preserved. Fetch the exact declared
    # WebKit POM and published source jar, not a newly resolved dependency graph.
    base="https://dl.google.com/dl/android/maven2/androidx/webkit/webkit/1.14.0/"
    for name in ["webkit-1.14.0.pom","webkit-1.14.0-sources.jar"]:
        with urllib.request.urlopen(base+name,timeout=60) as response,(native/name).open("wb") as f:
            shutil.copyfileobj(response,f)
    write(report/"candidate-manifest.json",{"status":"PUBLICATION_HOLD","binary_source_sha":"105d3683545c55e651201e0d3d52dbb934ba6ce0","native_ci":46556719280,"apps":app_records,"replacement_roots":len(records),"linked_replacement_records":counts,"unverified":["full resolved Gradle/OHPM locks","complete engine/native dependencies and licenses","original private patched-build directory identity","full corresponding source review","device security and signing"],"excluded":["experimental-JS HAP","unlicensed testingutil v0.1.0 source ZIP"],"release_allowed":False})
    (report/"INSTALL-AND-LIMITATIONS.md").write_text("# Alpha review candidate\n\nDo not publish before review approval. Android is a debug-signed APK, not a production release. HarmonyOS static HAP and iOS Runner.app ZIP are unsigned; signing/provisioning is required. iOS ZIP is not an IPA. No verified production isolation claim. HTTP, LAN, localhost and experimental JavaScript remain disabled in this candidate. Source and notice records are evidence for GPLv3 review, not a complete license attestation.\n")
    allfiles=sorted(p for p in report.rglob("*") if p.is_file())
    (report/"SHA256SUMS").write_text("".join(f"{digest(p)}  {p.relative_to(report)}\n" for p in allfiles))
    print("Review candidate assembled:",len(app_records),"original binaries;",len(records),"replayed local roots; publication HOLD")

if __name__=="__main__": main()
