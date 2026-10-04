import 'package:flutter/material.dart';

import '../../../core/theme/ride_gether_colors.dart';
import '../../../core/theme/ride_gether_spacing.dart';
import '../domain/route_candidate.dart';

class RouteCandidatePicker extends StatelessWidget {
  const RouteCandidatePicker({
    super.key,
    required this.candidates,
    required this.selectedIndex,
    required this.onSelected,
  });

  final List<RouteCandidate> candidates;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 92,
    child: ListView.builder(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      itemCount: candidates.length,
      itemBuilder: (context, index) {
        final candidate = candidates[index];
        final selected = index == selectedIndex;
        return SizedBox(
          width: 170,
          child: Card(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(RideGetherRadii.card),
              side: BorderSide(
                color: selected
                    ? RideGetherColors.borderFocus
                    : RideGetherColors.borderSubtle,
                width: selected ? 1.6 : 1,
              ),
            ),
            child: InkWell(
              key: Key('routeCandidate$index'),
              onTap: () => onSelected(index),
              borderRadius: BorderRadius.circular(RideGetherRadii.card),
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      'Route ${index + 1}',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    Text(
                      '${(candidate.durationS / 60).round()} min  \u2022  '
                      '${(candidate.distanceM / 1000).toStringAsFixed(1)} km',
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    ),
  );
}
