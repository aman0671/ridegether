import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

const carRecentDestinationLimit = 5;

final class CarRecentDestination {
  const CarRecentDestination({required this.placeId, required this.name});

  final String placeId;
  final String name;

  Map<String, Object?> toJson() => {'placeId': placeId, 'name': name};

  factory CarRecentDestination.fromJson(Map<Object?, Object?> json) {
    final placeId = json['placeId'];
    final name = json['name'];
    if (placeId is! String ||
        placeId.isEmpty ||
        name is! String ||
        name.isEmpty) {
      throw const FormatException('Invalid recent destination');
    }
    return CarRecentDestination(placeId: placeId, name: name);
  }
}

abstract interface class CarRecentDestinationStore {
  Future<List<CarRecentDestination>> read(String userId);
  Future<void> save(String userId, CarRecentDestination destination);
  Future<void> clear();
}

final class MemoryCarRecentDestinationStore
    implements CarRecentDestinationStore {
  String? _userId;
  final List<CarRecentDestination> _destinations = [];

  @override
  Future<List<CarRecentDestination>> read(String userId) async =>
      _userId == userId ? List.unmodifiable(_destinations) : const [];

  @override
  Future<void> save(String userId, CarRecentDestination destination) async {
    if (_userId != userId) {
      _userId = userId;
      _destinations.clear();
    }
    _destinations.removeWhere((value) => value.placeId == destination.placeId);
    _destinations.insert(0, destination);
    if (_destinations.length > carRecentDestinationLimit) {
      _destinations.removeRange(
        carRecentDestinationLimit,
        _destinations.length,
      );
    }
  }

  @override
  Future<void> clear() async {
    _userId = null;
    _destinations.clear();
  }
}

final class SharedPreferencesCarRecentDestinationStore
    implements CarRecentDestinationStore {
  SharedPreferencesCarRecentDestinationStore(this._preferences);

  static const key = 'android_auto.recent_destinations.v1';
  final SharedPreferences _preferences;

  @override
  Future<List<CarRecentDestination>> read(String userId) async {
    final encoded = _preferences.getString(key);
    if (encoded == null) return const [];
    try {
      final decoded = jsonDecode(encoded);
      if (decoded is! Map || decoded['userId'] != userId) return const [];
      final rawDestinations = decoded['destinations'];
      if (rawDestinations is! List) return const [];
      return rawDestinations
          .take(carRecentDestinationLimit)
          .map((value) {
            if (value is! Map) {
              throw const FormatException('Invalid destination');
            }
            return CarRecentDestination.fromJson(value);
          })
          .toList(growable: false);
    } on Object {
      return const [];
    }
  }

  @override
  Future<void> save(String userId, CarRecentDestination destination) async {
    final destinations = await read(userId);
    final updated = [
      destination,
      ...destinations.where((value) => value.placeId != destination.placeId),
    ].take(carRecentDestinationLimit);
    await _preferences.setString(
      key,
      jsonEncode({
        'userId': userId,
        'destinations': updated.map((value) => value.toJson()).toList(),
      }),
    );
  }

  @override
  Future<void> clear() async {
    await _preferences.remove(key);
  }
}
