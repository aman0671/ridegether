import 'package:flutter/material.dart';

import '../../../core/api/api_failure.dart';
import '../../android_auto/application/car_phone_setup_gate.dart';
import '../../navigation/application/current_location_provider.dart';
import '../application/ride_session_controller.dart';
import '../data/ride_api.dart';
import '../domain/canonical_route.dart';
import '../domain/route_candidate.dart';
import '../domain/route_proposal.dart';
import 'route_waypoint_picker_sheet.dart';

class RouteProposalSheet extends StatefulWidget {
  const RouteProposalSheet({
    super.key,
    required this.rideApi,
    required this.sessionController,
    this.currentLocationProvider,
    this.phoneSetupGate,
  });
  final RideApi rideApi;
  final RideSessionController sessionController;
  final CurrentLocationProvider? currentLocationProvider;
  final CarPhoneSetupReadinessGate? phoneSetupGate;
  @override
  State<RouteProposalSheet> createState() => _RouteProposalSheetState();
}

class _RouteProposalSheetState extends State<RouteProposalSheet> {
  RouteProposalKind _kind = RouteProposalKind.destination;
  RouteProposal? _reviewing;
  List<RouteCandidate> _candidates = const [];
  DeviceLocation? _origin;
  bool _busy = false;
  String? _error;
  bool get _leader => widget.sessionController.state.members.any(
    (member) =>
        member.id == widget.sessionController.state.myMemberId &&
        member.isLeader,
  );

  @override
  void initState() {
    super.initState();
    widget.sessionController.addListener(_changed);
  }

  @override
  void dispose() {
    widget.sessionController.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    setState(() {
      if (_reviewing != null &&
          _reviewing!.baseRouteVersion !=
              widget.sessionController.state.activeRoute?.version) {
        _candidates = const [];
        _reviewing = null;
        if (!_busy) {
          _error = 'The group route changed. Review the current requests.';
        }
      }
    });
  }

  Future<void> _request() async {
    final state = widget.sessionController.state;
    final ride = state.ride;
    final version = state.activeRoute?.version;
    if (_busy || ride == null || version == null) return;
    final selected = await showModalBottomSheet<RouteWaypoint>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => RouteWaypointPickerSheet(
        rideApi: widget.rideApi,
        rideId: _kind == RouteProposalKind.alongRouteStop ? ride.id : null,
        routeVersion: _kind == RouteProposalKind.alongRouteStop
            ? version
            : null,
        currentLocationProvider: widget.currentLocationProvider,
        phoneSetupGate: widget.phoneSetupGate,
      ),
    );
    if (!mounted || selected == null) return;
    if (widget.sessionController.state.activeRoute?.version != version ||
        widget.sessionController.state.ride?.id != ride.id) {
      setState(() => _error = 'The group route changed. Search again.');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          _kind == RouteProposalKind.destination
              ? 'Request destination?'
              : 'Request stop?',
        ),
        content: Text(selected.name),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Send request'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await _operation(() async {
      await widget.sessionController.proposeRoute(
        kind: _kind,
        placeId: selected.placeId,
        stopPlan: _kind == RouteProposalKind.alongRouteStop ? selected : null,
      );
    });
  }

  Future<void> _operation(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on ApiFailure catch (failure) {
      if (mounted) setState(() => _error = failure.message);
    } on Object {
      if (mounted) {
        setState(() => _error = 'Could not complete the request. Try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _preview(RouteProposal proposal) => _operation(() async {
    final readiness =
        await (widget.phoneSetupGate ?? CarPhoneSetupGate.permissionHandler())
            .readinessFor(CarPhoneSetupOperation.navigation);
    if (!readiness.allowed) {
      throw const ApiFailure(
        'Complete location setup on phone.',
        code: 'phone_setup_required',
      );
    }
    final origin =
        await (widget.currentLocationProvider ??
                const CarCurrentLocationProvider())
            .getCurrentLocation();
    final preview = await widget.rideApi.previewRouteProposal(
      rideId: proposal.rideId,
      proposalId: proposal.id,
      originLat: origin.latitude,
      originLng: origin.longitude,
    );
    if (!mounted) return;
    setState(() {
      _reviewing = proposal;
      _origin = origin;
      _candidates = preview.candidates;
    });
  });
  Future<void> _approve(RouteCandidate candidate) async {
    final proposal = _reviewing;
    final origin = _origin;
    if (proposal == null || origin == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Approve group route request?'),
        content: Text(proposal.place.name),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Approve route'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await _operation(() async {
      await widget.sessionController.approveRouteProposal(
        proposal.id,
        originLat: origin.latitude,
        originLng: origin.longitude,
        candidate: candidate,
      );
      if (mounted) {
        setState(() {
          _reviewing = null;
          _candidates = const [];
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.sessionController.state;
    final proposals = state.ride?.routeProposals ?? const <RouteProposal>[];
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * .75,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: ListView(
          children: [
            Text(
              'Route requests',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (!_leader) ...[
              const SizedBox(height: 12),
              SegmentedButton<RouteProposalKind>(
                segments: const [
                  ButtonSegment(
                    value: RouteProposalKind.destination,
                    label: Text('Destination'),
                    icon: Icon(Icons.flag_outlined),
                  ),
                  ButtonSegment(
                    value: RouteProposalKind.alongRouteStop,
                    label: Text('Along route'),
                    icon: Icon(Icons.add_location_alt_outlined),
                  ),
                ],
                selected: {_kind},
                onSelectionChanged: _busy
                    ? null
                    : (values) => setState(() => _kind = values.single),
              ),
              FilledButton.icon(
                onPressed: _busy ? null : _request,
                icon: const Icon(Icons.search_rounded),
                label: const Text('Choose place'),
              ),
            ],
            if (_busy) const LinearProgressIndicator(),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (proposals.isEmpty)
              const ListTile(title: Text('No route requests')),
            for (final proposal in proposals)
              ListTile(
                title: Text(proposal.place.name),
                subtitle: Text(
                  '${proposal.proposerName} - ${proposal.status.name}'
                  '${proposal.kind == RouteProposalKind.alongRouteStop ? ' - ${proposal.place.categoryLabel}, ${(proposal.place.dwellS / 60).ceil()} min' : ''}'
                  '${proposal.place.notes.isEmpty ? '' : ' - ${proposal.place.notes}'}',
                ),
                trailing: proposal.isPendingAt(DateTime.now())
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_leader) ...[
                            IconButton(
                              tooltip: 'Review request',
                              onPressed: _busy
                                  ? null
                                  : () => _preview(proposal),
                              icon: const Icon(Icons.alt_route_rounded),
                            ),
                            IconButton(
                              tooltip: 'Reject request',
                              onPressed: _busy
                                  ? null
                                  : () => _operation(
                                      () => widget.sessionController
                                          .resolveRouteProposal(
                                            proposal.id,
                                            'reject',
                                          ),
                                    ),
                              icon: const Icon(Icons.close_rounded),
                            ),
                          ] else if (proposal.proposerMemberId ==
                              state.myMemberId)
                            IconButton(
                              tooltip: 'Cancel request',
                              onPressed: _busy
                                  ? null
                                  : () => _operation(
                                      () => widget.sessionController
                                          .resolveRouteProposal(
                                            proposal.id,
                                            'cancel',
                                          ),
                                    ),
                              icon: const Icon(Icons.close_rounded),
                            ),
                        ],
                      )
                    : null,
              ),
            if (_reviewing != null)
              Text('Requested: ${_reviewing!.place.name}'),
            for (final candidate in _candidates)
              ListTile(
                title: Text(
                  '${(candidate.durationS / 60).ceil()} min - ${(candidate.distanceM / 1000).toStringAsFixed(1)} km',
                ),
                trailing: IconButton(
                  tooltip: 'Approve route',
                  onPressed: _busy ? null : () => _approve(candidate),
                  icon: const Icon(Icons.check_rounded),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
