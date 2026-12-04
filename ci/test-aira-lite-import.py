#!/usr/bin/env python3
from pathlib import Path
import json
import re
root=Path(__file__).resolve().parents[1]
app=json.loads((root/"AiraBrowser/AppScope/app.json5").read_text())
assert app["app"]["bundleName"]=="io.github.noregretl.clashbrowser"
assert app["app"]["versionName"]=="0.1.5"
assert app["app"]["versionCode"]==11
v=(root/"AiraBrowser/entry/src/main/ets/common/constants/AppVersionInfo.ets").read_text()
assert "APP_BUNDLE_NAME: string = 'io.github.noregretl.clashbrowser'" in v
assert "APP_ICP_FILING_NUMBER: string = ''" in v
assert (root/"licenses/AIRA-LICENSE").is_file()
assert (root/"licenses/AIRA-THIRD-PARTY-NOTICES.md").is_file()
assert (root/"ci/aira-lite-upstream.json").is_file()
entry=root/"AiraBrowser/entry"
dependencies=json.loads((entry/"oh-package.json5").read_text())["dependencies"]
profile=(entry/"build-profile.json5").read_text()
runtime_match=re.search(r'"runtimeOnly"\s*:\s*\{\s*"packages"\s*:\s*(\[[^\]]*\])', profile)
assert runtime_match, "missing runtimeOnly package configuration"
runtime=json.loads(runtime_match.group(1))
assert len(runtime)==len(set(runtime))
assert set(runtime)<=dependencies.keys(), "runtimeOnly package missing from OHPM dependencies"
assert "libaira_mihomo.so" in runtime
assert "libclash.so" not in runtime, "Go ELF is a CMake dependency, not an ArkTS package"
for package in runtime:
    if package.startswith("lib") and package.endswith(".so"):
        spec=dependencies[package]
        assert spec.startswith("file:"), package
        local=entry/spec.removeprefix("file:")
        manifest=json.loads((local/"oh-package.json5").read_text())
        assert manifest["name"]==package
        assert (local/manifest["types"]).is_file(), package
module=json.loads((entry/"src/main/module.json5").read_text())["module"]
assert module["compressNativeLibs"] is True and module["extractNativeLibs"] is True
print("Aira Lite source contract checks passed")

# Guard the first-level settings entry and actual runtime binding, not just native compilation.
settings_dir=root/"AiraBrowser/entry/src/main/ets/app/components/settings"
assert "Mihomo 代理" in (settings_dir/"SettingsNavigationScreen.ets").read_text()
center=(settings_dir/"SettingsCenterScreen.ets").read_text()
assert "intent.kind === 'open_app_proxy_quick') {\n      this.openAppProxySettings();" in center
screen=(settings_dir/"AppProxySettingsScreen.ets").read_text()
for command in ("fetchNodes", "startSelectedNode", "stop", "readSavedSubscriptionUrl"):
    assert "sharedMihomoBrowserProxyRuntime."+command+"(" in screen, command
print("Mihomo settings entry and runtime wiring verified")

# One owner for the process-wide ArkWeb proxy; legacy callbacks cannot reset it.
ets=entry/"src/main/ets"
owner=(ets/"services/proxy/MihomoBrowserProxyRuntime.ets").read_text()
legacy=(ets/"services/web/ArkWebAppProxyService.ets").read_text()
assert "webview.ProxyController.applyProxyOverride(" in owner
assert "ProxyController.removeProxyOverride(" not in legacy and "ProxyController.applyProxyOverride(" not in legacy
assert "requestRealm !== active.realm" in (ets/"services/proxy/MihomoProxySessionStore.ets").read_text()
assert "https://github.com/NoRegret-L/ClashBrowser" in (ets/"common/constants/AiraCommunityProjectLinks.ets").read_text()
assert "feature_intro_ad_block.mp4" not in (ets/"app/components/onboarding/FeatureIntroSlideVideo.ets").read_text()

assert "routingMode: 'global'" in (ets/"data/proxy/MihomoSettingsRepository.ets").read_text()
assert "sharedBrowserProxyRuntimeRefreshCoordinator.requestRefresh()" in owner
assert "private lifecycleBusy: boolean" in owner
assert not list((entry/"src/main/resources/rawfile").glob("sync_desktop_bookmark_guide*"))
