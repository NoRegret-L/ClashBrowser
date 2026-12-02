#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
UPSTREAM_REPOSITORY="mason173/aira-browser"
UPSTREAM_COMMIT="c72a559d6a8d90f437316565d630c31a87a33fa8"
TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT
if [[ -f "$ROOT/ci/aira-lite-upstream.json" && -d "$ROOT/AiraBrowser" ]]; then
  imported_commit="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["commit"])' "$ROOT/ci/aira-lite-upstream.json")"
  if [[ "$imported_commit" == "$UPSTREAM_COMMIT" ]]; then
    echo "Aira source already imported at pinned commit $UPSTREAM_COMMIT"
    exit 0
  fi
fi
git init -q "$TMP_ROOT/aira"
git -C "$TMP_ROOT/aira" remote add origin "https://github.com/$UPSTREAM_REPOSITORY.git"
git -C "$TMP_ROOT/aira" fetch --quiet --depth=1 origin "$UPSTREAM_COMMIT"
git -C "$TMP_ROOT/aira" checkout --quiet --detach FETCH_HEAD
for path in AiraBrowser scripts resources release-history.json package.json package-lock.json .node-version .nvmrc; do
  if [[ -e "$TMP_ROOT/aira/$path" ]]; then
    rm -rf "$ROOT/$path"
    cp -a "$TMP_ROOT/aira/$path" "$ROOT/$path"
  fi
done
mkdir -p "$ROOT/licenses"
cp "$TMP_ROOT/aira/LICENSE" "$ROOT/licenses/AIRA-LICENSE"
cp "$TMP_ROOT/aira/THIRD_PARTY_NOTICES.md" "$ROOT/licenses/AIRA-THIRD-PARTY-NOTICES.md"
cp "$TMP_ROOT/aira/TRADEMARKS.md" "$ROOT/licenses/AIRA-TRADEMARKS.md"
cp "$TMP_ROOT/aira/README.md" "$ROOT/licenses/AIRA-UPSTREAM-README.md"
rm -rf "$ROOT/AiraBrowser/教程截图"
python3 "$ROOT/ci/configure-aira-lite.py"
cat > "$ROOT/ci/aira-lite-upstream.json" <<EOF
{
  "repository": "$UPSTREAM_REPOSITORY",
  "commit": "$UPSTREAM_COMMIT",
  "license": "GPL-3.0",
  "importedAt": "2026-12-02"
}
EOF
cat > "$ROOT/README.md" <<'EOF'
# ClashBrowser

ClashBrowser is a HarmonyOS 7 browser built on the Aira ArkUI/ArkWeb browser foundation, with the existing ClashBrowser Mihomo application-proxy engine integrated as a local-only browser transport.

## Migration status

- Browser foundation: Aira ArkTS + ArkUI + ArkWeb, pinned upstream source.
- Application identity: io.github.noregretl.clashbrowser (preserved from the previous ClashBrowser HAP).
- Minimum target: HarmonyOS API 26.
- Distribution: unsigned Community HAP; no Aira cloud, Huawei account, or IAP credentials.
- Proxy transport: Mihomo HTTP listener bound only to 127.0.0.1; no VPN/TUN/system proxy.
- Failure policy: proxy readiness must be acknowledged before remote navigation is released.

## Build

The pinned HarmonyOS command-line toolchain is API 26. Use the CI workflow named Aira Lite migration to build and verify the unsigned ARM64 HAP. The output includes a SHA-256 manifest and source/license provenance.

## Source and license

The browser foundation is derived from mason173/aira-browser at the commit recorded in ci/aira-lite-upstream.json. The upstream is GPL-3.0; its license, third-party notices, and trademark notices are retained under licenses/. ClashBrowser modifications are marked in the affected files and migration notes.
EOF
cat >> "$ROOT/NOTICE" <<'EOF'

## Aira browser foundation

This migration branch imports the ArkTS/ArkUI/ArkWeb browser foundation from
https://github.com/mason173/aira-browser at the exact commit recorded in
ci/aira-lite-upstream.json. The upstream project is GPL-3.0. Its LICENSE,
THIRD_PARTY_NOTICES.md, and TRADEMARKS.md are retained under licenses/.
ClashBrowser changes the application identity and branding and adds the
Mihomo local-proxy integration. No Aira cloud credentials or signing material
are imported. The imported upstream source is modified; see
docs/aira-lite-migration.md and the per-file history.
EOF
echo "Imported Aira browser source at $UPSTREAM_COMMIT"
