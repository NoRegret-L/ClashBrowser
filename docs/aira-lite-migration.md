# Aira Lite migration

## Selected architecture

- Browser shell: Aira ArkTS + ArkUI + ArkWeb.
- Pinned upstream: mason173/aira-browser, commit c72a559d6a8d90f437316565d630c31a87a33fa8.
- App identity: io.github.noregretl.clashbrowser, retained from ClashBrowser's HarmonyOS package.
- Proxy engine: existing ClashBrowser Mihomo ARM64 local HTTP listener; no VPN, TUN or system proxy.
- Browser proxy: Aira ArkWebAppProxyService / ProxyController.
- Authentication: Aira HttpAuthCredentialPolicyService, extended to accept runtime-scoped Mihomo credentials.
- Release: unsigned HAP, HarmonyOS API 26, ARM64.

## Migration sequence

1. Import pinned browser source, license, notices and original ClashBrowser branding.
2. Build a baseline unsigned HAP and inspect module identity, permissions, ABI and package contents.
3. Add NAPI bridge for the existing libclash.so. Keep blocking Go calls off the ArkTS UI thread.
4. Move subscription YAML parsing and validation to the native boundary. Never pass arbitrary subscription top-level settings directly to Mihomo.
5. Add secure subscription URL persistence and runtime-only proxy credentials.
6. Start Mihomo on 127.0.0.1, verify listener readiness, apply ArkWeb ProxyController, then release remote navigation.
7. On startup, proxy-apply or shutdown uncertainty, keep remote navigation blocked. Never fall back to direct access.
8. Trim unneeded Aira features only after measuring the baseline HAP and proving feature dependencies.

## CI efficiency

- Run source contracts and whitespace checks before SDK provisioning.
- Build only ARM64 for the HarmonyOS phone target.
- Cache pinned SDK, Cargo/Rust and OHPM inputs by content hashes.
- Reuse unchanged verified native SDK artifacts; do not rebuild Mihomo when only ArkTS UI changes.
- Verify HAP archive, bundle name, API permissions, native ELF architecture, SHA-256 and source/license provenance.

## Risks

- Aira's ArkWeb ProxyController is process-global; serialize apply/remove operations.
- Proxy credentials must not enter logs or persistent storage.
- The Aira base is GPL-3.0; preserve its license, third-party notices and attribution.

## Maintenance

- The Aira Lite workflow builds and publishes HarmonyOS prereleases from `main`. Existing release tags stay on their original commits.
