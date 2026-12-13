import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

class NetworkSyncMonitor {
  NetworkSyncMonitor({
    required Stream<List<ConnectivityResult>> changes,
    required Future<List<ConnectivityResult>> Function() currentConnectivity,
    required Future<void> Function() onReconnect,
  })  : _changes = changes,
        _currentConnectivity = currentConnectivity,
        _onReconnect = onReconnect;

  final Stream<List<ConnectivityResult>> _changes;
  final Future<List<ConnectivityResult>> Function() _currentConnectivity;
  final Future<void> Function() _onReconnect;
  StreamSubscription<List<ConnectivityResult>>? _subscription;
  bool _isConnected = false;

  Future<void> start() async {
    if (_subscription != null) return;
    _subscription = _changes.listen(
      _handleConnectivity,
      onError: (Object error) => debugPrint('Network monitor failed: $error'),
    );
    try {
      _handleConnectivity(await _currentConnectivity());
    } catch (error) {
      debugPrint('Could not check network status: $error');
    }
  }

  void _handleConnectivity(List<ConnectivityResult> results) {
    final isConnected =
        results.any((result) => result != ConnectivityResult.none);
    final reconnected = isConnected && !_isConnected;
    _isConnected = isConnected;
    if (reconnected) unawaited(_syncAfterReconnect());
  }

  Future<void> _syncAfterReconnect() async {
    try {
      await _onReconnect();
    } catch (error) {
      debugPrint('Automatic sync after reconnect failed: $error');
    }
  }

  Future<void> dispose() async {
    await _subscription?.cancel();
    _subscription = null;
  }
}
