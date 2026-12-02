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
