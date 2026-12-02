#!/usr/bin/env python3
from pathlib import Path
import json
root=Path(__file__).resolve().parents[1]
app=json.loads((root/"AiraBrowser/AppScope/app.json5").read_text())
assert app["app"]["bundleName"]=="io.github.noregretl.clashbrowser"
assert app["app"]["versionName"]=="0.1.0"
assert app["app"]["versionCode"]==6
v=(root/"AiraBrowser/entry/src/main/ets/common/constants/AppVersionInfo.ets").read_text()
assert "APP_BUNDLE_NAME: string = 'io.github.noregretl.clashbrowser'" in v
assert "APP_ICP_FILING_NUMBER: string = ''" in v
assert (root/"licenses/AIRA-LICENSE").is_file()
assert (root/"licenses/AIRA-THIRD-PARTY-NOTICES.md").is_file()
assert (root/"ci/aira-lite-upstream.json").is_file()
print("Aira Lite source contract checks passed")
