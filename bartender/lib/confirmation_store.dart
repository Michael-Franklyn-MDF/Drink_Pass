import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

typedef ServedDrink = ({String guest, String? staffId, DateTime time});
typedef PendingConfirmation = ({
  String scope,
  String qr,
  String requestId,
  ServedDrink? served,
});
typedef QueuedScan = ({String qr, DateTime time});

class ScanQueue {
  const ScanQueue({this.scans = const [], this.lastSync});

  final List<QueuedScan> scans;
  final DateTime? lastSync;

  ScanQueue withScans(List<QueuedScan> scans) =>
      ScanQueue(scans: scans, lastSync: lastSync);
}

class BartenderStorage {
  const BartenderStorage({this.pending, this.queues = const {}});

  final PendingConfirmation? pending;
  final Map<String, ScanQueue> queues;

  ScanQueue queue(String scope) => queues[scope] ?? const ScanQueue();

  BartenderStorage withPending(PendingConfirmation? pending) =>
      BartenderStorage(pending: pending, queues: queues);

  BartenderStorage withQueue(String scope, ScanQueue queue) =>
      BartenderStorage(pending: pending, queues: {...queues, scope: queue});
}

class ConfirmationStore {
  ConfirmationStore({File? file}) : _file = file;

  static const _channel = MethodChannel('com.drinkpass.bartender/confirmation');
  File? _file;
  Future<void> _writes = Future.value();

  Future<File> _location() async =>
      _file ??= File((await _channel.invokeMethod<String>('filePath'))!);

  Future<BartenderStorage> read() async {
    final file = await _location();
    final String text;
    try {
      text = await file.readAsString();
    } on PathNotFoundException {
      return const BartenderStorage();
    }
    final json = jsonDecode(text) as Map<String, dynamic>;
    // Earlier versions stored a single confirmation at the top level.
    if (!json.containsKey('version')) {
      return BartenderStorage(pending: _readPending(json));
    }
    if (json['version'] != 1) {
      throw const FormatException('Unsupported bartender storage version.');
    }
    return BartenderStorage(
      pending: _readPending(json['pending'] as Map<String, dynamic>?),
      queues: (json['queues'] as Map<String, dynamic>).map((scope, data) {
        final queue = data as Map<String, dynamic>;
        final lastSync = queue['lastSync'] as String?;
        return MapEntry(
          scope,
          ScanQueue(
            scans: (queue['scans'] as List<dynamic>)
                .map(
                  (scan) => (
                    qr: scan['qr'] as String,
                    time: DateTime.parse(scan['time'] as String).toLocal(),
                  ),
                )
                .toList(),
            lastSync: lastSync == null
                ? null
                : DateTime.parse(lastSync).toLocal(),
          ),
        );
      }),
    );
  }

  PendingConfirmation? _readPending(Map<String, dynamic>? json) {
    if (json == null) return null;
    final served = json['served'] as Map<String, dynamic>?;
    return (
      scope: json['scope'] as String,
      qr: json['qr'] as String,
      requestId: json['requestId'] as String,
      served: served == null
          ? null
          : (
              guest: served['guest'] as String,
              staffId: served['staffId'] as String?,
              time: DateTime.parse(served['time'] as String).toLocal(),
            ),
    );
  }

  Future<T> update<T>((BartenderStorage, T) Function(BartenderStorage) change) {
    final write = _writes.then((_) async {
      final current = await read();
      final (updated, result) = change(current);
      if (!identical(current, updated)) await _write(updated);
      return result;
    });
    _writes = write.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return write;
  }

  Future<void> _write(BartenderStorage state) async {
    final file = await _location();
    final temporary = File('${file.path}.tmp');
    final pending = state.pending;
    final served = pending?.served;
    await temporary.writeAsString(
      jsonEncode({
        'version': 1,
        if (pending != null)
          'pending': {
            'scope': pending.scope,
            'qr': pending.qr,
            'requestId': pending.requestId,
            if (served != null)
              'served': {
                'guest': served.guest,
                'staffId': served.staffId,
                'time': served.time.toUtc().toIso8601String(),
              },
          },
        'queues': state.queues.map(
          (scope, queue) => MapEntry(scope, {
            'scans': [
              for (final scan in queue.scans)
                {'qr': scan.qr, 'time': scan.time.toUtc().toIso8601String()},
            ],
            if (queue.lastSync case final time?)
              'lastSync': time.toUtc().toIso8601String(),
          }),
        ),
      }),
      flush: true,
    );
    await temporary.rename(file.path);
  }
}
