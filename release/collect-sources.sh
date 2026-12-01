#!/usr/bin/env bash
set -euo pipefail
root="$(realpath "$1")"
repo="$PWD"
out="$root/reconstructed"
mkdir -p "$out"/{reports,pub,source}
work="$(mktemp -d "$RUNNER_TEMP/alpha-source.XXXXXX")"
export GOWORK=off GOTOOLCHAIN=local GOMODCACHE="$work/modcache" GOPATH="$work/gopath"
# The Go cache is intentionally read-only. Use the official cleanup command,
# scoped to the private temporary cache; never touch the shared runner cache.
cleanup() {
  cd "$repo"
  GOMODCACHE="$work/modcache" go clean -modcache
  rm -rf -- "$work"
}
trap cleanup EXIT
tar -xzf "$root/preserved/exact-build-source.tar.gz" -C "$work"
mkdir -p "$work/vendor"/{android,apple,arkclash}
printf '%s\n' 'RECONSTRUCTED evidence only. Not actual build-time dependency attestation. Public release remains on hold.' > "$out/STATUS.txt"
# Collect small direct Pub sources first, independently of Go reconstruction.
python3 "$repo/release/pub-sources.py" "$out/pub"
for platform in android ios harmonyos; do
  case "$platform" in android) folder=android;; ios) folder=apple;; harmonyos) folder=arkclash;; esac
  zip="$root/preserved/original-artifacts/mihomo-$platform-sdk-experimental.zip"
  mkdir -p "$work/sdk-$platform"
  unzip -q "$zip" -d "$work/sdk-$platform"
  (cd "$work/sdk-$platform" && sha256sum -c SHA256SUMS)
  tar -xzf "$work/sdk-$platform/upstream-source.tar.gz" -C "$work/vendor/$folder"
done
# Original ELF metadata is stronger evidence than a newly resolved graph.
for platform in android harmonyos; do
  if [[ "$platform" == android ]]; then
    aar=("$work/sdk-android/"*.aar)
    test "${#aar[@]}" = 1
    unzip -p "${aar[0]}" jni/arm64-v8a/libclash.so > "$work/android-libclash.so"
    binary="$work/android-libclash.so"
  else
    binary="$work/sdk-harmonyos/libclash.so"
  fi
  if ! go version -m "$binary" > "$out/reports/$platform-linked-build-info.txt" 2>&1; then
    echo "Build-info unavailable: $platform" >> "$out/STATUS.txt"
  fi
done
cd "$work"
bash ci/install-loopback.sh android
bash ci/install-loopback.sh harmonyos
bash ci/install-loopback.sh ios
ohos="$work/vendor/arkclash"
patched="$ohos/.toolchain/patched-arm64-v8a"
mkdir -p "$patched"
(
  cd "$ohos/core"
  cp go.mod "$patched/go.mod"; cp go.sum "$patched/go.sum"
  go mod download github.com/metacubex/gvisor
  gvisor="$(go list -m -f '{{.Dir}}' github.com/metacubex/gvisor)"
  cp -R "$gvisor" "$patched/gvisor"
  chmod -R u+w "$patched/gvisor"
  patch -s -p1 -d "$patched/gvisor" < "$ohos/scripts/gvisor-fdbased.patch"
  go mod edit -modfile "$patched/go.mod" "-replace=github.com/metacubex/gvisor=$patched/gvisor"
  bash "$ohos/scripts/prepare-mihomo.sh" "$patched/mihomo"
  go mod edit -modfile "$patched/go.mod" "-replace=github.com/metacubex/mihomo=$patched/mihomo"
  bash "$ohos/scripts/prepare-tailscale.sh" "$patched/tailscale" "$patched/go.mod"
)
collect() {
  local label="$1" module="$2"; shift 2
  (
    cd "$module"
    go mod download -json "$@" all > "$out/reports/$label-download.json"
    go list -m -json "$@" all > "$out/reports/$label-modules.json"
  )
}
collect android "$work/vendor/android/src/main/jni/core"
collect ios-root "$work/vendor/apple"
collect ios-binding "$work/vendor/apple/bind/clash"
collect harmonyos "$ohos/core" "-modfile=$patched/go.mod"
# Module archives include source and original license/notice files. Preserve all
# reconstructed overlays, including patches and module replacements.
tar -czf "$out/source/patched-upstreams.tar.gz" -C "$work" vendor
tar -czf "$out/source/go-module-downloads.tar.gz" -C "$GOMODCACHE" cache/download
python3 - "$out" <<'PY'
import hashlib, pathlib, sys
root=pathlib.Path(sys.argv[1])
files=sorted(p for p in root.rglob("*") if p.is_file() and p.name!="SHA256SUMS")
def sha(p):
    with p.open("rb") as f:
        return hashlib.file_digest(f,"sha256").hexdigest()
(root/"SHA256SUMS").write_text("".join(f"{sha(p)}  {p.relative_to(root)}\n" for p in files))
PY
echo "Reconstruction complete; exact build graph and full dependency review still required."
