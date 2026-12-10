import 'canonical_route.dart';

enum RouteProposalKind { destination, alongRouteStop }

enum RouteProposalStatus { pending, approved, rejected, expired, cancelled }

extension RouteProposalKindWire on RouteProposalKind {
  String get wireName => this == RouteProposalKind.destination
      ? 'destination'
      : 'along_route_stop';
}

class RouteProposal {
  const RouteProposal({
    required this.id,
    required this.rideId,
    required this.proposerMemberId,
    required this.proposerName,
    required this.baseRouteVersion,
    required this.kind,
    required this.place,
    required this.status,
    required this.createdAt,
    required this.expiresAt,
    this.appliedRouteVersion,
  });
  final String id;
  final String rideId;
  final String proposerMemberId;
  final String proposerName;
  final int baseRouteVersion;
  final RouteProposalKind kind;
  final RouteWaypoint place;
  final RouteProposalStatus status;
  final DateTime createdAt;
  final DateTime expiresAt;
  final int? appliedRouteVersion;
  bool isPendingAt(DateTime now) =>
      status == RouteProposalStatus.pending && expiresAt.isAfter(now);

  factory RouteProposal.fromJson(Map<String, dynamic> json) {
    final target = Map<String, dynamic>.from(json['place'] as Map);
    final kind = switch (json['kind']) {
      'destination' => RouteProposalKind.destination,
      'along_route_stop' => RouteProposalKind.alongRouteStop,
      _ => throw const FormatException('Invalid proposal kind'),
    };
    if (kind == RouteProposalKind.alongRouteStop &&
        target.containsKey('stopType') &&
        target['stopType'] != 'along_route_stop') {
      throw const FormatException('Invalid Along Route stop type');
    }
    if (kind == RouteProposalKind.destination &&
        target.keys.any(
          (key) =>
              const {'stopType', 'category', 'dwellS', 'notes'}.contains(key),
        )) {
      throw const FormatException('Destination cannot contain stop metadata');
    }
    return RouteProposal(
      id: json['proposalId'] as String,
      rideId: json['rideId'] as String,
      proposerMemberId: json['proposerMemberId'] as String,
      proposerName: json['proposerName'] as String,
      baseRouteVersion: json['baseRouteVersion'] as int,
      kind: kind,
      place: RouteWaypoint.fromJson({
        ...target,
        if (kind == RouteProposalKind.alongRouteStop &&
            !target.containsKey('stopType'))
          'stopType': 'along_route_stop',
      }),
      status: RouteProposalStatus.values.byName(json['status'] as String),
      createdAt: DateTime.parse(json['createdAt'] as String),
      expiresAt: DateTime.parse(json['expiresAt'] as String),
      appliedRouteVersion: json['appliedRouteVersion'] as int?,
    );
  }
}
