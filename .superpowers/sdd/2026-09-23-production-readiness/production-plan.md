Yes. Since RideGether is now functionally complete, I would give Codex a production-only plan and explicitly tell it to minimize token/credit usage.
Paste this entire message to Codex:
RideGether — Final Android Production, Security, Cost Protection & Play Store Plan
RideGether is now functionally complete and working. From this point forward, freeze normal feature development.
Current Android package:
app.ridegether.mobile
Current major functionality:
- Flutter Android app
- Google Maps
- Google Navigation SDK
- Google Routes API
- Google Places
- group ride creation/join
- leader/rider roles
- live rider locations
- Supabase Auth
- Supabase PostgreSQL
- Supabase Edge Functions
- ride-api-v2
- Supabase Realtime/Broadcast
- SOS
- group messages/chat
- avatars
- Android Auto
Goal:
Protect the finished app → protect Supabase/Google costs → prevent trial/account abuse → prepare future monetization → harden release → generate AAB → publish to Google Play.
VERY IMPORTANT: TOKEN/CREDIT EFFICIENCY
Work in a highly token-efficient mode.
1. Do not rescan the entire repository.
2. Reuse everything already learned in this Codex session.
3. Search by exact filenames/symbols before opening files.
4. Open only the smallest relevant portion of each file.
5. Do not repeatedly reopen files whose relevant behavior is already known.
6. Do not print entire source files.
7. Do not repeatedly summarize architecture.
8. Keep status updates short:
   Checked → Found → Next
9. Do not refactor unrelated working code.
10. Do not improve formatting/comments/documentation unless necessary.
11. Use targeted tests during each change.
12. Do not run the complete Flutter/backend test suite after every minor edit.
13. Run full regression only at major phase boundaries.
14. Do not rebuild the APK/AAB unless the current change requires it.
15. Do not inspect build/, generated files, caches or dependencies unless necessary.
16. If information is already established, trust existing session context unless there is evidence it changed.
17. Make one security hypothesis/change at a time.
18. Never print secret values.
If a task requires Google Cloud Console, Supabase Dashboard or Play Console changes, give me short exact manual instructions rather than spending tokens exploring unrelated code.
PHASE 1 — Final production audit
AUDIT ONLY. DO NOT MODIFY CODE YET.
Check only release-critical areas.
Return a compact table:
Area | PASS/WARN/FAIL | Evidence | Required action
Android release
Check:
- package = app.ridegether.mobile
- compileSdk
- targetSdk
- minSdk
- versionCode
- versionName
- release signing configuration
- debug signing not used for release
- production build configuration
- Android Auto release configuration
Secrets
Search tracked files and relevant Git history for:
- Supabase service-role key
- GOOGLE_WEB_SERVICES_API_KEY
- backend Google API keys
- PAT/API tokens
- passwords
- signing passwords
- private keystores
- .env secrets
Do not print values.
The Android Google Maps key is expected to exist in the Android application, but verify that it is the Android-restricted key, not the backend key.
Debug leftovers
Check for:
- test screens
- Navigation SDK diagnostics
- temporary debug menus
- development URLs
- verbose sensitive logging
- feature bypasses
- test API keys
Network
Verify:
- HTTPS for production services
- no unnecessary cleartext traffic
- no localhost/test endpoints
Permissions
List final Android permissions and identify:
- required
- unnecessary
- Play-sensitive
Pay special attention to:
- precise location
- background location
- foreground service/location
- notifications
- Android Auto
- Bluetooth
- microphone
STOP after Phase 1 and wait for approval.
PHASE 2 — Backend authorization hardening
Treat the Flutter APK as completely untrusted.
The backend must determine:
- authenticated user
- ride membership
- member ID
- leader/rider role
- active ride state
- active route version
- entitlement/plan
- usage eligibility
Never trust client-provided claims such as:
userId
leader=true
premium=true
trial=true
when the server can derive them.
Audit every important ride-api-v2 action:
- create
- preview
- join
- state
- route options
- route selection
- start
- end
- leave
- location
- messages
- SOS
- acknowledge/resolve SOS
- avatar operations
- Places
- Routes
Confirm:
Rider A cannot read/write Rider B's protected information
non-member cannot access Ride A
ordinary rider cannot perform leader actions
Add targeted security tests for these cases.
PHASE 3 — Remove obsolete attack surface
Determine whether the old:
ride-api
is still referenced anywhere.
If all production code uses:
ride-api-v2
report that it is safe to retire.
Do not delete/deploy until I approve.
Also identify:
- unused endpoints
- obsolete RPCs
- obsolete debug services
- unnecessary permissions
PHASE 4 — Cost and abuse protection
This is mandatory before public release.
Server-side rate limit expensive/high-volume operations.
Do not rely only on Flutter throttling.
Protect:
Location
Allow normal RideGether GPS frequency.
Reject impossible/abusive request rates.
Google Places
Limit:
- autocomplete
- search
- Place Details
per authenticated user/time window.
Google Routes
Prevent a modified APK from generating thousands of paid route requests.
Apply sensible limits per:
user + ride + time
Ride creation
Prevent automated ride creation abuse.
Ride preview/join
Prevent brute-force ride-code enumeration.
Chat
Preserve/enhance reasonable message rate limits.
SOS
Do not apply aggressive throttling that might suppress a legitimate emergency.
Use:
- authentication
- membership
- idempotency
- deduplication
- sane abuse detection
Use explicit 429 responses for normal rate-limit failures.
PHASE 5 — Live-location cost optimization
Review actual current frequencies for:
- location upload
- state refresh
- Realtime messages
Avoid unnecessary:
10 riders × constant full-state polling
Prefer:
GPS → controlled update → Supabase → private Realtime/Broadcast → ride members
Keep persistent last_locations or equivalent where necessary.
Do not create permanent second-by-second location history unless required.
Before changing architecture, show:
Current backend calls/hour
versus
Proposed backend calls/hour
If the architectural change is substantial, wait for approval.
PHASE 6 — Google Play Integrity
Add Play Integrity for production abuse protection.
Security decision must be made server-side.
Desired flow:
RideGether
→ Play Integrity token
→ backend
→ verification
→ backend decides whether sensitive operation is allowed
Initially use it for:
- trial creation
- entitlement activation
- premium activation
- suspicious account creation
- expensive route/Places abuse
- other high-value operations
Do not necessarily request Integrity verification for every GPS update.
Support:
- development
- internal Play testing
- production
There must be no accidental production bypass.
Provide separate short Play Console setup instructions.
PHASE 7 — Server-side entitlement system
Prepare RideGether for:
- free
- free trial
- ad-supported
- premium/subscription
Do not decide final pricing yet.
Backend must be authoritative.
Design a minimal model such as:
user_id
plan
trial_started_at
trial_expires_at
trial_consumed
entitlement_source
entitlement_valid_until
updated_at

Adapt it to the existing schema.
Flutter may cache values for UX only.
Flutter must not decide whether someone is premium.
PHASE 8 — Prevent reinstall trial abuse
Never use local storage as the authoritative trial record.
This must fail:
Trial
→ uninstall
→ reinstall
→ new trial

Correct behavior:
Trial consumed
→ uninstall
→ reinstall
→ authenticate
→ backend finds trial_consumed
→ trial remains unavailable

PHASE 9 — Prevent multiple-account free-trial abuse
Account-only protection is insufficient because someone can do:
account1 → free trial
account2 → free trial
account3 → free trial

Build a layered anti-abuse design.
Use:
Layer 1 — Account history
Each account gets the allowed trial only once.
Layer 2 — Google Play trial/purchase eligibility
If we use Google Play subscription/free-trial offers later, use Google Play purchase/offer eligibility as an authoritative signal.
Creating another RideGether account must not automatically create another store-level free trial.
Layer 3 — Play Integrity
Use app/device integrity information as an abuse signal.
Layer 4 — Device Recall if appropriate
Investigate Google's supported Device Recall capability for remembering that a device has previously consumed a promotional benefit.
Use it only through supported Google mechanisms.
Do not invent invasive hardware fingerprinting.
Layer 5 — Abuse heuristics
Detect patterns such as:
- many trial accounts from the same device
- repeated rapid account creation
- abnormal route/API usage immediately after account creation
Do not block solely based on IP address.
Mobile carrier NAT, workplaces and households can legitimately share IPs.
Desired decision concept:
Trial requested
      ↓
Account already consumed trial?
      ↓ no
Device previously consumed trial?
      ↓ no
Google Play eligibility valid?
      ↓ yes
Integrity acceptable?
      ↓ yes
Grant trial

Use risk-based handling rather than aggressive false-positive blocking.
Show me the proposed policy before implementing aggressive device blocking.
PHASE 10 — Google Play Billing foundation
Prepare the architecture for subscriptions but do not activate products/pricing until approved.
Correct future flow:
Google Play purchase
      ↓
purchase token
      ↓
backend verification
      ↓
server entitlement
      ↓
RideGether

Do not trust:
premium=true

coming from Flutter.
Handle:
- successful purchase
- pending purchase
- renewal
- cancellation
- expiry
- refund
- revocation
- reinstall
- new phone
- restore purchase
PHASE 11 — Ads foundation
Do not integrate ads unless I approve the final model.
Design so we can eventually support:
Free:
ads + fair-use limits

Premium:
no ads + additional benefits

Removing ads from a modified APK must not grant premium.
If rewarded ads later unlock paid/expensive functionality, use AdMob server-side verification rather than trusting:
adWatched=true
from Flutter.
Backend limits remain active for free users even if advertisements are bypassed.
PHASE 12 — Google Cloud bill protection
Produce a short manual checklist for Google Cloud.
Include:
- monthly billing budget
- budget alerts
- Routes quota
- Places quota
- Navigation quota
- any other RideGether Maps Platform quota
Clearly distinguish:
Budget alert = notification
API quota = hard request control
Recommend initial quotas based on expected early RideGether traffic.
Leave enough headroom for legitimate rides.
PHASE 13 — Supabase bill protection
Review current Supabase usage model.
Monitor:
- Edge Function calls
- Realtime messages
- concurrent connections
- database
- bandwidth/egress
- Storage
- Auth MAUs
- compute
Explain current-plan behavior when quotas are reached.
If we later move to Pro, document Spend Cap behavior.
Provider limits do not replace backend rate limiting.
PHASE 14 — SOS security
Verify:
- authenticated active ride member required
- server determines member identity
- cannot impersonate another rider
- duplicate SOS is idempotent
- own SOS cannot be incorrectly acknowledged
- only authorized parties can resolve
- coordinates validated
- emergency request cannot be silently suppressed by rate limiting
Add targeted tests only where missing.
PHASE 15 — Chat security
Verify:
- active member required
- sender identity server-derived
- message length validated
- payload sanitized/validated
- rate limiting
- Ride A user cannot send into Ride B
- private Realtime delivery
PHASE 16 — Realtime security
Explicitly test:
User in Ride A
→ attempts subscribe to Ride B topic
→ DENIED

Also test unauthorized publishing.
Do not weaken existing private-topic policies.
PHASE 17 — Storage/avatar security
Verify:
- owner-only upload/update/delete
- authorized read
- valid avatar path
- file-size limit
- image MIME/content validation
Do not allow arbitrary file uploads through the avatar feature.
PHASE 18 — Privacy and retention
Document:
- when live GPS starts
- when it stops
- who sees it
- behavior when rider leaves
- behavior when ride ends
- latest-location retention
- chat retention
- SOS retention
- avatar retention
- account deletion
Propose retention periods.
Do not implement destructive cleanup until approved.
PHASE 19 — Security logging
Record useful security events such as:
- authentication failures
- authorization failures
- rate-limit events
- excessive ride-code guesses
- Integrity failures
- abnormal route/API spikes
Never log:
- complete JWTs
- service-role keys
- backend Google key
- passwords
- precise location unnecessarily
PHASE 20 — Android release hardening
Prepare production release.
Check:
- release signing
- Play App Signing compatibility
- Flutter release obfuscation if appropriate
- --split-debug-info
- symbol files preserved securely
- R8/minification compatibility
- no debug builds/config
- no secret backend credentials
- no temporary diagnostic UI
- HTTPS only
Obfuscation is only an extra barrier, not the security boundary.
PHASE 21 — Play Store compliance
Prepare factual information for:
- Data Safety
- App access
- Ads declaration
- content rating
- target audience
- location permissions
- background location if present
- account deletion
- privacy policy
Base answers on actual code and backend behavior.
Do not guess.
PHASE 22 — Production AAB
Only after hardening is complete:
generate production:
app-release.aab
Verify:
- package
- versionCode
- versionName
- target SDK
- release signing
- architecture support
- Android API key
- no backend secrets
Do not publish yet.
PHASE 23 — Google Play Internal Testing
Upload the AAB first to Internal Testing.
Install the app from Google Play, not via manually installed APK.
Retest:
- launch
- auth
- create ride
- join
- map
- route selection
- Navigation SDK
- Places
- live locations
- chat
- SOS
- avatars
- start/end/leave
- Android Auto
- background/foreground behavior
Pay special attention to Google APIs because Play App Signing may result in a signing certificate that must be included in Android API-key restrictions.
PHASE 24 — Final regression
After the Play-distributed build works:
run:
- complete Flutter tests
- complete backend tests
- targeted security tests
Then produce:
Release Gate | PASS/FAIL | Evidence
PHASE 25 — Store listing
Prepare:
- RideGether app name
- short description
- full description
- icon
- feature graphic
- screenshots
- support email
- privacy-policy URL
Brand:
RideGether
Ride More. Together.
PHASE 26 — Production submission
Determine current Google Play requirements for this developer account, including any testing requirement.
Do not rely on outdated documentation.
Before production submission verify:
Functionality             PASS
Android Auto              PASS
Authentication            PASS
Authorization             PASS
RLS                       PASS
Realtime security         PASS
Rate limiting             PASS
Cost protection           PASS
Trial abuse protection    PASS
Play Integrity            PASS
Secrets                   PASS
Permissions               PASS
Privacy                   PASS
Data Safety               PASS
Signing                   PASS
Production AAB            PASS
Internal Play test        PASS
Regression tests          PASS

Do not publish automatically.
Stop and request my approval before final Production submission.
EXECUTION RULE
DO NOT execute all 26 phases now.
Start with:
PHASE 1 ONLY — Production audit.
Do not modify code.
Return only:
1. PASS/WARN/FAIL table
2. critical/high issues
3. files involved
4. recommended next phase
Keep the report concise.
Then STOP and wait for my approval.
Do not rescan the repository unnecessarily.
