import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/core/api/api_failure.dart';
import 'package:ridegether_v2/features/android_auto/application/car_direct_operation_controller.dart';
import 'package:ridegether_v2/features/android_auto/application/car_phone_setup_gate.dart';
import 'package:ridegether_v2/features/android_auto/application/car_prepared_operation_controller.dart';
import 'package:ridegether_v2/features/android_auto/data/car_prepared_operation_store.dart';
import 'package:ridegether_v2/features/android_auto/data/car_recent_destination_store.dart';
import 'package:ridegether_v2/features/android_auto/domain/car_runtime_contract.dart';
import 'package:ridegether_v2/features/navigation/application/current_location_provider.dart';
import 'package:ridegether_v2/features/rides/application/ride_session_controller.dart';
import 'package:ridegether_v2/features/rides/data/ride_api.dart';
import 'package:ridegether_v2/features/rides/domain/route_candidate.dart';

const _route = RouteCandidate(
  routeToken: 'route-token-private',
  encodedPolyline: 'encoded-private',
  distanceM: 4200,
  durationS: 600,
);

const _ride = <String, dynamic>{
  'id': 'ride-1',
  'code': 'ABCD-1234',
  'name': null,
  'leaderUserId': 'user-1',
  'status': 'waiting',
  'originName': 'Origin',
  'destinationName': 'Destination',
  'travelMode': 'TWO_WHEELER',
  'behindThresholdM': 800,
  'activeRouteVersion': 1,
};

const _activeRouteJson = {
  'version': 1,
  'routeToken': 'route-token-private',
  'encodedPolyline': 'encoded-private',
  'distanceM': 4200,
  'durationS': 600,
  'originLat': 1.0,
  'originLng': 2.0,
  'destinationLat': 3.0,
  'destinationLng': 4.0,
};

const _leaderMemberJson = {
  'id': 'member-1',
  'rideId': 'ride-1',
  'userId': 'user-1',
  'displayName': 'Rider One',
  'role': 'leader',
  'joinedAt': '2026-09-30T00:00:00.000Z',
  'avatarPath': null,
};

void main() {
  test('car QR is shareable by leader before Start and at an all-arrived stop only', () async {
    final waiting = _Fixture();
    waiting.apiClient.rideStatus = 'waiting';
    await waiting.session.join('ABCD1234', 'Leader');
    final beforeStart = await waiting.execute('getJoinQr', {});
    expect(beforeStart.success, isTrue);
    expect(
      beforeStart.data?['shareUrl'],
      'https://ridegether.netlify.app/?ride=ABCD-1234',
    );
    expect((beforeStart.data?['qrModules'] as List).length, greaterThan(20));

    final moving = _Fixture();
    moving.apiClient.initialRouteProgress = {
      'routeVersion': 1,
      'nextStopIndex': 0,
      'status': 'en_route',
      'arrivedMemberIds': <String>[],
    };
    await moving.session.restoreActiveRide('ride-1', 'member-1');
    expect(
      (await moving.execute('getJoinQr', {})).errorCode,
      'action_not_available',
    );

    final stop = _Fixture();
    stop.apiClient.initialRouteProgress = {
      'routeVersion': 1,
      'nextStopIndex': 0,
      'status': 'waiting',
      'arrivedMemberIds': ['member-1'],
    };
    await stop.session.restoreActiveRide('ride-1', 'member-1');
    expect((await stop.execute('getJoinQr', {})).success, isTrue);

    final follower = _Fixture();
    follower.apiClient.rideStatus = 'waiting';
    follower.apiClient.memberIsLeader = false;
    await follower.session.join('ABCD1234', 'Rider');
    expect((await follower.execute('getJoinQr', {})).errorCode, 'leader_only');
  });

  test(
    'car join QR is leader-only before start or at an all-arrived stop',
    () async {
      expect(
        canShareCarJoinQr(
          sessionStatus: RideSessionStatus.waitingRoom,
          rideStatus: 'waiting',
          isLeader: true,
          routeProgressStatus: 'enRoute',
          arrivedMembers: 0,
          activeMembers: 1,
        ),
        isTrue,
      );
      expect(
        canShareCarJoinQr(
          sessionStatus: RideSessionStatus.activeRide,
          rideStatus: 'active',
          isLeader: true,
          routeProgressStatus: 'waiting',
          arrivedMembers: 2,
          activeMembers: 2,
        ),
        isTrue,
      );
      for (final status in ['enRoute', 'waiting']) {
        expect(
          canShareCarJoinQr(
            sessionStatus: RideSessionStatus.activeRide,
            rideStatus: 'active',
            isLeader: true,
            routeProgressStatus: status,
            arrivedMembers: 1,
            activeMembers: 2,
          ),
          isFalse,
        );
      }
      expect(
        canShareCarJoinQr(
          sessionStatus: RideSessionStatus.waitingRoom,
          rideStatus: 'waiting',
          isLeader: false,
          routeProgressStatus: null,
          arrivedMembers: 0,
          activeMembers: 1,
        ),
        isFalse,
      );
    },
  );

  test('car members submit proposals without replacing the route and cannot approve', () async {
    final fixture = _Fixture();
    fixture.apiClient.memberIsLeader = false;
    fixture.apiClient.stableState = true;
    await fixture.session.restoreActiveRide('ride-1', 'member-1');
    final places = _items(
      await fixture.execute('searchProposalPlaces', {
        'query': 'Destination',
        'kind': 'destination',
      }),
    );
    final submitted = await fixture.execute('proposeRoute', {
      'selectionId': places.single['id'],
    });
    expect(submitted.success, isTrue);
    expect(fixture.session.state.activeRoute?.version, 1);
    expect(
      fixture.apiClient.bodies.where(
        (body) => body['action'] == 'replace_active_route',
      ),
      isEmpty,
    );
    final denied = await fixture.execute('previewRouteProposal', {
      'proposalId': '80000000-0000-4000-8000-000000000005',
    });
    expect(denied.errorCode, 'leader_only');
  });

  for (final loseResponse in [true, false]) {
    test(
      'car replays committed proposal after ${loseResponse ? 'lost response' : 'failed refresh'}',
      () async {
        final fixture = _Fixture();
        fixture.apiClient.proposalRetryFailure = loseResponse
            ? 'response'
            : 'refresh';
        await fixture.session.restoreActiveRide('ride-1', 'member-1');
        final selectionId = _items(
          await fixture.execute('previewRouteProposal', {
            'proposalId': '80000000-0000-4000-8000-000000000005',
          }),
        ).single['id'];
        final command = _command('approveRouteProposal', {
          'selectionId': selectionId,
        }, 900);
        expect((await fixture.controller.execute(command)).success, isFalse);
        expect(fixture.apiClient.proposalCommitted, isTrue);
        fixture.apiClient.initialRouteProgress = {
          'routeVersion': 2,
          'nextStopIndex': 0,
          'status': 'waiting',
          'arrivedMemberIds': <String>[],
        };
        await fixture.session.refresh();
        expect(fixture.session.state.activeRoute?.version, 2);
        final other = await fixture.controller.execute(
          _command('approveRouteProposal', {'selectionId': selectionId}, 901),
        );
        expect(other.success, isFalse);
        expect((await fixture.controller.execute(command)).success, isTrue);
        final attempts = fixture.apiClient.bodies
            .where((body) => body['action'] == 'approve_route_proposal')
            .toList();
        expect(attempts, hasLength(2));
        expect(attempts[1], attempts[0]);
        expect(
          attempts[0]['proposalId'],
          '80000000-0000-4000-8000-000000000005',
        );
        expect(attempts[0]['originLat'], 1.0);
        expect(attempts[0]['originLng'], 2.0);
        expect(attempts[0]['candidate'], {
          ..._route.toJson(),
          'candidateProof': 'opaque-proof',
        });
      },
    );
  }

  test(
    'car rejects new proposal approvals when route or stop state changes',
    () async {
      for (final change in ['version', 'waiting', 'progress']) {
        final fixture = _Fixture();
        fixture.apiClient.stableState = change != 'version';
        await fixture.session.restoreActiveRide('ride-1', 'member-1');
        final selectionId = _items(
          await fixture.execute('previewRouteProposal', {
            'proposalId': '80000000-0000-4000-8000-000000000005',
          }),
        ).single['id'];
        if (change != 'version') {
          fixture.apiClient.initialRouteProgress = {
            'routeVersion': 1,
            'nextStopIndex': change == 'progress' ? 1 : 0,
            'status': change == 'waiting' ? 'waiting' : 'en_route',
            'arrivedMemberIds': <String>[],
          };
        }
        await fixture.session.refresh();
        final result = await fixture.execute('approveRouteProposal', {
          'selectionId': selectionId,
        });
        expect(
          result.errorCode,
          change == 'version'
              ? 'selection_expired'
              : change == 'waiting'
              ? 'stop_waiting'
              : 'stop_progress_changed',
          reason: change,
        );
        expect(result.retryable, isFalse, reason: change);
        expect(
          fixture.apiClient.bodies.where(
            (body) => body['action'] == 'approve_route_proposal',
          ),
          isEmpty,
          reason: change,
        );
      }
    },
  );

  test('car blocks proposal previews while waiting at a stop', () async {
    final fixture = _Fixture();
    fixture.apiClient.initialRouteProgress = {
      'routeVersion': 1,
      'nextStopIndex': 0,
      'status': 'waiting',
      'arrivedMemberIds': <String>[],
    };
    await fixture.session.restoreActiveRide('ride-1', 'member-1');
    final result = await fixture.execute('previewRouteProposal', {
      'proposalId': '80000000-0000-4000-8000-000000000005',
    });
    expect(result.errorCode, 'stop_waiting');
    expect(
      fixture.apiClient.bodies.where(
        (body) => body['action'] == 'preview_route_proposal',
      ),
      isEmpty,
    );
  });

  test('car refuses proposal replay after leadership, membership, user or ride changes', () async {
    for (final change in ['leader', 'member', 'memberUser', 'user', 'ride']) {
      final fixture = _Fixture();
      fixture.apiClient.proposalRetryFailure = 'response';
      fixture.apiClient.stableState = true;
      await fixture.session.restoreActiveRide('ride-1', 'member-1');
      final selectionId = _items(
        await fixture.execute('previewRouteProposal', {
          'proposalId': '80000000-0000-4000-8000-000000000005',
        }),
      ).single['id'];
      final command = _command('approveRouteProposal', {
        'selectionId': selectionId,
      }, 900);
      expect((await fixture.controller.execute(command)).success, isFalse);
      if (change == 'leader') fixture.apiClient.memberIsLeader = false;
      if (change == 'member') fixture.apiClient.memberId = 'member-2';
      if (change == 'memberUser') fixture.apiClient.memberUserId = 'user-2';
      if (change == 'user') fixture.authenticatedUserId = 'user-2';
      if (change == 'ride') fixture.apiClient.rideId = 'ride-2';
      await fixture.session.refresh();
      expect(
        (await fixture.controller.execute(command)).success,
        isFalse,
        reason: change,
      );
      expect(
        fixture.apiClient.bodies.where(
          (body) => body['action'] == 'approve_route_proposal',
        ),
        hasLength(1),
        reason: change,
      );
    }
  });

  test('car retries transient proposal failure and expires used or cleared selections', () async {
    final fixture = _Fixture();
    fixture.apiClient.stableState = true;
    fixture.apiClient.proposalTransientFailure = true;
    await fixture.session.restoreActiveRide('ride-1', 'member-1');
    final selectionId = _items(
      await fixture.execute('previewRouteProposal', {
        'proposalId': '80000000-0000-4000-8000-000000000005',
      }),
    ).single['id'];
    final command = _command('approveRouteProposal', {
      'selectionId': selectionId,
    }, 900);
    final failed = await fixture.controller.execute(command);
    expect(failed.success, isFalse);
    expect(failed.retryable, isTrue);
    expect(
      (await fixture.controller.execute(
        _command('approveRouteProposal', {'selectionId': selectionId}, 901),
      )).errorCode,
      'selection_expired',
    );
    expect(
      fixture.apiClient.bodies.where(
        (body) => body['action'] == 'approve_route_proposal',
      ),
      hasLength(1),
    );
    fixture.apiClient.stableState = false;
    expect((await fixture.controller.execute(command)).success, isTrue);
    expect(
      (await fixture.controller.execute(command)).errorCode,
      'selection_expired',
    );
    expect(
      fixture.apiClient.bodies.where(
        (body) => body['action'] == 'approve_route_proposal',
      ),
      hasLength(2),
    );

    final otherFixture = _Fixture();
    otherFixture.apiClient.proposalRetryFailure = 'response';
    await otherFixture.session.restoreActiveRide('ride-1', 'member-1');
    final otherSelection = _items(
      await otherFixture.execute('previewRouteProposal', {
        'proposalId': '80000000-0000-4000-8000-000000000005',
      }),
    ).single['id'];
    final otherCommand = _command('approveRouteProposal', {
      'selectionId': otherSelection,
    }, 902);
    expect(
      (await otherFixture.controller.execute(otherCommand)).success,
      isFalse,
    );
    otherFixture.controller.handleAuthStateChanged();
    expect(
      (await otherFixture.controller.execute(otherCommand)).errorCode,
      'selection_expired',
    );
    expect(
      otherFixture.apiClient.bodies.where(
        (body) => body['action'] == 'approve_route_proposal',
      ),
      hasLength(1),
    );
  });

  test('a new proposal preview expires an earlier selection', () async {
    final fixture = _Fixture();
    await fixture.session.restoreActiveRide('ride-1', 'member-1');
    final first = _items(
      await fixture.execute('previewRouteProposal', {
        'proposalId': '80000000-0000-4000-8000-000000000005',
      }),
    ).single['id'];
    expect(
      (await fixture.execute('previewRouteProposal', {
        'proposalId': '80000000-0000-4000-8000-000000000006',
      })).success,
      isTrue,
    );
    expect(
      (await fixture.execute('approveRouteProposal', {
        'selectionId': first,
      })).errorCode,
      'selection_expired',
    );
    expect(
      fixture.apiClient.bodies.where(
        (body) => body['action'] == 'approve_route_proposal',
      ),
      isEmpty,
    );
  });

  test(
    'search results expose summaries and route results add map geometry only',
    () async {
      final fixture = _Fixture();
      final search = await fixture.execute('searchPlaces', {
        'query': 'Destination',
      });
      final placeItems = _items(search);

      expect(placeItems, hasLength(1));
      expect(placeItems.single['title'], 'Destination, Test City');
      expect(placeItems.single.containsKey('placeId'), isFalse);

      final routeSearch = await fixture.execute('selectDestination', {
        'selectionId': placeItems.single['id'],
      });
      final routeItems = _items(routeSearch);
      expect(routeItems, hasLength(1));
      expect(routeItems.single['title'], '10 min - 4.2 km');
      final routeItem = _items(routeSearch).single;
      expect(routeItem['encodedPolyline'], 'encoded-private');
      expect(routeItem['distanceM'], 4200);
      expect(routeItem['durationS'], 600);
      final encoded = jsonEncode(routeSearch.data);
      expect(encoded, isNot(contains('route-token-private')));
      expect(encoded, isNot(contains('place-id-private')));
      expect(encoded, isNot(contains('originLat')));
      expect(encoded, isNot(contains('destinationLat')));
    },
  );

  test(
    'selected route is revalidated and handed off through prepared operations',
    () async {
      final fixture = _Fixture();
      final placeItems = _items(
        await fixture.execute('searchPlaces', {'query': 'Destination'}),
      );
      final routeItems = _items(
        await fixture.execute('selectDestination', {
          'selectionId': placeItems.single['id'],
        }),
      );

      final result = await fixture.execute('selectRoute', {
        'selectionId': routeItems.single['id'],
        'displayName': 'Rider One',
      });

      expect(result.success, isTrue);
      expect(fixture.prepared.record?.handoff?.state.name, 'carReady');
      expect(
        fixture.apiClient.bodies.where(
          (body) => body['action'] == 'route_preview',
        ),
        hasLength(2),
      );
      expect(
        (await fixture.recentStore.read('user-1')).single.placeId,
        'place-id-private',
      );
    },
  );

  test(
    'typed origin is used for destination route preview without phone location',
    () async {
      final fixture = _Fixture();
      final origins = _items(
        await fixture.execute('searchPlaces', {'query': 'Origin'}),
      );
      final originResult = await fixture.execute('selectOrigin', {
        'selectionId': origins.single['id'],
      });
      expect(originResult.data?['originName'], 'Origin');

      final destinations = _items(
        await fixture.execute('searchPlaces', {'query': 'Destination'}),
      );
      final routes = _items(
        await fixture.execute('selectDestination', {
          'selectionId': destinations.single['id'],
        }),
      );

      final routeRequest = fixture.apiClient.bodies.singleWhere(
        (body) => body['action'] == 'route_preview',
      );
      expect(routeRequest['originPlaceId'], 'origin-place-private');
      expect(routeRequest['originName'], 'Origin');
      expect(routeRequest['originLat'], 1.0);
      expect(routeRequest['originLng'], 2.0);
      expect(fixture.location.calls, 0);
      expect(routes, hasLength(1));
    },
  );

  test('Join previews first and creates a prepared handoff', () async {
    final fixture = _Fixture();

    final result = await fixture.execute('previewJoin', {
      'code': 'ABCD1234',
      'displayName': 'Rider One',
    });

    expect(result.success, isTrue);
    expect(result.data?['rideStatus'], 'waiting');
    expect(fixture.prepared.record?.handoff?.state.name, 'carReady');
    expect(fixture.apiClient.bodies.map((body) => body['action']), ['preview']);
  });

  test('direct Join uses a valid profile name without exposing it', () async {
    final fixture = _Fixture(profileName: '  Profile Rider  ');
    final result = await fixture.execute('previewJoin', {
      'code': 'ABCD1234',
      'displayName': null,
    });

    expect(result.success, isTrue);
    expect(
      fixture.prepared.record?.draft?.payload['displayName'],
      'Profile Rider',
    );
    expect(jsonEncode(result.data), isNot(contains('Profile Rider')));
  });

  test(
    'direct Create uses the profile name only inside the prepared draft',
    () async {
      final fixture = _Fixture(profileName: 'Profile Rider');
      final places = _items(
        await fixture.execute('searchPlaces', {'query': 'Destination'}),
      );
      final routes = _items(
        await fixture.execute('selectDestination', {
          'selectionId': places.single['id'],
        }),
      );
      final result = await fixture.execute('selectRoute', {
        'selectionId': routes.single['id'],
        'displayName': null,
      });

      expect(result.success, isTrue);
      expect(
        fixture.prepared.record?.draft?.payload['displayName'],
        'Profile Rider',
      );
      expect(jsonEncode(result.data), isNot(contains('Profile Rider')));
    },
  );

  test(
    'direct Join requires a usable profile name when none is entered',
    () async {
      for (final name in [
        'bad\nname',
        '\nRider',
        'bad\u0085name',
        'x' * 33,
        '',
      ]) {
        final fixture = _Fixture(profileName: name);
        final result = await fixture.execute('previewJoin', {
          'code': 'ABCD1234',
          'displayName': null,
        });

        expect(result.errorCode, 'phone_setup_required', reason: name);
        expect(fixture.apiClient.bodies, isEmpty);
      }
    },
  );

  test('direct Join cannot replace an active ride', () async {
    final fixture = _Fixture();
    await fixture.session.restoreActiveRide('ride-1', 'member-1');

    final result = await fixture.execute('previewJoin', {
      'code': 'ABCD1234',
      'displayName': 'Rider One',
    });

    expect(result.errorCode, 'action_not_available');
    expect(fixture.apiClient.bodies.map((body) => body['action']), ['state']);
    expect(fixture.session.state.status, RideSessionStatus.activeRide);
  });

  test('direct Join cannot replace a prepared handoff', () async {
    final fixture = _Fixture();
    final first = await fixture.execute('previewJoin', {
      'code': 'ABCD1234',
      'displayName': 'Rider One',
    });
    final handoff = fixture.prepared.record?.handoff;

    final second = await fixture.execute('previewJoin', {
      'code': 'WXYZ5678',
      'displayName': 'Rider One',
    });

    expect(first.success, isTrue);
    expect(second.errorCode, 'operation_in_progress');
    expect(fixture.prepared.record?.handoff, handoff);
    expect(fixture.apiClient.bodies.map((body) => body['action']), ['preview']);
  });

  test('direct Join rejects a ride activated during preview', () async {
    final fixture = _Fixture();
    fixture.apiClient.previewGate = Completer<Map<String, dynamic>>();
    final pending = fixture.execute('previewJoin', {
      'code': 'ABCD1234',
      'displayName': 'Rider One',
    });
    await Future<void>.delayed(Duration.zero);
    await fixture.session.restoreActiveRide('ride-1', 'member-1');
    fixture.apiClient.previewGate!.complete({'ride': _ride});

    final result = await pending;
    expect(result.errorCode, 'action_not_available');
    expect(fixture.prepared.record?.handoff, isNull);
    expect(fixture.session.state.status, RideSessionStatus.activeRide);
  });

  test(
    'direct Create rejects a ride activated during route validation',
    () async {
      final fixture = _Fixture();
      final places = _items(
        await fixture.execute('searchPlaces', {'query': 'Destination'}),
      );
      final routes = _items(
        await fixture.execute('selectDestination', {
          'selectionId': places.single['id'],
        }),
      );
      fixture.apiClient.routePreviewGate = Completer<Map<String, dynamic>>();
      final pending = fixture.execute('selectRoute', {
        'selectionId': routes.single['id'],
        'displayName': 'Rider One',
      });
      await Future<void>.delayed(Duration.zero);
      await fixture.session.restoreActiveRide('ride-1', 'member-1');
      fixture.apiClient.routePreviewGate!.complete({
        'candidates': [_route.toJson()],
      });

      final result = await pending;
      expect(result.errorCode, 'action_not_available');
      expect(fixture.prepared.record?.handoff, isNull);
      expect(fixture.session.state.status, RideSessionStatus.activeRide);
    },
  );

  test(
    'missing phone location setup fails without reading current location',
    () async {
      final fixture = _Fixture(locationAllowed: false);
      final placeItems = _items(
        await fixture.execute('searchPlaces', {'query': 'Destination'}),
      );

      final result = await fixture.execute('selectDestination', {
        'selectionId': placeItems.single['id'],
      });

      expect(result.errorCode, 'phone_setup_required');
      expect(fixture.location.calls, 0);
    },
  );

  test('stale place selections are rejected', () async {
    final fixture = _Fixture();

    final result = await fixture.execute('selectDestination', {
      'selectionId': 'stale-selection',
    });

    expect(result.errorCode, 'selection_expired');
  });

  test('a newer search invalidates an older in-flight search', () async {
    final fixture = _Fixture();
    fixture.apiClient.placeSearchGate = Completer<Map<String, dynamic>>();
    final older = fixture.execute('searchPlaces', {'query': 'Old destination'});
    await Future<void>.delayed(Duration.zero);

    final newer = await fixture.execute('searchPlaces', {
      'query': 'New destination',
    });
    fixture.apiClient.placeSearchGate!.complete({
      'suggestions': [
        {'placeId': 'old-place', 'description': 'Old destination'},
      ],
    });

    expect(_items(newer), hasLength(1));
    expect((await older).errorCode, 'selection_expired');
  });

  test('an account change invalidates an in-flight search', () async {
    final fixture = _Fixture();
    fixture.apiClient.placeSearchGate = Completer<Map<String, dynamic>>();
    final pending = fixture.execute('searchPlaces', {
      'query': 'Old destination',
    });
    await Future<void>.delayed(Duration.zero);
    fixture.authenticatedUserId = 'user-2';
    fixture.apiClient.placeSearchGate!.complete({
      'suggestions': [
        {'placeId': 'old-place', 'description': 'Old destination'},
      ],
    });

    expect((await pending).errorCode, 'selection_expired');
  });

  test('a newer search invalidates an in-flight route preview', () async {
    final fixture = _Fixture();
    final places = _items(
      await fixture.execute('searchPlaces', {'query': 'Old destination'}),
    );
    fixture.apiClient.routePreviewGate = Completer<Map<String, dynamic>>();
    final older = fixture.execute('selectDestination', {
      'selectionId': places.single['id'],
    });
    await Future<void>.delayed(Duration.zero);

    final newer = await fixture.execute('searchPlaces', {
      'query': 'New destination',
    });
    fixture.apiClient.routePreviewGate!.complete({
      'candidates': [_route.toJson()],
    });

    expect(_items(newer), hasLength(1));
    expect((await older).errorCode, 'selection_expired');
  });

  test('a newer active-ride search invalidates an older search', () async {
    final fixture = _Fixture();
    await fixture.session.restoreActiveRide('ride-1', 'member-1');
    fixture.apiClient.placeSearchGate = Completer<Map<String, dynamic>>();
    final older = fixture.execute('searchActiveRoutePlaces', {
      'query': 'Old destination',
    });
    await Future<void>.delayed(Duration.zero);

    final newer = await fixture.execute('searchActiveRoutePlaces', {
      'query': 'New destination',
    });
    fixture.apiClient.placeSearchGate!.complete({
      'suggestions': [
        {'placeId': 'old-place', 'description': 'Old destination'},
      ],
    });

    expect(_items(newer), hasLength(1));
    expect((await older).errorCode, 'selection_expired');
  });

  test('a newer active-ride search invalidates an old route preview', () async {
    final fixture = _Fixture();
    await fixture.session.restoreActiveRide('ride-1', 'member-1');
    final places = _items(
      await fixture.execute('searchActiveRoutePlaces', {
        'query': 'Old destination',
      }),
    );
    fixture.apiClient.activeRoutePreviewGate =
        Completer<Map<String, dynamic>>();
    final older = fixture.execute('previewActiveRouteForDestination', {
      'selectionId': places.single['id'],
    });
    await Future<void>.delayed(Duration.zero);

    final newer = await fixture.execute('searchActiveRoutePlaces', {
      'query': 'New destination',
    });
    fixture.apiClient.activeRoutePreviewGate!.complete({
      'baseRouteVersion': 1,
      'origin': {'placeId': '', 'name': 'Origin', 'lat': 1.0, 'lng': 2.0},
      'destination': {
        'placeId': 'old-place',
        'name': 'Old destination',
        'lat': 3.0,
        'lng': 4.0,
      },
      'candidates': [_route.toJson()],
    });

    expect(_items(newer), hasLength(1));
    expect((await older).errorCode, 'selection_expired');
  });

  test('car along-route stop preview preserves the itinerary and final destination', () async {
    final fixture = _Fixture();
    fixture.apiClient.initialWaypoints = [
      {
        'placeId': 'planned-stop',
        'name': 'Planned stop',
        'lat': 1.5,
        'lng': 2.5,
      },
    ];
    await fixture.session.restoreActiveRide('ride-1', 'member-1');
    final search = await fixture.execute('searchAlongRoutePlaces', {
      'query': 'fuel',
    });
    final places = _items(search);
    expect(jsonEncode(search.data), isNot(contains('lat')));
    final preview = await fixture.execute('previewActiveRouteForStop', {
      'selectionId': places.single['id'],
    });
    expect(preview.success, isTrue);
    expect(preview.data?['destinationName'], 'Destination');
    final request = fixture.apiClient.bodies.last;
    expect(request['action'], 'active_route_options');
    expect(request.containsKey('destinationPlaceId'), isFalse);
    expect(fixture.session.state.ride?.destinationName, 'Destination');
    expect((request['waypoints'] as List).map((value) => value['placeId']), [
      'planned-stop',
      'fuel-stop',
    ]);
    expect((request['waypoints'] as List).last['stopType'], 'along_route_stop');
    expect(request.containsKey('destinationPlaceId'), isFalse);
    expect(
      fixture.apiClient.bodies.where(
        (body) => body['action'] == 'replace_active_route',
      ),
      isEmpty,
    );
  });

  test(
    'stale car stop indices cannot edit a different waiting revision',
    () async {
      final fixture = _Fixture();
      fixture.apiClient.rideStatus = 'waiting';
      fixture.apiClient.initialWaypoints = [
        {'placeId': 'fuel', 'name': 'Fuel', 'lat': 1.5, 'lng': 2.5},
      ];
      await fixture.session.join('ABCD1234', 'Leader');
      final result = await fixture.execute('previewWaitingRouteEdit', {
        'action': 'remove',
        'stopIndex': 0,
        'routeVersion': 2,
      });
      expect(result.errorCode, 'route_version_mismatch');
      expect(
        fixture.apiClient.bodies.where(
          (body) => body['action'] == 'route_options',
        ),
        isEmpty,
      );
      expect(fixture.session.state.activeRoute?.waypoints.single.name, 'Fuel');
    },
  );

  test('Start cannot race an in-flight waiting route confirmation', () async {
    final fixture = _Fixture();
    fixture.apiClient.rideStatus = 'waiting';
    fixture.apiClient.initialWaypoints = [
      {'placeId': 'fuel', 'name': 'Fuel', 'lat': 1.5, 'lng': 2.5},
    ];
    await fixture.session.join('ABCD1234', 'Leader');
    final preview = _items(
      await fixture.execute('previewWaitingRouteEdit', {
        'action': 'remove',
        'stopIndex': 0,
      }),
    );
    fixture.apiClient.waitingSelectGate = Completer<Map<String, dynamic>>();
    final selecting = fixture.execute('selectWaitingRoute', {
      'selectionId': preview.single['id'],
    });
    await Future<void>.delayed(Duration.zero);
    try {
      await expectLater(
        fixture.session.startRide(),
        throwsA(
          isA<ApiFailure>().having(
            (error) => error.code,
            'code',
            'operation_in_progress',
          ),
        ),
      );
      expect(
        fixture.apiClient.bodies.where((body) => body['action'] == 'start'),
        isEmpty,
      );
    } finally {
      fixture.apiClient.waitingSelectGate!.complete({
        'activeRoute': {..._activeRouteJson, 'version': 2},
      });
      await selecting;
    }
  });

  test('waiting car can search and append a stop before starting', () async {
    final fixture = _Fixture();
    fixture.apiClient.rideStatus = 'waiting';
    await fixture.session.join('ABCD1234', 'Leader');
    final places = _items(
      await fixture.execute('searchWaitingStopPlaces', {'query': 'Fuel'}),
    );
    final preview = await fixture.execute('previewWaitingStop', {
      'selectionId': places.single['id'],
    });
    expect(preview.success, isTrue);
    final applied = await fixture.execute('selectWaitingRoute', {
      'selectionId': _items(preview).single['id'],
    });
    expect(applied.success, isTrue);
    expect(fixture.session.state.activeRoute?.waypoints.single.name, 'Fuel');
    expect(fixture.session.state.ride?.destinationName, 'Destination');
    expect(fixture.session.state.status, RideSessionStatus.waitingRoom);
    expect(fixture.location.calls, 0);
  });

  test('car stop plan preview preserves target and applies metadata only after confirmation', () async {
    final fixture = _Fixture();
    fixture.apiClient.rideStatus = 'waiting';
    fixture.apiClient.initialWaypoints = [
      {'placeId': 'fuel', 'name': 'Fuel', 'lat': 1.5, 'lng': 2.5},
    ];
    await fixture.session.join('ABCD1234', 'Leader');
    final preview = await fixture.execute('previewWaitingRouteEdit', {
      'action': 'plan',
      'stopIndex': 0,
      'category': 'fuel',
      'dwellS': 300,
      'notes': 'Pump 2',
    });
    expect(preview.success, isTrue);
    expect(fixture.session.state.activeRoute?.waypoints.single.dwellS, 0);
    expect(jsonEncode(preview.data), isNot(contains('routeToken')));
    final applied = await fixture.execute('selectWaitingRoute', {
      'selectionId': _items(preview).single['id'],
    });
    expect(applied.success, isTrue);
    final stop = fixture.session.state.activeRoute!.waypoints.single;
    expect(stop.placeId, 'fuel');
    expect(stop.lat, 1.5);
    expect(stop.dwellS, 300);
    expect(stop.category.name, 'fuel');
    expect(stop.notes, 'Pump 2');
    expect(fixture.session.state.ride?.destinationName, 'Destination');
    expect(fixture.session.state.status, RideSessionStatus.waitingRoom);
  });

  test('new waiting preview expires older route selections', () async {
    final fixture = _Fixture();
    fixture.apiClient.rideStatus = 'waiting';
    fixture.apiClient.initialWaypoints = [
      {'placeId': 'fuel', 'name': 'Fuel', 'lat': 1.5, 'lng': 2.5},
      {'placeId': 'rest', 'name': 'Rest', 'lat': 2.0, 'lng': 3.0},
    ];
    await fixture.session.join('ABCD1234', 'Leader');
    final old = _items(
      await fixture.execute('previewWaitingRouteEdit', {
        'action': 'moveUp',
        'stopIndex': 1,
      }),
    );
    await fixture.execute('previewWaitingRouteEdit', {
      'action': 'remove',
      'stopIndex': 0,
    });
    final stale = await fixture.execute('selectWaitingRoute', {
      'selectionId': old.single['id'],
    });
    expect(stale.errorCode, 'selection_expired');
  });

  test(
    'waiting car stop edits preview before selecting without starting the ride',
    () async {
      final fixture = _Fixture();
      fixture.apiClient.rideStatus = 'waiting';
      fixture.apiClient.initialWaypoints = [
        {'placeId': 'fuel', 'name': 'Fuel', 'lat': 1.5, 'lng': 2.5},
        {'placeId': 'rest', 'name': 'Rest', 'lat': 2.0, 'lng': 3.0},
      ];
      await fixture.session.join('ABCD1234', 'Leader');
      final preview = await fixture.execute('previewWaitingRouteEdit', {
        'action': 'moveUp',
        'stopIndex': 1,
      });
      expect(preview.success, isTrue);
      expect(
        fixture.session.state.activeRoute?.waypoints.map((stop) => stop.name),
        ['Fuel', 'Rest'],
      );
      expect(jsonEncode(preview.data), isNot(contains('routeToken')));
      final result = await fixture.execute('selectWaitingRoute', {
        'selectionId': _items(preview).single['id'],
      });
      expect(result.success, isTrue);
      expect(fixture.session.state.status, RideSessionStatus.waitingRoom);
      expect(
        fixture.session.state.activeRoute?.waypoints.map((stop) => stop.name),
        ['Rest', 'Fuel'],
      );
      expect(fixture.session.state.ride?.destinationName, 'Destination');
      expect(
        fixture.apiClient.bodies.where((body) => body['action'] == 'start'),
        isEmpty,
      );
      expect(fixture.location.calls, 0);
    },
  );

  test('car refuses to exceed eight ordered stops', () async {
    final fixture = _Fixture();
    fixture.apiClient.initialWaypoints = List.generate(
      8,
      (index) => {
        'placeId': 'stop-$index',
        'name': 'Stop $index',
        'lat': 1.5,
        'lng': 2.5,
      },
    );
    await fixture.session.restoreActiveRide('ride-1', 'member-1');
    final places = _items(
      await fixture.execute('searchAlongRoutePlaces', {'query': 'fuel'}),
    );
    final result = await fixture.execute('previewActiveRouteForStop', {
      'selectionId': places.single['id'],
    });
    expect(result.errorCode, 'route_waypoint_limit');
    expect(
      fixture.apiClient.bodies.where(
        (body) => body['action'] == 'active_route_options',
      ),
      isEmpty,
    );
  });

  test('car route edits do not replay completed stops', () async {
    final fixture = _Fixture();
    fixture.apiClient.initialWaypoints = [
      {
        'placeId': 'completed',
        'name': 'Completed stop',
        'lat': 1.5,
        'lng': 2.5,
      },
      {
        'placeId': 'remaining',
        'name': 'Remaining stop',
        'lat': 2.0,
        'lng': 3.0,
      },
    ];
    fixture.apiClient.initialRouteProgress = {
      'routeVersion': 1,
      'nextStopIndex': 1,
      'status': 'en_route',
      'arrivedMemberIds': <String>[],
    };
    await fixture.session.restoreActiveRide('ride-1', 'member-1');
    final places = _items(
      await fixture.execute('searchAlongRoutePlaces', {'query': 'fuel'}),
    );
    final result = await fixture.execute('previewActiveRouteForStop', {
      'selectionId': places.single['id'],
    });
    expect(result.success, isTrue);
    expect(fixture.apiClient.bodies.last['expectedStopIndex'], 1);
    expect(
      (fixture.apiClient.bodies.last['waypoints'] as List).map(
        (value) => value['placeId'],
      ),
      ['remaining', 'fuel-stop'],
    );
  });

  test('car rejects missing progress for base or proposed stops', () async {
    for (final hasBaseStop in [false, true]) {
      final fixture = _Fixture();
      fixture.apiClient.initialRouteProgress = null;
      if (hasBaseStop) {
        fixture.apiClient.initialWaypoints = [
          {'placeId': 'planned', 'name': 'Planned', 'lat': 1.0, 'lng': 2.0},
        ];
      }
      await fixture.session.restoreActiveRide('ride-1', 'member-1');
      final result = hasBaseStop
          ? await fixture.execute('previewActiveRoute', {})
          : await fixture.execute('previewActiveRouteForStop', {
              'selectionId': _items(
                await fixture.execute('searchAlongRoutePlaces', {
                  'query': 'fuel',
                }),
              ).single['id'],
            });
      expect(result.errorCode, 'stop_progress_changed');
      expect(result.retryable, isFalse);
      expect(
        fixture.apiClient.bodies.where(
          (body) => body['action'] == 'active_route_options',
        ),
        isEmpty,
      );
    }
  });

  test(
    'car destination selection expires when stop progress changes',
    () async {
      final fixture = _Fixture();
      fixture.apiClient.stableState = true;
      fixture.apiClient.initialWaypoints = [
        {'placeId': 'planned', 'name': 'Planned', 'lat': 1.0, 'lng': 2.0},
      ];
      await fixture.session.restoreActiveRide('ride-1', 'member-1');
      final places = _items(
        await fixture.execute('searchActiveRoutePlaces', {
          'query': 'Destination',
        }),
      );
      fixture.apiClient.initialRouteProgress = {
        'routeVersion': 1,
        'nextStopIndex': 1,
        'status': 'en_route',
        'arrivedMemberIds': <String>[],
      };
      await fixture.session.refresh();
      final result = await fixture.execute('previewActiveRouteForDestination', {
        'selectionId': places.single['id'],
      });
      expect(result.errorCode, 'stop_progress_changed');
      expect(
        fixture.apiClient.bodies.where(
          (body) => body['action'] == 'active_route_options',
        ),
        isEmpty,
      );
    },
  );

  test(
    'car blocks previews while waiting and preserves backend stop errors',
    () async {
      final fixture = _Fixture();
      fixture.apiClient.initialRouteProgress = {
        'routeVersion': 1,
        'nextStopIndex': 0,
        'status': 'waiting',
        'arrivedMemberIds': <String>[],
      };
      await fixture.session.restoreActiveRide('ride-1', 'member-1');
      final waiting = await fixture.execute('previewActiveRoute', {});
      expect(waiting.errorCode, 'stop_waiting');
      expect(waiting.retryable, isFalse);

      for (final code in ['stop_waiting', 'stop_progress_changed']) {
        final backendFixture = _Fixture();
        backendFixture.apiClient.activeRouteError = code;
        await backendFixture.session.restoreActiveRide('ride-1', 'member-1');
        final response = await backendFixture.execute('previewActiveRoute', {});
        expect(response.errorCode, code);
        expect(response.retryable, isFalse);
      }
    },
  );

  test(
    'car discards an in-flight preview after stop progress changes',
    () async {
      final fixture = _Fixture();
      fixture.apiClient.stableState = true;
      fixture.apiClient.initialWaypoints = [
        {'placeId': 'planned', 'name': 'Planned', 'lat': 1.0, 'lng': 2.0},
      ];
      fixture.apiClient.activeRoutePreviewGate =
          Completer<Map<String, dynamic>>();
      await fixture.session.restoreActiveRide('ride-1', 'member-1');
      final pending = fixture.execute('previewActiveRoute', {});
      await Future<void>.delayed(Duration.zero);
      expect(fixture.apiClient.bodies.last['expectedStopIndex'], 0);
      fixture.apiClient.initialRouteProgress = {
        'routeVersion': 1,
        'nextStopIndex': 1,
        'status': 'en_route',
        'arrivedMemberIds': <String>[],
      };
      await fixture.session.refresh();
      fixture.apiClient.activeRoutePreviewGate!.complete({
        'baseRouteVersion': 1,
        'origin': {'placeId': '', 'name': 'Origin', 'lat': 1.0, 'lng': 2.0},
        'destination': {
          'placeId': 'destination',
          'name': 'Destination',
          'lat': 3.0,
          'lng': 4.0,
        },
        'candidates': [_route.toJson()],
      });
      expect((await pending).errorCode, 'stop_progress_changed');
    },
  );

  for (final loseResponse in [true, false]) {
    test(
      'car replays committed route after ${loseResponse ? 'lost response' : 'failed refresh'}',
      () async {
        final fixture = _Fixture();
        fixture.apiClient.retryFailure = loseResponse ? 'response' : 'refresh';
        await fixture.session.restoreActiveRide('ride-1', 'member-1');
        final selectionId = _items(
          await fixture.execute('previewActiveRoute', {}),
        ).single['id'];
        final command = _command('replaceActiveRoute', {
          'selectionId': selectionId,
        }, 900);
        expect((await fixture.controller.execute(command)).success, isFalse);
        fixture.apiClient.initialRouteProgress = {
          'routeVersion': 2,
          'nextStopIndex': 0,
          'status': 'waiting',
          'arrivedMemberIds': <String>[],
        };
        await fixture.session.refresh();
        final other = await fixture.controller.execute(
          _command('replaceActiveRoute', {'selectionId': selectionId}, 901),
        );
        expect(other.success, isFalse);
        final result = await fixture.controller.execute(command);
        expect(result.success, isTrue);
        final attempts = fixture.apiClient.bodies
            .where((body) => body['action'] == 'replace_active_route')
            .toList();
        expect(attempts, hasLength(2));
        expect(attempts[1], attempts[0]);
      },
    );
  }

  test('car rejects confirmation after stop progress changes', () async {
    final fixture = _Fixture();
    fixture.apiClient.stableState = true;
    fixture.apiClient.initialWaypoints = [
      {'placeId': 'planned', 'name': 'Planned', 'lat': 1.0, 'lng': 2.0},
    ];
    await fixture.session.restoreActiveRide('ride-1', 'member-1');
    final preview = await fixture.execute('previewActiveRoute', {});
    final selectionId = _items(preview).single['id'];
    fixture.apiClient.initialRouteProgress = {
      'routeVersion': 1,
      'nextStopIndex': 1,
      'status': 'en_route',
      'arrivedMemberIds': <String>[],
    };
    await fixture.session.refresh();
    final result = await fixture.execute('replaceActiveRoute', {
      'selectionId': selectionId,
    });
    expect(result.errorCode, 'stop_progress_changed');
    expect(
      fixture.apiClient.bodies.where(
        (body) => body['action'] == 'replace_active_route',
      ),
      isEmpty,
    );
  });

  test(
    'car rejects an unattempted preview after route version changes',
    () async {
      final fixture = _Fixture();
      await fixture.session.restoreActiveRide('ride-1', 'member-1');
      final selectionId = _items(
        await fixture.execute('previewActiveRoute', {}),
      ).single['id'];
      await fixture.session.refresh();
      final result = await fixture.execute('replaceActiveRoute', {
        'selectionId': selectionId,
      });
      expect(result.success, isFalse);
      expect(
        fixture.apiClient.bodies.where(
          (body) => body['action'] == 'replace_active_route',
        ),
        isEmpty,
      );
    },
  );

  test(
    'car refuses replay after membership, identity or ride changes',
    () async {
      for (final change in ['member', 'user', 'ride']) {
        final fixture = _Fixture();
        fixture.apiClient.retryFailure = 'response';
        fixture.apiClient.stableState = true;
        await fixture.session.restoreActiveRide('ride-1', 'member-1');
        final selectionId = _items(
          await fixture.execute('previewActiveRoute', {}),
        ).single['id'];
        final command = _command('replaceActiveRoute', {
          'selectionId': selectionId,
        }, 900);
        expect((await fixture.controller.execute(command)).success, isFalse);
        if (change == 'member') fixture.apiClient.memberIsLeader = false;
        if (change == 'ride') fixture.apiClient.rideId = 'ride-2';
        if (change == 'user') fixture.authenticatedUserId = 'user-2';
        await fixture.session.refresh();
        expect(
          (await fixture.controller.execute(command)).success,
          isFalse,
          reason: change,
        );
        expect(
          fixture.apiClient.bodies.where(
            (body) => body['action'] == 'replace_active_route',
          ),
          hasLength(1),
          reason: change,
        );
      }
    },
  );

  test('active stop plan edit previews only remaining stops and applies on confirmation', () async {
    final fixture = _Fixture();
    fixture.apiClient.initialWaypoints = [
      {'placeId': 'completed', 'name': 'Completed', 'lat': 1.0, 'lng': 2.0},
      {
        'placeId': 'fuel',
        'name': 'Fuel',
        'lat': 1.5,
        'lng': 2.5,
        'category': 'fuel',
        'dwellS': 0,
      },
      {'placeId': 'rest', 'name': 'Rest', 'lat': 2.0, 'lng': 3.0},
    ];
    fixture.apiClient.initialRouteProgress = {
      'routeVersion': 1,
      'nextStopIndex': 1,
      'status': 'en_route',
      'arrivedMemberIds': <String>[],
    };
    await fixture.session.restoreActiveRide('ride-1', 'member-1');
    final preview = await fixture.execute('previewActiveStopPlanEdit', {
      'action': 'plan',
      'routeVersion': 1,
      'stopIndex': 1,
      'category': 'rest',
      'dwellS': 900,
      'notes': 'Meet at exit',
    });
    expect(preview.success, isTrue);
    final request = fixture.apiClient.bodies.last;
    expect(request['action'], 'active_route_options');
    final waypoints = request['waypoints'] as List;
    expect(waypoints.map((stop) => stop['placeId']), ['fuel', 'rest']);
    expect(waypoints.first['placeId'], 'fuel');
    expect(waypoints.first['dwellS'], 900);
    expect(waypoints.first['notes'], 'Meet at exit');
    expect(fixture.session.state.activeRoute!.waypoints[1].dwellS, 0);
    expect(
      fixture.apiClient.bodies.where(
        (body) => body['action'] == 'replace_active_route',
      ),
      isEmpty,
    );
    final applied = await fixture.execute('replaceActiveRoute', {
      'selectionId': _items(preview).single['id'],
    });
    expect(applied.success, isTrue);
    final replacementRequest = fixture.apiClient.bodies.lastWhere(
      (body) => body['action'] == 'replace_active_route',
    );
    expect(replacementRequest['waypoints'], waypoints);
    expect(
      (replacementRequest['candidate'] as Map)['candidateProof'],
      'opaque-proof',
    );
  });

  test(
    'car stop editor rejects an index from before progress changed',
    () async {
      final fixture = _Fixture();
      fixture.apiClient.initialWaypoints = [
        {'placeId': 'one', 'name': 'One', 'lat': 1.0, 'lng': 2.0},
        {'placeId': 'two', 'name': 'Two', 'lat': 1.5, 'lng': 2.5},
      ];
      fixture.apiClient.initialRouteProgress = {
        'routeVersion': 1,
        'nextStopIndex': 1,
        'status': 'en_route',
        'arrivedMemberIds': <String>[],
      };
      await fixture.session.restoreActiveRide('ride-1', 'member-1');
      final response = await fixture.execute('previewActiveStopPlanEdit', {
        'action': 'remove',
        'routeVersion': 1,
        'stopIndex': 0,
      });
      expect(response.errorCode, 'stop_progress_changed');
      expect(
        fixture.apiClient.bodies.where(
          (body) => body['action'] == 'active_route_options',
        ),
        isEmpty,
      );
    },
  );

  test(
    'active stop removal is leader-only and route-version guarded',
    () async {
      final fixture = _Fixture();
      fixture.apiClient.initialWaypoints = [
        {'placeId': 'fuel', 'name': 'Fuel', 'lat': 1.5, 'lng': 2.5},
      ];
      await fixture.session.restoreActiveRide('ride-1', 'member-1');
      final stale = await fixture.execute('previewActiveStopPlanEdit', {
        'action': 'remove',
        'routeVersion': 2,
        'stopIndex': 0,
      });
      expect(stale.errorCode, 'route_version_mismatch');
      expect(
        fixture.apiClient.bodies.where(
          (body) => body['action'] == 'active_route_options',
        ),
        isEmpty,
      );

      fixture.apiClient.memberIsLeader = false;
      await fixture.session.refresh();
      final denied = await fixture.execute('previewActiveStopPlanEdit', {
        'action': 'remove',
        'routeVersion': 1,
        'stopIndex': 0,
      });
      expect(denied.errorCode, 'leader_only');
      expect(
        fixture.apiClient.bodies.where(
          (body) => body['action'] == 'active_route_options',
        ),
        isEmpty,
      );
    },
  );

  test(
    'Android Auto route search previews and replaces through shared ride state',
    () async {
      final fixture = _Fixture();
      await fixture.session.restoreActiveRide('ride-1', 'member-1');
      final placeItems = _items(
        await fixture.execute('searchActiveRoutePlaces', {
          'query': 'New destination',
        }),
      );
      final routeItems = _items(
        await fixture.execute('previewActiveRouteForDestination', {
          'selectionId': placeItems.single['id'],
        }),
      );

      final result = await fixture.execute('replaceActiveRoute', {
        'selectionId': routeItems.single['id'],
      });

      expect(result.success, isTrue);
      expect(fixture.session.state.ride?.destinationName, 'New destination');
      expect(fixture.session.state.activeRoute?.version, 2);
      expect(fixture.apiClient.bodies.map((body) => body['action']), [
        'state',
        'place_search',
        'active_route_options',
        'replace_active_route',
        'state',
      ]);
    },
  );
}

List<Map<Object?, Object?>> _items(CarRuntimeResponse response) =>
    (response.data!['items'] as List).cast<Map<Object?, Object?>>();

CarRuntimeCommand _command(String type, Map<String, Object?> payload, int id) =>
    CarRuntimeCommand.fromChannel({
      'protocolVersion': 3,
      'operationId':
          '123e4567-e89b-42d3-a456-426614174${id.toString().padLeft(3, '0')}',
      'type': type,
      'payload': payload,
    });

final class _Fixture {
  _Fixture({bool locationAllowed = true, this.profileName})
    : apiClient = _FakeRideApiClient(),
      recentStore = MemoryCarRecentDestinationStore(),
      location = _FakeLocationProvider(),
      _gate = _FakeReadinessGate(locationAllowed);
  final _FakeRideApiClient apiClient;
  final MemoryCarRecentDestinationStore recentStore;
  final _FakeLocationProvider location;
  final _FakeReadinessGate _gate;
  final String? profileName;
  String? authenticatedUserId = 'user-1';
  late final RideApi rideApi = RideApi(apiClient);
  late final RideSessionController session = RideSessionController(rideApi);
  late final CarPreparedOperationController prepared =
      CarPreparedOperationController(
        rideApi: rideApi,
        sessionController: session,
        store: MemoryCarPreparedOperationStore(),
        currentUserId: () => authenticatedUserId,
        newId: () => 'handoff-id',
      );
  late final CarDirectOperationController controller =
      CarDirectOperationController(
        rideApi: rideApi,
        sessionController: session,
        preparedOperationController: prepared,
        currentLocationProvider: location,
        phoneSetupGate: _gate,
        recentDestinationStore: recentStore,
        currentUserId: () => authenticatedUserId,
        currentProfileDisplayName: () => profileName,
      );
  int _nextId = 0;

  Future<CarRuntimeResponse> execute(
    String type,
    Map<String, Object?> payload,
  ) => controller.execute(
    _command(type, {
      ...payload,
      if (type == 'previewWaitingRouteEdit' &&
          !payload.containsKey('routeVersion'))
        'routeVersion': session.state.activeRoute?.version ?? 1,
    }, _nextId++),
  );
}

final class _FakeRideApiClient implements RideApiClient {
  final List<Map<String, dynamic>> bodies = [];
  List<Map<String, Object?>> initialWaypoints = [];
  Map<String, Object?>? initialRouteProgress = {
    'routeVersion': 1,
    'nextStopIndex': 0,
    'status': 'en_route',
    'arrivedMemberIds': <String>[],
  };
  String rideStatus = 'active';
  String rideId = 'ride-1';
  bool memberIsLeader = true;
  String memberId = 'member-1';
  String memberUserId = 'user-1';
  bool stableState = false;
  final List<Map<String, dynamic>> proposals = [];
  int _stateReads = 0;
  Completer<Map<String, dynamic>>? previewGate;
  Completer<Map<String, dynamic>>? routePreviewGate;
  Completer<Map<String, dynamic>>? placeSearchGate;
  Completer<Map<String, dynamic>>? activeRoutePreviewGate;
  String? activeRouteError;
  String? retryFailure;
  String? proposalRetryFailure;
  bool proposalCommitted = false;
  String? committedProposalRequest;
  bool proposalTransientFailure = false;
  bool replacementCommitted = false;
  bool failNextState = false;
  Completer<Map<String, dynamic>>? waitingSelectGate;

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async {
    bodies.add(body);
    if (body['action'] == 'state' && failNextState) {
      failNextState = false;
      throw const ApiFailure('Refresh failed');
    }
    if (body['action'] == 'replace_active_route' &&
        retryFailure != null &&
        !replacementCommitted) {
      replacementCommitted = true;
      if (retryFailure == 'response') throw const ApiFailure('Response lost');
      failNextState = true;
    }
    if (body['action'] == 'approve_route_proposal' &&
        proposalTransientFailure) {
      proposalTransientFailure = false;
      throw const ApiFailure('Transient failure');
    }
    if (body['action'] == 'approve_route_proposal' &&
        proposalRetryFailure != null &&
        !proposalCommitted) {
      proposalCommitted = true;
      committedProposalRequest = jsonEncode(body);
      if (proposalRetryFailure == 'response') {
        throw const ApiFailure('Response lost');
      }
      failNextState = true;
    }
    if (body['action'] == 'approve_route_proposal' &&
        proposalCommitted &&
        jsonEncode(body) != committedProposalRequest) {
      throw ApiFailure.fromBackendCode('proposal_payload_mismatch');
    }
    if (body['action'] == 'active_route_options' && activeRouteError != null) {
      throw ApiFailure.fromBackendCode(activeRouteError!);
    }
    if (body['action'] == 'select_route' && waitingSelectGate != null) {
      return waitingSelectGate!.future;
    }
    if (body['action'] == 'place_search' &&
        body['input'] == 'Old destination' &&
        placeSearchGate != null) {
      return placeSearchGate!.future;
    }
    if (body['action'] == 'preview' && previewGate != null) {
      return previewGate!.future;
    }
    if (body['action'] == 'route_preview' && routePreviewGate != null) {
      return routePreviewGate!.future;
    }
    if (body['action'] == 'active_route_options' &&
        activeRoutePreviewGate != null) {
      return activeRoutePreviewGate!.future;
    }
    return switch (body['action']) {
      'propose_route' => _proposalResponse(body),
      'list_route_proposals' => {'proposals': proposals},
      'preview_route_proposal' => {
        'baseRouteVersion': 1,
        'origin': {'placeId': '', 'name': 'Origin', 'lat': 1.0, 'lng': 2.0},
        'destination': {
          'placeId': 'destination',
          'name': 'Destination',
          'lat': 3.0,
          'lng': 4.0,
        },
        'waypoints': <Object?>[],
        'candidates': [
          {..._route.toJson(), 'candidateProof': 'opaque-proof'},
        ],
      },
      'approve_route_proposal' => {
        'activeRoute': {..._activeRouteJson, 'version': 2},
      },
      'along_route_search' => {
        'baseRouteVersion': 1,
        'places': [
          {'placeId': 'fuel-stop', 'name': 'Fuel stop', 'lat': 2.0, 'lng': 3.0},
        ],
      },
      'place_search' => {
        'suggestions': [
          {
            'placeId': body['input'] == 'Origin'
                ? 'origin-place-private'
                : body['input'] == 'Fuel'
                ? 'fuel-place-private'
                : 'place-id-private',
            'description': '${body['input']}, Test City',
          },
        ],
      },
      'place_details' => {
        'place': {
          'placeId': body['placeId'] == 'origin-place-private'
              ? 'origin-place-private'
              : 'place-id-private',
          'name': body['placeId'] == 'origin-place-private'
              ? 'Origin'
              : body['placeId'] == 'fuel-place-private'
              ? 'Fuel'
              : 'Destination',
          'lat': body['placeId'] == 'origin-place-private' ? 1.0 : 3.0,
          'lng': body['placeId'] == 'origin-place-private' ? 2.0 : 4.0,
        },
      },
      'route_preview' => {
        'candidates': [_route.toJson()],
      },
      'route_options' => {
        'candidates': [_route.toJson()],
      },
      'select_route' => _selectWaitingRoute(body),
      'active_route_options' => {
        'baseRouteVersion': 1,
        'origin': {
          'placeId': '',
          'name': 'Current location',
          'lat': 1.0,
          'lng': 2.0,
        },
        'destination': {
          'placeId': 'place-id-private',
          'name': body.containsKey('destinationPlaceId')
              ? 'New destination'
              : 'Destination',
          'lat': 3.0,
          'lng': 4.0,
        },
        'waypoints': body['waypoints'],
        'candidates': [
          {..._route.toJson(), 'candidateProof': 'opaque-proof'},
        ],
      },
      'replace_active_route' => {
        'activeRoute': {..._activeRouteJson, 'version': 2},
      },
      'state' || 'join' => {
        'ride': {
          ..._ride,
          'id': rideId,
          'status': rideStatus,
          'routeProposals': proposals,
          'destinationName':
              _stateReads++ == 0 || rideStatus == 'waiting' || stableState
              ? 'Destination'
              : 'New destination',
          'activeRouteVersion': _stateReads == 1 || stableState ? 1 : 2,
        },
        'activeRoute': _stateReads <= 1 || stableState
            ? {..._activeRouteJson, 'waypoints': initialWaypoints}
            : {
                ..._activeRouteJson,
                'version': 2,
                'waypoints': initialWaypoints,
              },
        'members': [
          {
            ..._leaderMemberJson,
            'id': memberId,
            'userId': memberUserId,
            'role': memberIsLeader ? 'leader' : 'rider',
          },
        ],
        'locations': <Object?>[],
        'events': <Object?>[],
        'myMemberId': memberId,
        'routeProgress': initialRouteProgress,
      },
      'preview' => {'ride': _ride},
      _ => throw StateError('Unexpected Ride API action: ${body['action']}'),
    };
  }

  Map<String, dynamic> _proposalResponse(Map<String, dynamic> body) {
    final proposal = <String, dynamic>{
      'proposalId': body['proposalId'],
      'rideId': 'ride-1',
      'proposerMemberId': 'member-1',
      'proposerName': 'Rider',
      'baseRouteVersion': 1,
      'kind': body['kind'],
      'place': {
        'placeId': body['placeId'],
        'name': 'Requested place',
        'lat': 1.0,
        'lng': 2.0,
      },
      'status': 'pending',
      'createdAt': '2026-12-06T00:00:00Z',
      'expiresAt': '2100-12-06T00:10:00Z',
      'appliedRouteVersion': null,
    };
    proposals.add(proposal);
    return {'proposal': proposal};
  }

  Map<String, dynamic> _selectWaitingRoute(Map<String, dynamic> body) {
    initialWaypoints = (body['waypoints'] as List)
        .map((value) => Map<String, Object?>.from(value as Map))
        .toList();
    return {
      'activeRoute': {
        ..._activeRouteJson,
        'version': 2,
        'waypoints': initialWaypoints,
      },
    };
  }
}

final class _FakeLocationProvider implements CurrentLocationProvider {
  int calls = 0;

  @override
  Future<DeviceLocation> getCurrentLocation() async {
    calls++;
    return const DeviceLocation(latitude: 1.0, longitude: 2.0);
  }
}

final class _FakeReadinessGate implements CarPhoneSetupReadinessGate {
  const _FakeReadinessGate(this.allowed);

  final bool allowed;

  @override
  Future<CarPhoneSetupReadiness> readinessFor(
    CarPhoneSetupOperation operation, {
    bool usesCurrentLocation = false,
  }) async => allowed
      ? const CarPhoneSetupReadiness.allowed()
      : const CarPhoneSetupReadiness.required(['backgroundLocation']);
}
