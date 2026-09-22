enum NavigationGpsHealth { unknown, available, lost }

abstract interface class NavigationGpsHealthSource {
  Stream<NavigationGpsHealth> get gpsHealth;
  String? get gpsHealthDiagnostic;
}
