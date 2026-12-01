# HarmonyOS compact browser and official update channel

- Address-bar navigation collapses the controls while retaining the native WebView. No UA, proxy, JavaScript, DOM Storage or M144 security gate changes.
- The home update dialog displays the build version and points only to GitHub's latest official release asset: https://github.com/NoRegret-L/ClashBrowser/releases/latest/download/clashbrowser-unsigned.hap.
- Version source: pubspec.yaml (semantic version + monotonically increasing build number). CI passes both values to Flutter, checks the packed module.json, and includes version.json and a full SHA256SUMS manifest.
- On a verified successful build, CI creates a non-draft, non-prerelease release tagged v<versionName> and marks it Latest. It refuses to move an existing tag to a different source commit and never overwrites an already-published release. Increment both versionName and versionCode before the next release.
- Release assets include the unsigned HAP, build source, upstream source archives, dependency pins, licenses/notices, generated module manifest and size report. Project-owned code is GPL-3.0-only; upstream components retain their original terms.
- This is a personal-project release, not a claim of independent HarmonyOS traffic-isolation certification. The HAP is unsigned; no automatic install. Website logout/expiry and platform policy can still invalidate sessions.
- CI caches only immutable frozen input archives keyed by artifact IDs and SHA-256, and Flutter Pub packages keyed by the pinned Flutter toolchain and pubspec.lock. Cache hits are always SHA-256 verified before extraction. The BuildKit SDK image cache remains pinned to the same builder commit.
