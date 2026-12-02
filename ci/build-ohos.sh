#!/usr/bin/env bash
set -euo pipefail

command -v python3 >/dev/null || {
  echo "ERROR: Python 3 is required for HarmonyOS JSON5 branding configuration." >&2
  exit 127
}
python3 --version
flutter --version
# Single version source shared by pubspec, app UI and the packed HAP.
version="$(sed -nE 's/^version: ([0-9]+\.[0-9]+\.[0-9]+\+[0-9]+)$/\1/p' pubspec.yaml)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+\+[1-9][0-9]*$ ]]
version_name="${version%+*}"
version_code="${version##*+}"
sdk_version="$(jq -er '.data.platformVersion' "$DEVECO_SDK_HOME/default/sdk-pkg.json")"
test "$sdk_version" = "26.0.0"

if [[ ! -d ohos ]]; then
  flutter create --no-pub --platforms=ohos --project-name=clashbrowser --org io.github.noregretl .
fi

# Use one source asset for the HarmonyOS app, launcher and splash icon.
icon_source=assets/icons/clashbrowser.png
test -s "$icon_source"
mkdir -p ohos/AppScope/resources/base/media ohos/entry/src/main/resources/base/media
install -m 0644 "$icon_source" ohos/AppScope/resources/base/media/app_icon.png
install -m 0644 "$icon_source" ohos/entry/src/main/resources/base/media/icon.png
install -m 0644 "$icon_source" ohos/entry/src/main/resources/base/media/icon_startwindow.png
python3 ci/configure-ohos-branding.py ohos/AppScope/app.json5 ohos/entry/src/main/module.json5

profile=ohos/build-profile.json5
if ! grep -q '"compileSdkVersion"' "$profile"; then
  # Template is JSON5; preserve trailing commas and comments.
  export COMPILE_SDK_VERSION="$sdk_version"
  perl -0pi -e 's{("compatibleSdkVersion"\s*:\s*"[^"]*",)}{"compileSdkVersion": "$ENV{COMPILE_SDK_VERSION}",\n        $1}g' "$profile"
fi
grep -Eq '"compileSdkVersion"\s*:\s*"26\.0\.0"' "$profile"

# Stable application identity; no signing material or network configuration.
perl -0pi -e 's/("bundleName"\s*:\s*")[^"]*(")/$1io.github.noregretl.clashbrowser$2/' ohos/AppScope/app.json5
grep -F '"io.github.noregretl.clashbrowser"' ohos/AppScope/app.json5

if [[ "${CLASHBROWSER_EMBED_OHOS:-0}" == 1 ]]; then
  mkdir -p ohos/entry/libs/arm64-v8a
  install -m 0644 sdk-input/libclash.so ohos/entry/libs/arm64-v8a/libclash.so
fi

if [[ "${CLASHBROWSER_EMBED_OHOS:-0}" == 1 ]]; then
  module=ohos/entry/src/main/module.json5
  # ArkClash's pinned socket.go uses OH_NetConn_GetDefaultNet before
  # each outbound connect; system_dns.go also queries network properties.
  # Both require GET_NETWORK_INFO (system_grant, normal level).
  for perm in ohos.permission.INTERNET ohos.permission.GET_NETWORK_INFO; do
    if ! grep -Fq "\"$perm\"" "$module"; then
      if grep -Eq '"requestPermissions"\s*:' "$module"; then
        PERMISSION="$perm" perl -0pi -e 's/("requestPermissions"\s*:\s*\[)/$1\n      {"name":"$ENV{PERMISSION}"},/' "$module"
      else
        PERMISSION="$perm" perl -0pi -e 's/("module"\s*:\s*\{)/$1\n    "requestPermissions":[{"name":"$ENV{PERMISSION}"}],/' "$module"
      fi
    fi
    grep -F "\"$perm\"" "$module"
  done
  # Official HAP packer compression, not a binary transform or protocol cut.
  # Opt-in for the phone-download candidate; default remains uncompressed.
  if [[ "${CLASHBROWSER_OHOS_COMPRESS_NATIVE:-0}" == 1 ]]; then
    # The frozen Go SDK is already stripped by its own build. Do not
    # let Hvigor rewrite its bytes; HAP compression must be lossless.
    # The targeted exclusion did not preserve the SDK in the previous
    # build. Disable Hvigor strip entirely for this unsigned test variant;
    # a false strip flag with an empty rule set strips no libraries.
    entry_profile=ohos/entry/build-profile.json5
    if grep -Eq '"nativeLib"[[:space:]]*:' "$entry_profile"; then
      echo "Unexpected nativeLib configuration; inspect before merging strip settings" >&2
      exit 1
    fi
    grep -Eq '"buildOption"[[:space:]]*:[[:space:]]*\{' "$entry_profile"
    perl -0pi -e 's{("buildOption"\s*:\s*\{)}{$1\n    "nativeLib": {"debugSymbol": {"strip": false, "exclude": []}},}' "$entry_profile"
    grep -F '"debugSymbol": {"strip": false, "exclude": []}' "$entry_profile"
    cmp sdk-input/libclash.so ohos/entry/libs/arm64-v8a/libclash.so
    for key in compressNativeLibs extractNativeLibs; do
      if grep -Eq "\"$key\"[[:space:]]*:" "$module"; then
        KEY="$key" perl -0pi -e 's/("\Q$ENV{KEY}\E"\s*:\s*)(?:true|false)/${1}true/g' "$module"
      else
        KEY="$key" perl -0pi -e 's/("module"\s*:\s*\{)/$1\n    "$ENV{KEY}": true,/' "$module"
      fi
      grep -Eq "\"$key\"[[:space:]]*:[[:space:]]*true" "$module"
    done
  fi
  ets=ohos/entry/src/main/ets
  cp native/ohos/BrowserPlugin.ets "$ets/entryability/"
  cp native/ohos/ohos_view.dart.in lib/core/ohos_view.dart
  entry="$ets/entryability/EntryAbility.ets"
  # Inject the host UIAbility context for user-triggered system update links.
  if grep -Fq 'new BrowserPlugin()' "$entry"; then
    perl -0pi -e 's/new BrowserPlugin\(\)/new BrowserPlugin(this.context)/g' "$entry"
  fi
  if ! grep -Fq 'new BrowserPlugin(this.context)' "$entry"; then
    grep -Fq 'GeneratedPluginRegistrant.registerWith(flutterEngine)' "$entry"
    perl -0pi -e 's/\A/import { BrowserPlugin } from ".\/BrowserPlugin";\n/; s/(GeneratedPluginRegistrant\.registerWith\(flutterEngine\));?/$1;\n    this.addPlugin(new BrowserPlugin(this.context));/' "$entry"
  fi
  grep -Fq 'new BrowserPlugin(this.context)' "$entry"
fi
rm -f analysis_options.yaml
flutter pub get
if [[ "${CLASHBROWSER_SKIP_FLUTTER_CHECKS:-0}" != 1 ]]; then
  flutter analyze --no-pub lib test
  flutter test --no-pub
else
  echo "Flutter analysis and tests were completed by the fast-check job."
fi
# When embedded CI has no explicit override, compile both variants in the
# same generated project/container and reuse the native library and Pub graph.
# Explicit true/false remains a single-variant local build.
build_mode="${CLASHBROWSER_OHOS_BUILD_MODE:-debug}"
case "$build_mode" in debug|release) ;; *) echo "Invalid OHOS build mode" >&2; exit 2 ;; esac
experimental_js="${CLASHBROWSER_OHOS_EXPERIMENTAL_JS:-auto}"
case "$experimental_js" in auto|true|false) ;; *) echo "Invalid experimental JS flag" >&2; exit 2 ;; esac
shopt -s nullglob
build_variant() {
  local flag="$1"
  flutter build hap --no-pub "--$build_mode" --no-codesign --target-platform=ohos-arm64 \
    --dart-define="CLASHBROWSER_OHOS_EXPERIMENTAL_JS=$flag" \
    --build-name="$version_name" --build-number="$version_code" \
    --dart-define="CLASHBROWSER_VERSION=$version"
  haps=(build/ohos/hap/*-unsigned.hap)
  [[ "${#haps[@]}" -eq 1 ]]
  test -s "${haps[0]}"
  unzip -tq "${haps[0]}"
  zip_entries="$(unzip -Z1 "${haps[0]}")"
  grep -Eq '(^|/)resources/base/media/app_icon\.png$' <<< "$zip_entries"
  grep -Eq '(^|/)resources/base/media/icon\.png$' <<< "$zip_entries"
  grep -Eq '(^|/)resources/base/media/icon_startwindow\.png$' <<< "$zip_entries"
  echo "HAP version verified: $version"
  # Check the actual packed permission manifest, not just the input template.
  if [[ "${CLASHBROWSER_EMBED_OHOS:-0}" == 1 ]]; then
    unzip -p "${haps[0]}" module.json | jq -e '[.module.requestPermissions[].name] | (index("ohos.permission.INTERNET") != null and index("ohos.permission.GET_NETWORK_INFO") != null)'
    echo "HAP network permissions verified"
  fi
  ls -lh "${haps[0]}"
  # Print exact size and digests for diagnostics; the independent
  # workflow integrity gate must still pass before any upload.
  if [[ "${CLASHBROWSER_OHOS_COMPRESS_NATIVE:-0}" == 1 ]]; then
    stat -c 'HAP bytes: %s' "${haps[0]}"
    sha256sum "${haps[0]}" sdk-input/libclash.so
    unzip -p "${haps[0]}" libs/arm64-v8a/libclash.so | sha256sum
    # Locate the exact transformation instead of guessing from file sizes.
    (cd sdk-input && sha256sum -c SHA256SUMS)
    echo "Effective module and project build profiles:"
    cat ohos/entry/build-profile.json5 ohos/build-profile.json5
    echo "Staged and intermediate libclash.so digests:"
    find ohos/entry build/ohos -type f -name libclash.so -exec sha256sum {} +
    (
      temp_dir="$(mktemp -d)"
      trap 'rm -rf "$temp_dir"' EXIT
      unzip -p "${haps[0]}" libs/arm64-v8a/libclash.so > "$temp_dir/libclash.so"
      if ! cmp -s sdk-input/libclash.so "$temp_dir/libclash.so"; then
        echo "SDK/HAP core bytes differ; recording ELF metadata for diagnosis"
        if command -v readelf >/dev/null; then
          readelf -W -h -l -S sdk-input/libclash.so > "$temp_dir/source.txt"
          readelf -W -h -l -S "$temp_dir/libclash.so" > "$temp_dir/packed.txt"
          diff -u "$temp_dir/source.txt" "$temp_dir/packed.txt" || true
        fi
      fi
    )
  fi
}
if [[ "$experimental_js" == auto && "${CLASHBROWSER_EMBED_OHOS:-0}" == 1 ]]; then
  build_variant false
  baseline="${haps[0]}"
  mkdir -p dist/native-app
  # The SDK container runs as root; the runner must be able to attach
  # baseline HAP and provenance after the container exits.
  if [[ "$(id -u)" == 0 ]]; then
    chown --reference=. dist dist/native-app
  fi
  saved="$(mktemp)"
  trap 'rm -f "$saved"' EXIT
  cp "$baseline" "$saved"
  build_variant true
  cp "${haps[0]}" dist/native-app/clashbrowser-experimental-js.hap
  # Verify the second variant independently; it must not overwrite baseline.
  unzip -Z1 dist/native-app/clashbrowser-experimental-js.hap > dist/native-app/experimental-hap-list.txt
  grep -E '(^|/)libclash\.so$' dist/native-app/experimental-hap-list.txt
  cp "$saved" "$baseline"
  unzip -tq "$baseline"
  sha256sum "$baseline" dist/native-app/clashbrowser-experimental-js.hap
  # Reject identical outputs (e.g. tool ignored the Dart flag).
  if cmp -s "$saved" dist/native-app/clashbrowser-experimental-js.hap; then
    echo "Experimental and static HAPs are identical" >&2; exit 1
  fi
else
  [[ "$experimental_js" != auto ]] || experimental_js=false
  build_variant "$experimental_js"
fi
 <<< "$zip_entries"
  grep -Eq '(^|/)resources/base/media/icon\.png --arg name "$version_name" --argjson code "$version_code" \
    '.app.versionName == $name and .app.versionCode == $code'
  echo "HAP version verified: $version"
  # Check the actual packed permission manifest, not just the input template.
  if [[ "${CLASHBROWSER_EMBED_OHOS:-0}" == 1 ]]; then
    unzip -p "${haps[0]}" module.json | jq -e '[.module.requestPermissions[].name] | (index("ohos.permission.INTERNET") != null and index("ohos.permission.GET_NETWORK_INFO") != null)'
    echo "HAP network permissions verified"
  fi
  ls -lh "${haps[0]}"
  # Print exact size and digests for diagnostics; the independent
  # workflow integrity gate must still pass before any upload.
  if [[ "${CLASHBROWSER_OHOS_COMPRESS_NATIVE:-0}" == 1 ]]; then
    stat -c 'HAP bytes: %s' "${haps[0]}"
    sha256sum "${haps[0]}" sdk-input/libclash.so
    unzip -p "${haps[0]}" libs/arm64-v8a/libclash.so | sha256sum
    # Locate the exact transformation instead of guessing from file sizes.
    (cd sdk-input && sha256sum -c SHA256SUMS)
    echo "Effective module and project build profiles:"
    cat ohos/entry/build-profile.json5 ohos/build-profile.json5
    echo "Staged and intermediate libclash.so digests:"
    find ohos/entry build/ohos -type f -name libclash.so -exec sha256sum {} +
    (
      temp_dir="$(mktemp -d)"
      trap 'rm -rf "$temp_dir"' EXIT
      unzip -p "${haps[0]}" libs/arm64-v8a/libclash.so > "$temp_dir/libclash.so"
      if ! cmp -s sdk-input/libclash.so "$temp_dir/libclash.so"; then
        echo "SDK/HAP core bytes differ; recording ELF metadata for diagnosis"
        if command -v readelf >/dev/null; then
          readelf -W -h -l -S sdk-input/libclash.so > "$temp_dir/source.txt"
          readelf -W -h -l -S "$temp_dir/libclash.so" > "$temp_dir/packed.txt"
          diff -u "$temp_dir/source.txt" "$temp_dir/packed.txt" || true
        fi
      fi
    )
  fi
}
if [[ "$experimental_js" == auto && "${CLASHBROWSER_EMBED_OHOS:-0}" == 1 ]]; then
  build_variant false
  baseline="${haps[0]}"
  mkdir -p dist/native-app
  # The SDK container runs as root; the runner must be able to attach
  # baseline HAP and provenance after the container exits.
  if [[ "$(id -u)" == 0 ]]; then
    chown --reference=. dist dist/native-app
  fi
  saved="$(mktemp)"
  trap 'rm -f "$saved"' EXIT
  cp "$baseline" "$saved"
  build_variant true
  cp "${haps[0]}" dist/native-app/clashbrowser-experimental-js.hap
  # Verify the second variant independently; it must not overwrite baseline.
  unzip -Z1 dist/native-app/clashbrowser-experimental-js.hap > dist/native-app/experimental-hap-list.txt
  grep -E '(^|/)libclash\.so$' dist/native-app/experimental-hap-list.txt
  cp "$saved" "$baseline"
  unzip -tq "$baseline"
  sha256sum "$baseline" dist/native-app/clashbrowser-experimental-js.hap
  # Reject identical outputs (e.g. tool ignored the Dart flag).
  if cmp -s "$saved" dist/native-app/clashbrowser-experimental-js.hap; then
    echo "Experimental and static HAPs are identical" >&2; exit 1
  fi
else
  [[ "$experimental_js" != auto ]] || experimental_js=false
  build_variant "$experimental_js"
fi
 <<< "$zip_entries"
  grep -Eq '(^|/)resources/base/media/icon_startwindow\.png --arg name "$version_name" --argjson code "$version_code" \
    '.app.versionName == $name and .app.versionCode == $code'
  echo "HAP version verified: $version"
  # Check the actual packed permission manifest, not just the input template.
  if [[ "${CLASHBROWSER_EMBED_OHOS:-0}" == 1 ]]; then
    unzip -p "${haps[0]}" module.json | jq -e '[.module.requestPermissions[].name] | (index("ohos.permission.INTERNET") != null and index("ohos.permission.GET_NETWORK_INFO") != null)'
    echo "HAP network permissions verified"
  fi
  ls -lh "${haps[0]}"
  # Print exact size and digests for diagnostics; the independent
  # workflow integrity gate must still pass before any upload.
  if [[ "${CLASHBROWSER_OHOS_COMPRESS_NATIVE:-0}" == 1 ]]; then
    stat -c 'HAP bytes: %s' "${haps[0]}"
    sha256sum "${haps[0]}" sdk-input/libclash.so
    unzip -p "${haps[0]}" libs/arm64-v8a/libclash.so | sha256sum
    # Locate the exact transformation instead of guessing from file sizes.
    (cd sdk-input && sha256sum -c SHA256SUMS)
    echo "Effective module and project build profiles:"
    cat ohos/entry/build-profile.json5 ohos/build-profile.json5
    echo "Staged and intermediate libclash.so digests:"
    find ohos/entry build/ohos -type f -name libclash.so -exec sha256sum {} +
    (
      temp_dir="$(mktemp -d)"
      trap 'rm -rf "$temp_dir"' EXIT
      unzip -p "${haps[0]}" libs/arm64-v8a/libclash.so > "$temp_dir/libclash.so"
      if ! cmp -s sdk-input/libclash.so "$temp_dir/libclash.so"; then
        echo "SDK/HAP core bytes differ; recording ELF metadata for diagnosis"
        if command -v readelf >/dev/null; then
          readelf -W -h -l -S sdk-input/libclash.so > "$temp_dir/source.txt"
          readelf -W -h -l -S "$temp_dir/libclash.so" > "$temp_dir/packed.txt"
          diff -u "$temp_dir/source.txt" "$temp_dir/packed.txt" || true
        fi
      fi
    )
  fi
}
if [[ "$experimental_js" == auto && "${CLASHBROWSER_EMBED_OHOS:-0}" == 1 ]]; then
  build_variant false
  baseline="${haps[0]}"
  mkdir -p dist/native-app
  # The SDK container runs as root; the runner must be able to attach
  # baseline HAP and provenance after the container exits.
  if [[ "$(id -u)" == 0 ]]; then
    chown --reference=. dist dist/native-app
  fi
  saved="$(mktemp)"
  trap 'rm -f "$saved"' EXIT
  cp "$baseline" "$saved"
  build_variant true
  cp "${haps[0]}" dist/native-app/clashbrowser-experimental-js.hap
  # Verify the second variant independently; it must not overwrite baseline.
  unzip -Z1 dist/native-app/clashbrowser-experimental-js.hap > dist/native-app/experimental-hap-list.txt
  grep -E '(^|/)libclash\.so$' dist/native-app/experimental-hap-list.txt
  cp "$saved" "$baseline"
  unzip -tq "$baseline"
  sha256sum "$baseline" dist/native-app/clashbrowser-experimental-js.hap
  # Reject identical outputs (e.g. tool ignored the Dart flag).
  if cmp -s "$saved" dist/native-app/clashbrowser-experimental-js.hap; then
    echo "Experimental and static HAPs are identical" >&2; exit 1
  fi
else
  [[ "$experimental_js" != auto ]] || experimental_js=false
  build_variant "$experimental_js"
fi
 <<< "$zip_entries"
  unzip -p "${haps[0]}" module.json | jq -e --arg name "$version_name" --argjson code "$version_code" \
    '.app.versionName == $name and .app.versionCode == $code'
  echo "HAP version verified: $version"
  # Check the actual packed permission manifest, not just the input template.
  if [[ "${CLASHBROWSER_EMBED_OHOS:-0}" == 1 ]]; then
    unzip -p "${haps[0]}" module.json | jq -e '[.module.requestPermissions[].name] | (index("ohos.permission.INTERNET") != null and index("ohos.permission.GET_NETWORK_INFO") != null)'
    echo "HAP network permissions verified"
  fi
  ls -lh "${haps[0]}"
  # Print exact size and digests for diagnostics; the independent
  # workflow integrity gate must still pass before any upload.
  if [[ "${CLASHBROWSER_OHOS_COMPRESS_NATIVE:-0}" == 1 ]]; then
    stat -c 'HAP bytes: %s' "${haps[0]}"
    sha256sum "${haps[0]}" sdk-input/libclash.so
    unzip -p "${haps[0]}" libs/arm64-v8a/libclash.so | sha256sum
    # Locate the exact transformation instead of guessing from file sizes.
    (cd sdk-input && sha256sum -c SHA256SUMS)
    echo "Effective module and project build profiles:"
    cat ohos/entry/build-profile.json5 ohos/build-profile.json5
    echo "Staged and intermediate libclash.so digests:"
    find ohos/entry build/ohos -type f -name libclash.so -exec sha256sum {} +
    (
      temp_dir="$(mktemp -d)"
      trap 'rm -rf "$temp_dir"' EXIT
      unzip -p "${haps[0]}" libs/arm64-v8a/libclash.so > "$temp_dir/libclash.so"
      if ! cmp -s sdk-input/libclash.so "$temp_dir/libclash.so"; then
        echo "SDK/HAP core bytes differ; recording ELF metadata for diagnosis"
        if command -v readelf >/dev/null; then
          readelf -W -h -l -S sdk-input/libclash.so > "$temp_dir/source.txt"
          readelf -W -h -l -S "$temp_dir/libclash.so" > "$temp_dir/packed.txt"
          diff -u "$temp_dir/source.txt" "$temp_dir/packed.txt" || true
        fi
      fi
    )
  fi
}
if [[ "$experimental_js" == auto && "${CLASHBROWSER_EMBED_OHOS:-0}" == 1 ]]; then
  build_variant false
  baseline="${haps[0]}"
  mkdir -p dist/native-app
  # The SDK container runs as root; the runner must be able to attach
  # baseline HAP and provenance after the container exits.
  if [[ "$(id -u)" == 0 ]]; then
    chown --reference=. dist dist/native-app
  fi
  saved="$(mktemp)"
  trap 'rm -f "$saved"' EXIT
  cp "$baseline" "$saved"
  build_variant true
  cp "${haps[0]}" dist/native-app/clashbrowser-experimental-js.hap
  # Verify the second variant independently; it must not overwrite baseline.
  unzip -Z1 dist/native-app/clashbrowser-experimental-js.hap > dist/native-app/experimental-hap-list.txt
  grep -E '(^|/)libclash\.so$' dist/native-app/experimental-hap-list.txt
  cp "$saved" "$baseline"
  unzip -tq "$baseline"
  sha256sum "$baseline" dist/native-app/clashbrowser-experimental-js.hap
  # Reject identical outputs (e.g. tool ignored the Dart flag).
  if cmp -s "$saved" dist/native-app/clashbrowser-experimental-js.hap; then
    echo "Experimental and static HAPs are identical" >&2; exit 1
  fi
else
  [[ "$experimental_js" != auto ]] || experimental_js=false
  build_variant "$experimental_js"
fi
