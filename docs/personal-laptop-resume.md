# RideGether personal-laptop resume and first-push guide

Current first-push preparation evidence and the sanitized checkout location:
[`2026-09-24-first-push-audit.md`](2026-09-24-first-push-audit.md).
Use that record before the historical transfer instructions below.

For work after Android production-hardening Phase 20, follow
[`2026-09-24-android-release-ios-roadmap.md`](superpowers/plans/2026-09-24-android-release-ios-roadmap.md).
It is the authoritative sequence for Play Console work, trusted motorcycle
Android Auto validation, the iOS phone application, App Store release, and the
later CarPlay entitlement project.

Last verified on the source laptop: 2026-09-22

Give this file to Codex/Claude on the personal laptop and instruct it to follow
the sections in order. Do not push to GitHub until the **Security gate** passes.

## 1. What was copied

Copy the complete directory, including hidden files:

```text
RideGether_V2_Planning_Pack/
```

The Git common repository is the copied directory itself. The current product
source is the linked worktree:

```text
RideGether_V2_Planning_Pack/.worktrees/live-rider-markers/
```

Resume branch: `feat/live-rider-markers`

Pre-handoff source commit: `3c45a92d597b764fbf21333bd68129839c9a94a4`

Other local branches that must be preserved in the first clean push:

- `main`
- `feat/android-live-navigation`
- `feat/live-rider-markers`

The intended private remote is:

```text
https://github.com/aman0671/ridegether.git
```

No remote had been configured and nothing had been pushed when this guide was
written.

## 2. Repair the copied worktree first

Linked-worktree metadata contains absolute paths from the old laptop. Open
PowerShell in the copied top-level directory and run:

```powershell
git config --global core.longpaths true
git worktree repair .worktrees/live-rider-markers
git worktree list
git -C .worktrees/live-rider-markers branch --show-current
git -C .worktrees/live-rider-markers rev-parse HEAD
git -C .worktrees/live-rider-markers status --short
```

Expected branch: `feat/live-rider-markers`.

The expected HEAD will be the pre-handoff commit above or a later local commit
that adds this document. Do not reset the branch merely because the hash is
later.

The copied repository may contain this disposable generated directory:

```text
.worktrees/live-rider-markers/ridegether_v2/packages/google_navigation_flutter/android/.gradle/
```

It is a Gradle cache, not source. Remove it if it appears in `git status`.

## 3. Security gate before the first GitHub push

The audit covered the current tracked tree and all 90 reachable commits. It did
not find any tracked Supabase service-role key, Google API key, server-side
`GOOGLE_WEB_SERVICES_API_KEY` value, JWT, private key, GitHub token, AWS key,
Slack token, authorization header, credential-bearing URL, signing keystore, or
keystore password.

It did find three items that must be removed from all publishable history:

1. one Supabase publishable client key in planning documentation;
2. one corporate proxy hostname in `docs/stage1-summary.md` history;
3. one old local Windows username/path in `docs/stage1-summary.md` history.

The top-level copied directory contains two local-only helpers created for this
cleanup:

```text
.sanitize-history.py
.secret-audit.py
```

They are intentionally outside the product worktree and excluded locally from
Git. Never commit or push either helper because the sanitizer contains the
exact local strings it removes.

An earlier temporary sanitized mirror was interrupted and deleted. There is no
valid `.security-staging/ridegether-clean.git` to resume. Build a new mirror on
the personal laptop.

### Produce the clean mirror

Install Python and use a short path to avoid Windows path-length failures. From
the copied top-level directory:

```powershell
$CopiedRepo = (Get-Location).Path
$CleanMirror = 'C:\src\ridegether-clean.git'

git clone --mirror --no-hardlinks $CopiedRepo $CleanMirror
git -C $CleanMirror config core.longpaths true

$env:FILTER_BRANCH_SQUELCH_WARNING = '1'
git -C $CleanMirror filter-branch --force `
  --tree-filter "python '$CopiedRepo/.sanitize-history.py'" `
  --prune-empty --tag-name-filter cat -- `
  refs/heads/main `
  refs/heads/feat/android-live-navigation `
  refs/heads/feat/live-rider-markers
```

The rewrite processes 90 commits and can take several minutes. Let it finish.
Then remove only rewrite backups and Codex-local refs from the clean mirror:

```powershell
git -C $CleanMirror for-each-ref refs/original --format='%(refname)' |
  ForEach-Object { git -C $CleanMirror update-ref -d $_ }

git -C $CleanMirror for-each-ref refs/codex --format='%(refname)' |
  ForEach-Object { git -C $CleanMirror update-ref -d $_ }

git -C $CleanMirror reflog expire --expire=now --all
git -C $CleanMirror gc --prune=now
```

### Re-run the object-level audit

Run the local audit helper with the clean mirror as the current Git directory:

```powershell
Push-Location $CleanMirror
python "$CopiedRepo/.secret-audit.py"
Pop-Location
```

Required result before pushing:

- all named credential categories report `objects=0`;
- `corporate_proxy_hostname` reports `objects=0`;
- `local_windows_username` reports `objects=0`;
- `high_entropy_credential_assignment` may report only
  `ridegether_v2/ios/Runner/AppDelegate.swift`; this is a runtime `Info.plist`
  lookup, not a stored credential.

Also confirm no sensitive filename was ever tracked:

```powershell
git -C $CleanMirror log --all --name-only --pretty=format: |
  Select-String -Pattern '(?i)(\.env|\.jks$|\.keystore$|key\.properties$|secrets\.properties$)'
```

Expected result: no live secret file. Example/template filenames are allowed.

### Push only normal branches and tags

Do not use `git push --mirror`; the local repository has tool-owned refs that
do not belong on GitHub. Push `main` first so the empty repository receives the
correct default branch, then the feature branches:

```powershell
git -C $CleanMirror remote set-url origin https://github.com/aman0671/ridegether.git

git -C $CleanMirror push origin refs/heads/main:refs/heads/main
git -C $CleanMirror push origin `
  refs/heads/feat/android-live-navigation:refs/heads/feat/android-live-navigation
git -C $CleanMirror push origin `
  refs/heads/feat/live-rider-markers:refs/heads/feat/live-rider-markers
git -C $CleanMirror push origin --tags

git -C $CleanMirror ls-remote --heads --tags origin
```

After the push, clone the clean remote into a fresh working directory and use
that clone for all future work. Do not continue development in the copied,
pre-rewrite repository because its commit IDs intentionally differ:

```powershell
Set-Location C:\src
git clone https://github.com/aman0671/ridegether.git RideGether
Set-Location RideGether
git switch feat/live-rider-markers
```

## 4. Exact toolchain baseline

Use these versions first. Avoid dependency upgrades until the transferred build
and tests pass.

| Component | Verified baseline / project pin |
|---|---|
| Windows | Windows Enterprise 25H2, build 26200.9457 |
| Git | 2.55.0.windows.2; enable `core.longpaths` |
| Flutter | 3.47.4 stable |
| Flutter revision | `9584c6713b324636289d067944a46fd6b49df14b` |
| Flutter engine | `06a2e2a110089dff50fe635cffd2a61e1b24fbcd` |
| Dart | 3.13.3 |
| DevTools | 2.60.0 |
| Java | Eclipse Temurin JDK 21.0.12.1+1 LTS; use JDK 21, not 11 or 25 |
| Gradle | 9.3.1 from `android/gradle/wrapper/gradle-wrapper.properties` |
| Android Gradle Plugin | 9.1.0 |
| Kotlin Android plugin | 2.4.0 |
| Android compile/target SDK | 36 |
| Android minimum SDK | 24 |
| Android SDK Platform 36 | revision 2 |
| Android Build Tools | 36.0.0 |
| Android Platform Tools | 37.0.1 |
| Android command-line tools | 23.0 |
| Android NDK | 28.2.13676358 |
| Android Studio baseline | 2026.1.4, build `AI-261.26222.65.2614.16204760` |
| Deno | 2.9.6; V8 15.0.245.2; TypeScript 6.0.3 |
| Python | 3.14.0 on the source laptop; only needed for audit/history cleanup |
| App version | 1.0.0+20 |
| Vendored Google Navigation Flutter plugin | 0.11.1 |
| Native Google Navigation SDK | 7.9.0 |
| AndroidX Car App | 1.7.0 |
| Desugaring library | 2.1.5 |

The source laptop did not have Node, npm, the Supabase CLI, or GitHub CLI.
Install Node LTS and use an explicitly versioned Supabase CLI invocation before
the pending Edge Function deployment. Record that selected CLI version in this
file or a deployment record. GitHub CLI is optional because Git Credential
Manager can authenticate normal `git push` commands.

To reproduce the exact Flutter SDK rather than accepting a newer stable SDK:

```powershell
git clone https://github.com/flutter/flutter.git C:\src\flutter
git -C C:\src\flutter checkout 9584c6713b324636289d067944a46fd6b49df14b
$env:Path = "C:\src\flutter\bin;$env:Path"
flutter --version
```

Set Java explicitly before Gradle commands:

```powershell
$env:JAVA_HOME = 'C:\Program Files\Eclipse Adoptium\jdk-21'
$env:Path = "$env:JAVA_HOME\bin;$env:Path"
$env:GRADLE_USER_HOME = "$env:USERPROFILE\.gradle"
java -version
```

Install Android SDK Platform 36, Build Tools 36.0.0, Platform Tools, command-line
tools, and NDK 28.2.13676358 from Android Studio's SDK Manager. Platform 35 may
also remain installed for plugin compatibility. Do not point Gradle at JDK 25.

The source laptop did not have the Android Auto Desktop Head Unit installed. On
the personal laptop, select **Android Auto Desktop Head Unit Emulator** under
Android Studio → SDK Manager → SDK Tools. For a USB-connected phone:

1. enable Android Auto developer mode on the phone;
2. choose **Start head unit server** in Android Auto's developer menu;
3. run `adb forward tcp:5277 tcp:5277`;
4. launch `%LOCALAPPDATA%\Android\Sdk\extras\google\auto\desktop-head-unit.exe`;
5. start RideGether navigation on the phone, then open RideGether in DHU while
   capturing `adb logcat`.

DHU accepts the local development workflow. The real motorcycle display test
must use a Play Internal App Sharing or Internal Test Track installation.

## 5. Files that control dependency versions

Do not regenerate or casually edit these during setup:

- `ridegether_v2/pubspec.yaml` — direct Dart/Flutter dependencies and app
  version;
- `ridegether_v2/pubspec.lock` — exact resolved Dart package graph;
- `ridegether_v2/android/settings.gradle.kts` — AGP and Kotlin versions;
- `ridegether_v2/android/app/build.gradle.kts` — SDK levels and native Android
  dependencies;
- `ridegether_v2/android/gradle/wrapper/gradle-wrapper.properties` — Gradle
  9.3.1;
- `ridegether_v2/packages/google_navigation_flutter/` — locally vendored and
  modified navigation plugin; do not replace it with pub.dev;
- `ridegether_v2/supabase/functions/ride-api-v2/` — active Edge Function;
- `ridegether_v2/supabase/migrations/` — database history;
- `docs/personal-laptop-handoff.md` — product state and Android Auto
  physical-host finding;
- `docs/pre-play-release-test-checklist.md` — release validation matrix;
- `docs/android-auto-test-checklist.md` — Android Auto validation sequence.

The intro assets are tracked at:

```text
ridegether_v2/assets/branding/ridegether_intro.mp4
ridegether_v2/assets/branding/ridegether_logo.png
```

## 6. Local files and cloud secrets

The manual directory copy contains these required ignored files in the active
worktree:

```text
ridegether_v2/android/app/secrets.properties
ridegether_v2/config/android.local.json
ridegether_v2/android/local.properties
```

Their source-laptop sizes were 54, 187, and 173 bytes respectively. Use the
sizes only to confirm the copy; never print their contents.

When moving to the fresh GitHub clone:

1. copy `android/app/secrets.properties` and `config/android.local.json` from
   the copied worktree into the same paths in the clean clone;
2. let Flutter/Android Studio regenerate `android/local.properties` for the new
   SDK paths;
3. confirm all three remain ignored with `git check-ignore -v <path>`;
4. never use `git add -f` on them.

The server-side `GOOGLE_WEB_SERVICES_API_KEY` stays only in Supabase Edge
Function secrets. Supabase access tokens stay in the CLI credential store. Do
not create a service-role key file in the repository.

There is currently no upload keystore and no `android/key.properties`. Release
builds still use debug signing. Create the Play upload keystore later, store it
outside the repository, and add only ignored local signing configuration.

The Gradle wrapper scripts and wrapper JAR are currently ignored but exist in
the manual copy. If the fresh GitHub clone lacks them, copy these non-secret
build files from the copied worktree and deliberately commit them so future
clones remain reproducible:

```text
ridegether_v2/android/gradlew
ridegether_v2/android/gradlew.bat
ridegether_v2/android/gradle/wrapper/gradle-wrapper.jar
```

Do not copy Gradle caches, Flutter build outputs, APKs, IDE caches, or `.dart_tool`.

## 7. Bootstrap and verification on the personal laptop

From the fresh clean GitHub clone:

```powershell
Set-Location ridegether_v2
flutter doctor -v
flutter pub get
flutter analyze
dart format --output=none --set-exit-if-changed lib test
flutter test --no-pub --reporter compact

deno fmt --check supabase/functions/ride-api-v2
deno test supabase/functions/ride-api-v2 --allow-env

Set-Location android
$env:GRADLE_USER_HOME = "$env:USERPROFILE\.gradle"
.\gradlew.bat :app:testDebugUnitTest :app:lintRelease --no-daemon
Set-Location ..

git diff --check
git status --short
```

Known baseline before transfer:

- full Flutter suite: 263 passed;
- focused GPS/navigation/alert tests: 41 passed;
- Edge Function suite: 85 passed;
- Deno formatting: 5 files clean;
- app-owned Android unit tests and release lint: passed under JDK 21.

The corporate laptop's Dart analyzer/formatter process sometimes terminated or
stalled even though compilation/tests passed. Re-run both on the personal
laptop and investigate only if they still fail there.

For a diagnostic release APK:

```powershell
.\scripts\build-android.ps1 -Mode release
```

The last ARM64 diagnostic APK SHA-256 was:

```text
40D9A16D65C6E79F98F48A8265616C8347F54B90A111CF8163502AC796B1EAAA
```

Build artifacts are ignored and do not need to be copied.

## 8. Product state and next task

The app currently supports live create/join/wait/start/end flows, Car and
Motorcycle route alternatives, map-based route choice, Google turn-by-turn
navigation, other-rider markers, Message/Break, SOS and acknowledgement,
copyable join codes, navigation mute that starts muted for each ride, GPS-loss
recovery UI, nearby-biased Places suggestions, the approved intro video, and
the themed phone UI.

Phone testing was working on two Android devices.

The physical Android Auto symptom is now explained: the APK was sideloaded, but
real vehicle/head-unit testing of an Android for Cars App Library app requires a
trusted install source such as Google Play. Android Auto's **Allow unknown
sources** option does not apply to Car App Library apps, while messaging
notifications can still appear. That is why the display showed “No new messages
during this drive” rather than RideGether's navigation template. The packaged
APK was separately verified to contain the navigation service, category,
descriptor, and permissions.

The immediate engineering task is to run the sideloaded build in the Desktop
Head Unit. After DHU passes, configure Play signing and distribute an internal
test build for the physical motorcycle display. Register the Play-delivered
certificate SHA-1 on the restricted Android Google key before testing. Capture
service/session logs and change production code only if DHU or that trusted
build still fails.

After Android Auto works:

1. deploy the latest `ride-api-v2` with JWT verification and smoke-test nearby
   autocomplete;
2. run the two-phone and Android Auto checklist;
3. implement reliable locked/closed-app SOS delivery;
4. configure Play upload signing and register the Play certificate fingerprint
   on the Android-restricted Google key;
5. build a signed AAB and complete Play Console privacy, Data safety, Android
   Auto, internal-test, and pre-launch-report gates.

Do not publish to Google Play production without the user's explicit final
approval.
