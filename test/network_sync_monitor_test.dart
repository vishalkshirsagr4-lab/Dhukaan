import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dhukaan/data/network_sync_monitor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('sync triggers once on reconnect and not for online network changes',
      () async {
    final changes =
        StreamController<List<ConnectivityResult>>.broadcast(sync: true);
    var current = <ConnectivityResult>[ConnectivityResult.none];
    var syncCount = 0;
    final monitor = NetworkSyncMonitor(
      changes: changes.stream,
      currentConnectivity: () async => current,
      onReconnect: () async {
        syncCount++;
      },
    );

    await monitor.start();
    expect(syncCount, 0);

    current = [ConnectivityResult.wifi];
    changes.add(current);
    await Future<void>.delayed(Duration.zero);
    expect(syncCount, 1);

    changes.add([ConnectivityResult.mobile]);
    await Future<void>.delayed(Duration.zero);
    expect(syncCount, 1);

    changes.add([ConnectivityResult.none]);
    changes.add([ConnectivityResult.wifi]);
    await Future<void>.delayed(Duration.zero);
    expect(syncCount, 2);

    await monitor.dispose();
    await changes.close();
  });

  test('sync starts when the app launches with network connectivity', () async {
    final changes =
        StreamController<List<ConnectivityResult>>.broadcast(sync: true);
    var syncCount = 0;
    final monitor = NetworkSyncMonitor(
      changes: changes.stream,
      currentConnectivity: () async => [ConnectivityResult.wifi],
      onReconnect: () async {
        syncCount++;
      },
    );

    await monitor.start();
    expect(syncCount, 1);

    await monitor.dispose();
    await changes.close();
  });
}
