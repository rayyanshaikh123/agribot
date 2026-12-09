import 'package:flutter/foundation.dart';

import '../models/farm.dart';
import '../services/api_client.dart';
import 'auth_controller.dart';

/// The farmer's field and its 7-day disease forecast.
class FarmController extends ChangeNotifier {
  FarmController(this.auth) {
    auth.addListener(_onAuthChanged);
    _onAuthChanged();
  }

  final AuthController auth;
  ApiClient get api => auth.api;

  FarmProfile? farm;
  Forecast? forecast;
  bool loading = false;
  String forecastError = '';
  String? _sessionKey;
  bool _disposed = false;

  void _onAuthChanged() {
    final key = auth.status == AuthStatus.signedIn ? '${auth.serverUrl}|${auth.token}' : null;
    if (key == _sessionKey) return;
    _sessionKey = key;
    farm = null;
    forecast = null;
    if (key != null) load();
    _notify();
  }

  Future<void> load() async {
    loading = true;
    _notify();
    try {
      final data = await api.get('/api/farm');
      farm = data is Map ? FarmProfile.fromJson(Map<String, dynamic>.from(data)) : null;
    } on ApiException catch (e) {
      if (e.isUnauthorized) return auth.logout();
    }
    await refreshForecast();
    loading = false;
    _notify();
  }

  Future<void> refreshForecast() async {
    try {
      forecast = Forecast.fromJson(Map<String, dynamic>.from(await api.get('/api/farm/forecast') as Map));
      forecastError = '';
    } on ApiException catch (e) {
      if (e.isUnauthorized) return auth.logout();
      forecastError = e.message;
    }
    _notify();
  }

  Future<void> save(FarmProfile profile) async {
    final res = await api.request('PUT', '/api/farm', body: profile.toJson());
    farm = FarmProfile.fromJson(Map<String, dynamic>.from(res['data'] as Map));
    _notify();
    await refreshForecast();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    auth.removeListener(_onAuthChanged);
    super.dispose();
  }
}
