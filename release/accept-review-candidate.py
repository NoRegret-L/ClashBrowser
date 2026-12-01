#!/usr/bin/env python3
"""Independently verify the frozen review candidate. Never publish binaries."""
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import shutil
import sys
import tarfile
import zipfile

spec=importlib.util.spec_from_file_location("supplement",Path(__file__).with_name("supplement-evidence.py"))
sup=importlib.util.module_from_spec(spec); spec.loader.exec_module(sup)
audit=sup.audit
require=audit.require
digest=audit.digest
def load(p):return json.loads(p.read_text())
def save(p,d):p.write_text(json.dumps(d,indent=2,sort_keys=True)+"\n")
def stream_sha(f):return hashlib.file_digest(f,"sha256").hexdigest()
def extract(path,dest):
    dest.mkdir()
    with zipfile.ZipFile(path) as z:
        for m in z.infolist():
            p=dest/audit.safe_path(m.filename)
            if m.is_dir():p.mkdir(parents=True,exist_ok=True);continue
            p.parent.mkdir(parents=True,exist_ok=True)
            with z.open(m) as src,p.open("xb") as out:shutil.copyfileobj(src,out)
    return audit.verify_manifest(dest)
def main():
    require(os.environ["GITHUB_REPOSITORY"]==audit.REPO,"Wrong repository")
    root=Path(sys.argv[1]).resolve();root.mkdir(parents=True)
    report=root/"report";report.mkdir()
    candidate=sup.fetch(root,"candidate.zip",15448786015,"alpha-review-candidate-PUBLICATION-HOLD","ae61aed28f6aad59e36b311f8cefe7b39bc7926c7667af05d718df9da9554e72",46566499092,"bfc5cb81b54853515358eff5547599143504e5fe")
    c=root/"candidate";count=extract(candidate,c)
    candidate.unlink()
    original=audit.download(root,"preserved",audit.ARCHIVES["preserved"])
    reconstructed=audit.download(root,"reconstructed",audit.ARCHIVES["reconstructed"])
    manifest=load(c/"candidate-manifest.json")
    require(manifest["status"]=="PUBLICATION_HOLD" and manifest["release_allowed"] is False,"Hold missing")
    require(manifest["binary_source_sha"]=="105d3683545c55e651201e0d3d52dbb934ba6ce0" and manifest["native_ci"]==46556719280,"Wrong candidate source")
    expected={"android":"app-debug.apk","harmonyos":"entry-default-unsigned.hap","ios":"ios-unsigned.zip"}
    require({x["platform"]:x["file"] for x in manifest["apps"]}==expected and len(manifest["apps"])==3,"Unexpected candidate apps")
    require({p.name for p in (c/"binaries").iterdir()}==set(expected.values()),"Unexpected binary file")
    apps=[]
    for app in manifest["apps"]:
        platform,name=app["platform"],app["file"]
        p=c/"binaries"/name
        sha=digest(p)
        require(sha==app["sha256"] and p.stat().st_size==app["size"],"Application manifest mismatch")
        with zipfile.ZipFile(root/"preserved/original-artifacts"/f"clashbrowser-native-probe-{platform}.zip") as z:
            require(z.namelist().count(name)==1,"Original binary ambiguity")
            with z.open(name) as f:require(stream_sha(f)==sha,"Original binary changed")
        with zipfile.ZipFile(p) as z:
            require(z.testzip() is None,"Invalid binary archive")
            names=z.namelist()
            if platform=="android":
                require(z.read("META-INF/androidx.webkit_webkit.version").decode().strip()=="1.14.0","WebKit mismatch")
                for abi in ["arm64-v8a","armeabi-v7a","x86_64"]:
                    for lib in ["libclash.so","libmihomo-jni.so"]:
                        require(f"lib/{abi}/{lib}" in names,"Missing Android ABI library")
            elif platform=="harmonyos":
                require(any(x.endswith("/libclash.so") for x in names),"Missing OHOS core")
            else:require("Runner.app/Runner" in names,"Missing iOS app executable")
        apps.append(app)
        print(platform,name,app["size"],sha)
    for name,src in [("exact-build-source.tar.gz",root/"preserved/exact-build-source.tar.gz"),("patched-upstreams.tar.gz",root/"reconstructed/source/patched-upstreams.tar.gz")]:
        require(digest(c/"source"/name)==digest(src),"Original source archive changed")
    # Independent coverage of every archived local replacement root, using the
    # original patch replay report and the actual reconstructed source bytes.
    local=load(c/"evidence/local-replacement-review.json")
    require(local["linked_records"]==39 and len(local["roots"])==15,"Wrong local scope")
    with tarfile.open(c/"source/patched-upstreams.tar.gz","r|*") as t:
        source_hashes={}
        for m in t:
            if m.isfile():
                with t.extractfile(m) as f:source_hashes[m.name]=stream_sha(f)
    for path,row in local["roots"].items():
        prefix=path+"/"
        actual={k[len(prefix):]:v for k,v in source_hashes.items() if k.startswith(prefix)}
        require(len(actual)==row["files"],"Local file count mismatch "+path)
        require(hashlib.sha256(json.dumps(actual,sort_keys=True,separators=(",",":")).encode()).hexdigest()==row["source_manifest_sha256"],"Local source tree digest mismatch "+path)
        require(row["license_files"],"No local license evidence")
        for lic in row["license_files"]:require(actual.get(lic["file"])==lic["sha256"],"Local license digest mismatch")
        diff=row["replay_diff"]
        require(not diff["removed"] and not diff["added"] and (not diff["changed"] or (path=="vendor/apple" and set(diff["changed"])<={"go.sum","bind/clash/go.sum"})),"Unexpected replay difference")
    require(sum(len(r["targets"]) for r in local["roots"].values())==39,"Local linked record count mismatch")
    # Recheck all filtered module ZIP contents against independently indexed
    # original Go module archives; check linked h1 values, not only names.
    inv=load(c/"evidence/inventory/license-inventory.json")
    graph=load(c/"evidence/linked/linked-source-match.json")
    selection=load(c/"evidence/selected-go-module-sources.json")
    modules={m["module"]:m for m in inv["modules"]}
    allowed={modules[i]["archive"]:i for i in selection["included"]}
    require("github.com/RyuaNerin/testingutil@v0.1.0" not in selection["included"],"Unlicensed old test helper included")
    actual_zips={};ziphash={}
    with tarfile.open(c/"source/linked-go-module-sources.tar.gz","r|*") as t:
        seen=set()
        for m in t:
            if not m.isfile():continue
            require(m.name not in seen,"Duplicate module archive member");seen.add(m.name)
            with t.extractfile(m) as f:
                if m.name.endswith(".zip"):
                    require(m.name in allowed,"Unexpected source module "+m.name)
                    identity=allowed[m.name]
                    actual_zips[identity]=stream_sha(f)
                    require(actual_zips[identity]==modules[identity]["sha256"],"Module ZIP byte mismatch")
                elif m.name.endswith(".ziphash"):ziphash[m.name.removesuffix(".ziphash")+".zip"]=f.read().decode().strip()
    require(set(actual_zips)==set(selection["included"]),"Selected source coverage mismatch")
    linked_count=0;local_count=0
    for target in graph["actual_linked_targets"]:
        for d in target["dependencies"]:
            if d["evidence"]=="local-replacement-review":local_count+=1;continue
            require(d["evidence"]=="sum-match","Unmatched versioned linked source")
            r=d.get("replacement")
            identity=r[0]+"@"+r[1] if r else d["module"]+"@"+d["version"]
            h=r[2] if r else d["sum"]
            require(identity in actual_zips and ziphash.get(modules[identity]["archive"])==h,"Linked source h1 mismatch")
            linked_count+=1
    require(linked_count==753 and local_count==39,"Wrong linked coverage")
    # All original notice bytes from prior inventory must still be present.
    for n in inv["notices"]:
        p=c/"evidence/inventory/notice-originals"/n["sha256"]
        require(p.is_file() and digest(p)==n["sha256"],"Notice bytes missing")
    require((c/"LICENSE").read_bytes()==Path("LICENSE").read_bytes(),"Project GPL text mismatch")
    require((c/"NOTICE").read_bytes()==Path("NOTICE").read_bytes(),"Project NOTICE mismatch")
    licenses=[]
    for p in sorted(Path("release/licenses").rglob("*")):
        if p.is_file():
            q=c/"licenses"/p.relative_to("release/licenses")
            require(q.is_file() and digest(p)==digest(q),"Pinned license evidence missing")
            licenses.append(p.relative_to("release/licenses").as_posix())
    require(len(licenses)>=16,"Incomplete principal license evidence")
    # Verify actual packaged QuickJS source license/header, without treating a
    # tar hash as independent evidence of the original build directory.
    quick={}
    with tarfile.open(c/"source/quickjs-patched-source.tar.gz","r|*") as t:
        for m in t:
            if m.isfile() and (Path(m.name).name=="quickjs.h" or audit.notice_name(m.name)):
                quick[m.name]=t.extractfile(m).read()
    require(any('visibility("hidden")' in v.decode(errors="replace") for k,v in quick.items() if k.endswith("/quickjs.h")),"QuickJS patch missing")
    require(any(audit.notice_name(k) for k in quick),"QuickJS notice absent")
    save(report/"acceptance.json",{"status":"TECHNICAL_ACCEPTANCE_PASS_PUBLICATION_HOLD","release_allowed":False,"candidate_artifact_id":15448786015,"candidate_sha256":"ae61aed28f6aad59e36b311f8cefe7b39bc7926c7667af05d718df9da9554e72","verified_files":count,"apps":apps,"local_roots":15,"local_records":39,"versioned_linked_records":linked_count,"distinct_module_archives":len(actual_zips),"notice_records":len(inv["notices"]),"pinned_license_files":licenses,"quickjs_notice_files":sorted(k for k in quick if audit.notice_name(k)),"remaining_holds":manifest["unverified"],"original_evidence":original,"reconstructed_evidence":reconstructed})
    shutil.copy2(c/"candidate-manifest.json",report/"candidate-manifest.json")
    shutil.copy2(c/"SHA256SUMS",report/"candidate-SHA256SUMS")
    shutil.copy2(c/"INSTALL-AND-LIMITATIONS.md",report/"INSTALL-AND-LIMITATIONS.md")
    (report/"REVIEW.md").write_text("# Technical candidate acceptance\n\nAll three application archives match original verified binaries. Candidate file manifest, preserved original sources, 753 linked versioned Go records, 39 local replacement records, 15 local roots and original notice bytes checked. No experimental HAP distributed in binary set. Publication remains on hold: original build-directory identity and complete native/engine dependency records, dependency license review, corresponding-source sufficiency and device security/signing. No release action.\n")
    print("Technical acceptance PASS; publication HOLD;",count,"files;",len(actual_zips),"distinct linked source module archives;",len(licenses),"pinned license files;",len(inv["notices"]),"notice records")
if __name__=="__main__":main()
