# Browser-first experience upgrade

## User-facing behavior

- Launch opens the browser home, not subscription settings.
- The home screen provides an address/search field and common-site shortcuts.
- Search phrases become URL-encoded HTTPS Google queries; explicit non-HTTPS schemes and cleartext URLs are rejected.
- Browser settings, subscription management and routing policy are secondary destinations.
- The browser uses a compact bottom navigation bar for back, forward, home, tabs and secondary actions.

## Startup and security

The root problem was that proxy configuration owned the first screen, even though users primarily want to browse. The new shell keeps the browser home visible while the existing proxy state machine restores the saved policy and node.

Startup order remains security-first:

1. Restore routing policy.
2. Restore the encrypted subscription link and app-private subscription file.
3. Restore the exact last-used node snapshot. If none exists but a saved subscription is available, select its first node once.
4. Start the existing application-scoped core with the restored policy.
5. Persist the selected node only after a successful core start.
6. Enable external navigation only after the native proxy endpoint and ArkWeb proxy acknowledgement are ready.

A corrupt or non-persistent policy store prevents automatic startup. An unavailable secure-storage read is not treated as an empty store. The user's explicit auto-start opt-out is stored as an encrypted marker, so removing the last-node snapshot cannot accidentally trigger the first-subscription-node fallback. The opt-out remains in force through subscription refreshes until the user explicitly re-enables it. There is no direct-network fallback. Other applications are not routed through this browser proxy.

The browser home itself does not instantiate ArkWeb. The native WebView is created only when the user opens a URL, preserving the one-active-renderer design and avoiding background preconnect or hidden page loads. The existing M144 modern JavaScript mode remains an explicit opt-in menu action on builds that include the experimental security gate; static mode remains the default.

## Performance hypothesis

The primary cost was eager native renderer setup before the user had chosen a page, combined with a settings-first interaction path. Delaying renderer creation until navigation removes that startup work without creating a second WebView or weakening the native attach/ACK sequence. The existing browser history writer already coalesces overlapping mutations into one atomic drain; this change does not add timers, arbitrary queue thresholds or new dependencies.

Measure on the same HarmonyOS device, OS build, saved node and HTTPS fixture:

- cold launch to browser-home first frame;
- saved-node restore to authenticated core readiness;
- tap-to-native-view-ready and first successful page;
- peak memory before and after first navigation;
- frame timing while scrolling the home and browser toolbar.

Do not claim numerical improvement until the device measurements are recorded.

## Branding

assets/icons/clashbrowser.png is the single 128px PNG source. The OHOS build copies it to the AppScope application icon, the entry launcher icon and the splash icon, then rewrites the JSON5 resource references. CI checks all three resources are packed into the HAP.

## CI efficiency

The fast Flutter analysis and widget/unit tests run before the expensive HarmonyOS SDK image build. The embedded builder skips the duplicate Dart checks but still runs flutter pub get in its own toolchain environment. Flutter Pub/toolchain caches and the pinned SDK builder cache remain in use. The feature branch and PR target are included in the HarmonyOS workflow so the actual unsigned HAP is built before merge; publishing remains restricted to the stable release branch.

## Compatibility and risks

- Search currently uses Google HTTPS as the default search provider.
- http:, file:, javascript: and other explicit non-HTTPS schemes remain rejected.
- Local HTTP, LAN and loopback access remain disabled.
- Modern JavaScript/DOM Storage remains gated by the existing M144 checks and is not silently enabled.
- Automatic startup depends on the existing encrypted node snapshot and persisted policy; failure keeps browser navigation disabled.
- A first saved-subscription node is selected only when no explicit last-node choice exists.

## Acceptance

- Flutter analyze and all unit/widget tests pass.
- HarmonyOS unsigned Release HAP builds and passes ZIP, manifest, permission, icon and SDK integrity checks.
- Real HarmonyOS 7 device verifies startup restore, invalid/valid proxy credentials, navigation through proxy, app resume, proxy failure and fail-closed behavior.
- Record cold-start, first-frame, renderer-ready and memory measurements on device.
- Do not publish or merge the release candidate based only on a green compile; device isolation evidence remains a separate gate.
