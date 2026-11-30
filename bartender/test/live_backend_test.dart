import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../lib/main.dart';

void main() {
  test(
    'live lookup reports expiry and a confirmation retry keeps its ID',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final client = HttpClient();
      addTearDown(() async {
        client.close(force: true);
        await server.close(force: true);
      });

      final requestIds = <String>[];
      final deviceKeys = <String?>[];
      server.listen((request) async {
        deviceKeys.add(request.headers.value('X-Drink-Pass-Device-Key'));
        final body = jsonDecode(await utf8.decoder.bind(request).join());
        final response = request.response;
        response.headers.contentType = ContentType.json;
        if (request.uri.path.endsWith('/lookup')) {
          response.statusCode = 410;
          response.write(jsonEncode({'status': 'card_expired'}));
        } else {
          requestIds.add(body['requestId'] as String);
          if (requestIds.length == 1) {
            response.statusCode = 503;
            response.write(jsonEncode({'status': 'service_unavailable'}));
          } else {
            response.write(
              jsonEncode({
                'status': 'accepted',
                'name': 'Presentation Guest',
                'staffId': 'DP-TEST',
                'servedAt': '2026-11-28T12:00:00Z',
              }),
            );
          }
        }
        await response.close();
      });

      final backend = LiveBackend(
        Uri.parse('http://127.0.0.1:${server.port}/functions/v1/'),
        'test-device-key',
        client: client,
      );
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
      expect((await backend.redeem('valid')).guest, 'Presentation Guest');
      expect(requestIds, hasLength(2));
      expect(requestIds.first, requestIds.last);
      expect(deviceKeys, everyElement('test-device-key'));
    },
  );
}
