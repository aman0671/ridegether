# Phase 20 — Android release hardening

Status: **Complete**

## Release configuration

- Release builds use the git-ignored upload keystore through `android/key.properties`; debug signing is not used.
- Play App Signing is compatible. After the first Play upload, add the Play App Signing certificate SHA-1 to the Google Android API-key restriction in addition to the upload certificate.
- R8 minification and resource shrinking are enabled. The narrow Navigation SDK keep rule remains required for Android 15 initialization.
- Production AABs will use Flutter `--obfuscate` with `--split-debug-info`. Symbol output must be archived privately with the matching version/build and never committed.
- Package remains `app.ridegether.mobile`; version is currently `1.0.0+20`.

## Hardening completed

- Raw Navigation SDK and previous-process crash diagnostics now appear only in debug builds.
- The native uncaught-exception recorder is installed only for debuggable builds.
- Operational Dart error logs are gated behind `kDebugMode`.
- `android:usesCleartextTraffic="false"` explicitly enforces HTTPS-only app traffic.
- Generated Gradle caches and temporary DHU/phone evidence files were removed or ignored.
- Tracked-file checks found no Google API keys, Supabase secret keys, JWTs, private keys, keystores, or signing property files.

## Manifest/permission review

- Location, background location, foreground location service, notification, and media-playback foreground service permissions match live navigation and urgent ride alerts.
- Android Auto navigation template/surface permissions and the exported `CarAppService` are required for Android Auto.
- Internal alert receivers/services remain non-exported; only the launcher activity and Android Auto service are exported as required.

## Verification

- Flutter app/navigation tests: 20 passed.
- Android Kotlin compilation and release-manifest processing: successful.
- Backend security logging tests/contracts: 2 + 95 passed before deployment.
- The Dart analyzer process stalled in this machine's known analyzer environment; compilation and targeted tests were used instead.
