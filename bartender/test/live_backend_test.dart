import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../lib/confirmation_store.dart';
import '../lib/main.dart';

void main() {
  test(
    'confirmed redemption survives a lost response and two restarts until acknowledged',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final client = HttpClient();
      final directory = await Directory.systemTemp.createTemp(
        'confirmation-test-',
      );
      final file = File('${directory.path}/pending.json');
      addTearDown(() async {
        client.close(force: true);
        await server.close(force: true);
        await directory.delete(recursive: true);
      });

      final requestIds = <String>[];
      final ledger = <String, Map<String, dynamic>>{};
      var remaining = 5;
      var deviceActive = true;
      final deviceKeys = <String?>[];
      server.listen((request) async {
        deviceKeys.add(request.headers.value('X-Drink-Pass-Device-Key'));
        final body = jsonDecode(await utf8.decoder.bind(request).join());
        final response = request.response;
        response.headers.contentType = ContentType.json;
        if (request.uri.path.endsWith('/lookup')) {
          response.statusCode = 410;
          response.write(jsonEncode({'status': 'card_expired'}));
        } else if (!deviceActive) {
          response.statusCode = 401;
          response.write(jsonEncode({'status': 'unknown_device'}));
        } else {
          requestIds.add(body['requestId'] as String);
          final result = ledger.putIfAbsent(requestIds.last, () {
            remaining -= 1;
            return {
              'status': 'accepted',
              'name': 'Presentation Guest',
              'staffId': 'DP-TEST',
              'servedAt': '2026-11-28T12:00:00Z',
            };
          });
          if (requestIds.length == 1) {
            final socket = await response.detachSocket(writeHeaders: false);
            await socket.close();
            return;
          } else {
            response.write(jsonEncode(result));
          }
        }
        await response.close();
      });

      LiveBackend launch([String key = 'test-device-key']) => LiveBackend(
        Uri.parse('http://127.0.0.1:${server.port}/functions/v1/'),
        key,
        client: client,
        store: ConfirmationStore(file: file),
      );
      final backend = launch();
      await backend.queueScan('valid', DateTime.utc(2026, 11, 30));
      await backend.queueScan('another-card', DateTime.utc(2026, 11, 30));
      final blockedWrite = Directory('${file.path}.tmp');
      await blockedWrite.create();
      await expectLater(backend.redeem('valid'), throwsA(isA<CardFailure>()));
      expect((await backend.readQueue()).scans.map((scan) => scan.qr), [
        'valid',
        'another-card',
      ]);
      expect(await backend.hasPendingConfirmation(), isFalse);
      expect(requestIds, isEmpty);
      await blockedWrite.delete();
      await expectLater(
        backend.lookup('expired'),
        throwsA(
          isA<CardFailure>().having(
            (failure) => failure.reason,
            'reason',
            'This pass has expired',
          ),
        ),
      );
      await expectLater(
        backend.redeem('valid'),
        throwsA(
          isA<CardFailure>().having(
            (failure) => failure.retryable,
            'retryable',
            true,
          ),
        ),
      );
      final restarted = launch();
      expect(await restarted.hasPendingConfirmation(), isTrue);
      expect((await restarted.readQueue()).scans.map((scan) => scan.qr), [
        'another-card',
      ]);
      await expectLater(
        launch('replacement-key').recoverConfirmation(),
        throwsA(isA<CardFailure>()),
      );
      await expectLater(
        restarted.redeem('another-card'),
        throwsA(isA<CardFailure>()),
      );
      deviceActive = false;
      await expectLater(
        restarted.recoverConfirmation(),
        throwsA(isA<CardFailure>()),
      );
      expect(await restarted.hasPendingConfirmation(), isTrue);
      deviceActive = true;
      final served = await restarted.recoverConfirmation();
      expect(served.guest, 'Presentation Guest');
      expect(served.time.toUtc(), DateTime.utc(2026, 11, 28, 12));
      final relaunched = launch();
      expect(await relaunched.recoverConfirmation(), served);
      expect(requestIds, hasLength(2));
      expect(requestIds.first, requestIds.last);
      expect(deviceKeys, everyElement('test-device-key'));
      expect(ledger, hasLength(1));
      expect(remaining, 4);
      await relaunched.acknowledgeConfirmation();
      expect(await launch().hasPendingConfirmation(), isFalse);
      expect((await launch().readQueue()).scans.single.qr, 'another-card');
    },
  );

  test('a legacy confirmation survives scoped queue writes', () async {
    final directory = await Directory.systemTemp.createTemp('scan-queue-test-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/confirmation.json');
    await file.writeAsString(
      jsonEncode({
        'scope': 'original-scope',
        'qr': 'legacy',
        'requestId': 'legacy-request',
      }),
    );
    final endpoint = Uri.parse('https://example.invalid/functions/v1/');
    LiveBackend launch(String key) =>
        LiveBackend(endpoint, key, store: ConfirmationStore(file: file));
    final first = launch('first');
    await Future.wait([
      first.queueScan('one', DateTime.utc(2026, 11, 30, 12)),
      first.queueScan('one', DateTime.utc(2026, 11, 30, 13)),
      first.queueScan('two', DateTime.utc(2026, 11, 30, 14)),
    ]);
    expect((await launch('second').readQueue()).scans, isEmpty);
    await launch('second').queueScan('other', DateTime.utc(2026, 11, 30));
    final restarted = launch('first');
    final scans = (await restarted.readQueue()).scans;
    expect(scans.map((scan) => scan.qr), ['one', 'two']);
    expect(scans.first.time.toUtc(), DateTime.utc(2026, 11, 30, 12));
    expect(await restarted.hasPendingConfirmation(), isTrue);
    expect(
      (await ConfirmationStore(file: file).read()).pending?.requestId,
      'legacy-request',
    );
  });

  test(
    'a cooldown refusal carries the next drink time only when sent',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final client = HttpClient();
      final directory = await Directory.systemTemp.createTemp('cooldown-test-');
      addTearDown(() async {
        client.close(force: true);
        await server.close(force: true);
        await directory.delete(recursive: true);
      });
      var timed = true;
      server.listen((request) async {
        await utf8.decoder.bind(request).join();
        request.response
          ..statusCode = 409
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode({
              'status': 'cooldown_active',
              if (timed) 'nextDrinkAt': '2026-12-16T21:14:00.123456+00:00',
            }),
          );
        await request.response.close();
      });
      final backend = LiveBackend(
        Uri.parse('http://${server.address.host}:${server.port}/functions/v1/'),
        'key',
        client: client,
        store: ConfirmationStore(file: File('${directory.path}/pending.json')),
      );
      final next = DateTime.utc(2026, 12, 16, 21, 14, 0, 123, 456).toLocal();
      Matcher cooldown(DateTime? at) => throwsA(
        isA<CardFailure>()
            .having(
              (f) => f.reason,
              'reason',
              'Please wait five minutes between drinks',
            )
            .having((f) => f.retryable, 'retryable', false)
            .having((f) => f.nextDrinkAt, 'nextDrinkAt', at),
      );

      await expectLater(backend.lookup('qr'), cooldown(next));
      await expectLater(backend.redeem('qr'), cooldown(next));
      timed = false;
      await expectLater(backend.lookup('qr'), cooldown(null));
      await expectLater(backend.redeem('qr'), cooldown(null));
    },
  );

  test('reachable follows whether the service answered', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final client = HttpClient();
    addTearDown(() async {
      client.close(force: true);
      await server.close(force: true);
    });
    var up = true;
    server.listen((request) async {
      await utf8.decoder.bind(request).join();
      if (!up) {
        await (await request.response.detachSocket(
          writeHeaders: false,
        )).close();
        return;
      }
      request.response
        ..statusCode = 404
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'status': 'card_not_found'}));
      await request.response.close();
    });
    final backend = LiveBackend(
      Uri.parse('http://${server.address.host}:${server.port}/functions/v1/'),
      'key',
      client: client,
    );

    expect(backend.reachable.value, isNull);
    await expectLater(backend.lookup('qr'), throwsA(isA<CardFailure>()));
    expect(backend.reachable.value, isTrue);
    up = false;
    await expectLater(backend.lookup('qr'), throwsA(isA<CardFailure>()));
    expect(backend.reachable.value, isFalse);
  });
}
