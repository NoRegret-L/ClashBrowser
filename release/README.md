# Alpha release audit — publication HOLD

The owner selected GPL-3.0 for project-owned code. This preparation branch adds GPL-3.0-only LICENSE and an initial NOTICE. The frozen binary source remains 105d3683545c55e651201e0d3d52dbb934ba6ce0 (native run 46556719280, fast run 46556719287). License selection does not by itself establish rights to every dependency or completeness of corresponding source.

The separate evidence workflow verifies exact successful runs and pinned artifact metadata, downloads original ZIPs, independently checks SHA-256, retains complete original archives and exact Git source. It uploads the preservation bundle before attempting source reconstruction. A subsequent step reconstructs the pinned source overlays, collects versioned Go module source archives, and downloads exact direct Pub package source and license files. It never builds or publishes an application. Output is evidence for review, not release authorization.

## Outstanding publication requirements

1. Actual build-time dependency records: target/tag Go graph and build information, Pub lockfiles, Gradle resolved graph, OHPM lockfiles, Flutter engine version/notices, generated native project, actual patched source (including gVisor, Tailscale, QuickJS and HarmonyOS Go toolchain). Reconstructed evidence does not prove the exact original dependency graph.
2. Review all dependency licenses and preserve applicable notices, including native components. Use google/go-licenses on actual Go target/tag builds as a supplemental scanner, not a legal certificate. GPLv3 sections 1 and 4–6 apply. Do not redistribute proprietary build tools merely because they are used in CI.
3. If actual build evidence is unavailable, perform one targeted evidence-capturing build; do not relabel reconstructed dependencies as original. Verify corresponding source, compilation/installation instructions, hashes, licenses and provenance against the exact binaries before distribution.
4. Release static HarmonyOS HAP only; Android debug APK and unsigned iOS Runner.app ZIP/HAP require clear signing/install instructions. No production network isolation claim; iOS/OHOS device evidence remains missing. HTTP/LAN/localhost and unverified JavaScript remain deferred.
5. Owner/reviewer sign-off is mandatory before changing the existing stale draft or publishing. Workflow has read-only permissions and no release-write step.

Original successful artifacts expire 2026-12-08 UTC. Request 30-day retention for audit artifacts (subject to repository settings). Permanent corresponding-source availability must be handled separately for any public distribution.

## Verified preservation and audit retry

Run 46561986391 verified all seven original ZIP digests and preserved 809,240,564 bytes in artifact 15445703221. It printed `Reconstruction complete` and uploaded 309,452,982 bytes as artifact 15445768290; only the EXIT trap failed deleting Go's read-only module cache. Use `go clean -modcache` against the isolated cache before removing the temp tree. On preparation-branch pushes, review the two existing archives by pinned ID/outer digest and full inner SHA256SUMS instead of reconstructing again. Manual workflow dispatch remains available for full reconstruction while original inputs exist. The new audit inventories original notice bytes (deduplicated by hash), identifies Go module archives without root notices, collects actual Android three-ABI and HarmonyOS ELF build information and compares linked versions to reconstructed module sources. It also extracts embedded notice files from application archives. It does not infer license compatibility or authorize release; the actual iOS build graph, lockfiles and native/engine notices still need evidence. No native CI rebuild is triggered.
