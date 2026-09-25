/// Server-authoritative entitlement snapshot. `effectivePlan` is already
/// computed server-side (expired trial/premium reported as `free`), and
/// `serverTime` lets the UI compute remaining duration without trusting the
/// phone's own clock. This is a client-side cache for display only — it must
/// never be used to decide whether a feature is allowed.
typedef EntitlementState = ({
  String effectivePlan,
  bool trialConsumed,
  DateTime? trialExpiresAt,
  DateTime? entitlementValidUntil,
  DateTime serverTime,
});

EntitlementState entitlementStateFromJson(Map<String, dynamic> json) => (
  effectivePlan: json['effectivePlan'] as String,
  trialConsumed: json['trialConsumed'] as bool,
  trialExpiresAt: json['trialExpiresAt'] == null
      ? null
      : DateTime.parse(json['trialExpiresAt'] as String),
  entitlementValidUntil: json['entitlementValidUntil'] == null
      ? null
      : DateTime.parse(json['entitlementValidUntil'] as String),
  serverTime: DateTime.parse(json['serverTime'] as String),
);
