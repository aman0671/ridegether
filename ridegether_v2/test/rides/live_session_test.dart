import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:ridegether_v2/features/auth/auth_bootstrap.dart';
import 'package:ridegether_v2/features/rides/data/ride_api.dart';
import 'package:ridegether_v2/features/rides/application/ride_session_controller.dart';

import 'ride_session_controller_test.dart' as f;

class PendingAuth implements AuthClient {
  final result = Completer<String>();
  int calls = 0;
  @override
  String? get currentUserId => null;
  @override
  bool get currentUserIsAnonymous => true;
  @override
  Future<String> restoreExistingSession() async => currentUserId!;
  @override
  Future<String> signInAnonymously() {
    calls++;
    return result.future;
  }

  @override
  Future<void> signOutLocal() async {}
}

class RecoveringAuth implements AuthClient {
  @override
  String? currentUserId = 'deleted-guest';

  @override
  bool currentUserIsAnonymous = true;

  @override
  Future<String> restoreExistingSession() async => currentUserId!;

  int signInCalls = 0;
  int signOutCalls = 0;

  @override
  Future<String> signInAnonymously() async {
    signInCalls++;
    currentUserId = 'replacement-guest';
    currentUserIsAnonymous = true;
    return currentUserId!;
  }

  @override
  Future<void> signOutLocal() async {
    signOutCalls++;
    currentUserId = null;
  }
}

class RejectOnceClient implements RideApiClient {
  int calls = 0;

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async {
    calls++;
    if (calls == 1) {
      throw FunctionException(status: 401, details: {'error': 'unauthorized'});
    }
    return {'ok': true};
  }
}

class RecordingClient implements RideApiClient {
  int calls = 0;
  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async {
    calls++;
    return {'ok': true};
  }
}

class BlockingStateClient implements RideApiClient {
  BlockingStateClient(this.initialState);
  final Map<String, dynamic> initialState;
  final stateResult = Completer<Map<String, dynamic>>();
  int stateCalls = 0;

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) {
    if (body['action'] == 'state') {
      stateCalls++;
      return stateResult.future;
    }
    return Future.value(initialState);
  }
}

void main() {
  test(
    'deleted anonymous session is replaced and the API request retries once',
    () async {
      final auth = RecoveringAuth();
      final transport = RejectOnceClient();
      final client = AuthenticatedRideApiClient(transport, AuthBootstrap(auth));

      final result = await client.invoke({'action': 'place_search'});

      expect(result, {'ok': true});
      expect(transport.calls, 2);
      expect(auth.signOutCalls, 1);
      expect(auth.signInCalls, 1);
      expect(auth.currentUserId, 'replacement-guest');
    },
  );

  test(
    'concurrent API calls wait for one anonymous sign-in before transport',
    () async {
      final auth = PendingAuth();
      final transport = RecordingClient();
      final client = AuthenticatedRideApiClient(transport, AuthBootstrap(auth));
      final first = client.invoke({'action': 'state'});
      final second = client.invoke({'action': 'place_search'});
      await Future<void>.delayed(Duration.zero);
      expect(auth.calls, 1);
      expect(transport.calls, 0);
      auth.result.complete('signed-in-user');
      await Future.wait([first, second]);
      expect(transport.calls, 2);
    },
  );

  test('concurrent refresh callers await one authoritative request', () async {
    final client = BlockingStateClient({
      'ride': {...f.rideJson, 'status': 'active'},
      'activeRoute': f.canonicalRouteJson,
      'members': [f.memberJson],
      'locations': const [],
      'myMemberId': 'member-1',
    });
    final controller = RideSessionController(RideApi(client));
    await controller.join('ABCD-1234', 'Leader');

    final first = controller.refresh();
    final second = controller.refresh();
    expect(identical(first, second), isTrue);
    expect(client.stateCalls, 1);
    client.stateResult.complete({
      'ride': {...f.rideJson, 'status': 'active'},
      'activeRoute': f.canonicalRouteJson,
      'members': [f.memberJson],
      'locations': const [],
      'myMemberId': 'member-1',
    });
    await Future.wait([first, second]);
    expect(controller.state.status, RideSessionStatus.activeRide);
  });
  test('refresh fetches active route and riders when another phone starts the ride', () async {
    final client = f.FakeRideApiClient([
      {
        'ride': f.rideJson,
        'activeRoute': null,
        'members': [f.memberJson],
        'myMemberId': 'member-1',
      },
      {
        'ride': {...f.rideJson, 'status': 'active'},
        'activeRoute': f.canonicalRouteJson,
        'members': [
          f.memberJson,
          {...f.memberJson, 'id': 'member-2', 'role': 'rider'},
        ],
        'myMemberId': 'member-1',
      },
    ]);
    final controller = RideSessionController(RideApi(client));
    await controller.join('ABCD-1234', 'Leader');
    await controller.refresh();
    expect(client.bodies.last, {'action': 'state', 'rideId': 'ride-1'});
    expect(controller.state.status, RideSessionStatus.activeRide);
    expect(controller.state.activeRoute?.version, 1);
    expect(controller.state.members.length, 2);
  });

  test(
    'active lifecycle state retains the publisher member and snapshots',
    () async {
      final controller = RideSessionController(
        RideApi(
          f.FakeRideApiClient([
            {
              'ride': {...f.rideJson, 'status': 'active'},
              'activeRoute': f.canonicalRouteJson,
              'members': [f.memberJson],
              'locations': [f.locationJson],
              'myMemberId': 'member-1',
            },
          ]),
        ),
      );

      await controller.join('ABCD-1234', 'Leader');

      expect(controller.state.status, RideSessionStatus.activeRide);
      expect(controller.state.ride?.id, 'ride-1');
      expect(controller.state.myMemberId, 'member-1');
      expect(controller.state.locations.single.memberId, 'member-2');
    },
  );
  test('leader end updates local session to ended', () async {
    final client = f.FakeRideApiClient([
      {
        'ride': {...f.rideJson, 'status': 'active'},
        'activeRoute': f.canonicalRouteJson,
        'members': [f.memberJson],
        'myMemberId': 'member-1',
      },
      {
        'ride': {...f.rideJson, 'status': 'ended'},
      },
    ]);
    final controller = RideSessionController(RideApi(client));
    await controller.join('ABCD-1234', 'Leader');
    await controller.endRide();
    expect(client.bodies.last['action'], 'end');
    expect(controller.state.status, RideSessionStatus.ended);
  });
  test('revoked membership closes a live session on refresh', () async {
    final controller = RideSessionController(
      RideApi(
        f.FakeRideApiClient([
          {
            'ride': {...f.rideJson, 'status': 'active'},
            'activeRoute': f.canonicalRouteJson,
            'members': [f.memberJson],
            'myMemberId': 'member-1',
          },
          {'error': 'not_a_member'},
        ]),
      ),
    );
    await controller.join('ABCD-1234', 'Leader');
    await controller.refresh();
    expect(controller.state.status, RideSessionStatus.ended);
  });
}
