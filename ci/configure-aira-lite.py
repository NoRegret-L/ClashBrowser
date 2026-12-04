#!/usr/bin/env python3
from __future__ import annotations
import re, shutil
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
APP=ROOT/"AiraBrowser"
BUNDLE="io.github.noregretl.clashbrowser"
NAME="ClashBrowser"
VERSION="0.1.4"
CODE=10
def replace_once(path, pattern, replacement, label):
    source=path.read_text(encoding="utf-8")
    updated,count=re.subn(pattern,replacement,source,count=1,flags=re.MULTILINE)
    if count != 1: raise SystemExit("Expected one "+label+" in "+str(path))
    path.write_text(updated,encoding="utf-8")
def main():
    app=APP/"AppScope/app.json5"
    replace_once(app,r'("bundleName"\s*:\s*")[^"]*(")',r'\g<1>'+BUNDLE+r'\g<2>',"bundleName")
    replace_once(app,r'("vendor"\s*:\s*")[^"]*(")',r'\g<1>NoRegret-L\g<2>',"vendor")
    replace_once(app,r'("versionCode"\s*:\s*)\d+',r'\g<1>'+str(CODE),"versionCode")
    replace_once(app,r'("versionName"\s*:\s*")[^"]*(")',r'\g<1>'+VERSION+r'\g<2>',"versionName")
    version=APP/"entry/src/main/ets/common/constants/AppVersionInfo.ets"
    source=version.read_text(encoding="utf-8")
    patterns=[
      (r"APP_PREVIEW_VERSION_NAME:\s*string\s*=\s*'[^']*'","APP_PREVIEW_VERSION_NAME: string = '"+VERSION+"'"),
      (r"APP_PREVIEW_VERSION_CODE:\s*number\s*=\s*\d+","APP_PREVIEW_VERSION_CODE: number = "+str(CODE)),
      (r"APP_BUNDLE_NAME:\s*string\s*=\s*'[^']*'","APP_BUNDLE_NAME: string = '"+BUNDLE+"'"),
      (r"APP_ICP_FILING_NUMBER:\s*string\s*=\s*'[^']*'","APP_ICP_FILING_NUMBER: string = ''"),
      (r"APP_ICP_FILING_QUERY_URL:\s*string\s*=\s*'[^']*'","APP_ICP_FILING_QUERY_URL: string = ''")
    ]
    for pattern,replacement in patterns:
        source,count=re.subn(pattern,replacement,source,count=1)
        if count != 1: raise SystemExit("Missing version metadata: "+pattern)
    version.write_text(source,encoding="utf-8")
    build=ROOT/"scripts/build-aira-browser.sh"
    source=build.read_text(encoding="utf-8")
    source=source.replace('COMMUNITY_BUNDLE_NAME="org.aira.browser"','COMMUNITY_BUNDLE_NAME="'+BUNDLE+'"',1)
    source=source.replace('COMMUNITY_APP_NAME="Aira"','COMMUNITY_APP_NAME="'+NAME+'"',1)
    dollar=chr(36)
    old='if [ "'+dollar+'{DISTRIBUTION}" != "community" ] ||\n       [ "'+dollar+'{BUILD_VARIANT}" != "default" ] ||\n       [ "'+dollar+'{BUILD_PACKAGE_FORMAT}" != "hap" ] ||\n       [ "'+dollar+'{SKIP_INSTALL:-0}" != "1" ]; then'
    new='if [ "'+dollar+'{DISTRIBUTION}" != "community" ] ||\n       [ "'+dollar+'{BUILD_PACKAGE_FORMAT}" != "hap" ] ||\n       [ "'+dollar+'{SKIP_INSTALL:-0}" != "1" ]; then'
    if old not in source: raise SystemExit("Unsigned build guard not found")
    source=source.replace(old,new,1)
    if 'COMMUNITY_BUNDLE_NAME="'+BUNDLE+'"' not in source: raise SystemExit("Bundle identity patch failed")
    build.write_text(source,encoding="utf-8")
    icon=ROOT/"assets/icons/clashbrowser.png"
    if not icon.is_file(): raise SystemExit("Original ClashBrowser icon missing")
    targets=[APP/"foreground.png",APP/"startIcon.png",APP/"aboutlogo.png",APP/"aboutlogodark.png",APP/"aboutlogolight.png",APP/"AppScope/resources/base/media/foreground.png",APP/"entry/src/main/resources/base/media/foreground.png",APP/"entry/src/main/resources/dark/media/foreground.png"]
    for target in targets:
        if target.exists(): shutil.copy2(icon,target)
    for base in [APP/"AppScope/resources",APP/"entry/src/main/resources"]:
        if not base.exists(): continue
        for file in base.rglob("string.json"):
            text=file.read_text(encoding="utf-8")
            text=re.sub(r'("name"\s*:\s*"app_name"\s*,\s*"value"\s*:\s*")[^"]*(")',r'\g<1>'+NAME+r'\g<2>',text)
            file.write_text(text,encoding="utf-8")
    print("Configured ClashBrowser "+VERSION+"+"+str(CODE)+" ("+BUNDLE+")")
if __name__=="__main__": main()
