import 'dart:convert';
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:uni_vpn_client/application/app_controller.dart';
import 'package:uni_vpn_client/application/backend.dart';
import 'package:uni_vpn_client/application/repository.dart';
import 'package:uni_vpn_client/application/subscription_client.dart';
import 'package:uni_vpn_client/application/zapret_manager.dart';
import 'package:uni_vpn_client/application/xray_installer.dart';
import 'package:uni_vpn_client/domain/subscription.dart';
import 'package:uni_vpn_client/domain/profile.dart';
import 'package:uni_vpn_client/domain/policy.dart';

const link =
    'vless://123e4567-e89b-12d3-a456-426614174000@vpn.example.com:443?security=reality&sni=www.example.com&pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA&sid=abcd&fp=chrome&type=tcp#Example';

class _Backend implements VpnBackend {
  @override
  Stream<String> get unexpectedExits => const Stream<String>.empty();
  @override
  Future<void> prepare() async {}

  @override
  Future<void> connect(
    Map<String, Object?> configuration, {
    Future<void> Function()? beforeNetworking,
  }) async {
    await beforeNetworking?.call();
  }

  @override
  Future<void> disconnect() async {}
}

class _PendingProfileRepository extends MemoryRepository {
  final gate = Completer<void>();
  @override
  Future<void> saveProfiles(List<VlessProfile> value) async {
    await gate.future;
    await super.saveProfiles(value);
  }
}

class _FailingSubscriptionRepository extends MemoryRepository {
  @override
  Future<void> saveSubscriptionState(
    List<VlessProfile> profiles,
    String url,
  ) async {
    throw StateError('Simulated credential commit failure.');
  }
}

void main() {
  test(
    'Subscription commit failure preserves the previous profiles and URL',
    () async {
      final old = parseVlessUri(link.replaceFirst('#Example', '#Old'));
      final repository = _FailingSubscriptionRepository()
        ..profiles = [old]
        ..subscriptionUrl = 'https://example.com/old-fixture';
      final client = SubscriptionClient(
        client: MockClient((_) async => http.Response(link, 200)),
      );
      final controller = AppController(
        repository: repository,
        backend: _Backend(),
        subscriptionClient: client,
        zapretManager: MemoryZapretManager(),
        xrayInstaller: MemoryXrayInstaller(),
      );
      addTearDown(controller.dispose);
      addTearDown(client.close);
      await controller.initialize();
      await expectLater(
        controller.importSubscription('https://example.com/new-fixture'),
        throwsStateError,
      );
      expect(controller.profiles.single.name, 'Old');
      expect(repository.profiles.single.name, 'Old');
      expect(repository.subscriptionUrl, 'https://example.com/old-fixture');
      expect(controller.busy, isFalse);
    },
  );
  for (final fail in [false, true]) {
    test(
      'Pending subscription import blocks connection and edits then releases lock (failure=$fail)',
      () async {
        final response = Completer<http.Response>();
        final client = SubscriptionClient(
          client: MockClient((_) => response.future),
        );
        final repository = MemoryRepository();
        final controller = AppController(
          repository: repository,
          backend: _Backend(),
          subscriptionClient: client,
          zapretManager: MemoryZapretManager(),
          xrayInstaller: MemoryXrayInstaller(),
        );
        final pending = controller.importSubscription(
          'https://example.com/sub',
        );
        addTearDown(() async {
          if (!response.isCompleted) {
            response.complete(http.Response(link, 200));
          }
          try {
            await pending;
          } catch (_) {}
          controller.dispose();
          client.close();
        });
        expect(controller.busy, isTrue);
        await controller.connect();
        expect(controller.status, ConnectionStatus.disconnected);
        await expectLater(controller.importProfile(link), throwsStateError);
        await expectLater(
          controller.savePolicy(
            const RoutingPolicy(defaultExit: ExitKind.block),
          ),
          throwsStateError,
        );
        expect(repository.profiles, isEmpty);
        if (fail) {
          response.completeError(http.ClientException('network failed'));
          await expectLater(pending, throwsStateError);
        } else {
          response.complete(http.Response(link, 200));
          expect(await pending, 1);
        }
        expect(controller.busy, isFalse);
        expect(repository.profiles.length, fail ? 0 : 1);
      },
    );
  }
  test(
    'Profile persistence blocks Connect until secure storage completes',
    () async {
      final repository = _PendingProfileRepository();
      final controller = AppController(
        repository: repository,
        backend: _Backend(),
        zapretManager: MemoryZapretManager(),
        xrayInstaller: MemoryXrayInstaller(),
      );
      final pending = controller.importProfile(link);
      addTearDown(() async {
        if (!repository.gate.isCompleted) repository.gate.complete();
        await pending;
        controller.dispose();
      });
      expect(controller.busy, isTrue);
      await controller.connect();
      expect(controller.status, ConnectionStatus.disconnected);
      repository.gate.complete();
      await pending;
      expect(controller.profiles.single.name, 'Example');
      expect(controller.busy, isFalse);
    },
  );
  test(
    'Subscription header deadline aborts the request and allows another import',
    () async {
      final stalled = Completer<http.StreamedResponse>();
      final transportAborted = Completer<void>();
      http.StreamedResponse successfulResponse() =>
          http.StreamedResponse(Stream.value(utf8.encode(link)), 200);
      final client = SubscriptionClient(
        timeout: const Duration(milliseconds: 100),
        client: MockClient.streaming((request, _) async {
          if (request.url.path == '/stalled') {
            if (request case http.AbortableRequest(:final abortTrigger?)) {
              unawaited(
                abortTrigger.then((_) {
                  transportAborted.complete();
                  stalled.completeError(
                    http.RequestAbortedException(request.url),
                  );
                }),
              );
            }
            return stalled.future;
          }
          return successfulResponse();
        }),
      );
      addTearDown(() {
        if (!stalled.isCompleted) stalled.complete(successfulResponse());
        client.close();
      });
      final repository = MemoryRepository();
      final controller = AppController(
        repository: repository,
        backend: _Backend(),
        subscriptionClient: client,
        zapretManager: MemoryZapretManager(),
        xrayInstaller: MemoryXrayInstaller(),
      );
      addTearDown(controller.dispose);
      await controller.initialize();

      await expectLater(
        controller.importSubscription(
          'https://example.com/stalled?token=fixture-secret',
        ),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            'Could not fetch the subscription. Check the network and URL.',
          ),
        ),
      );
      await transportAborted.future.timeout(const Duration(seconds: 1));
      expect(controller.busy, isFalse);
      expect(repository.subscriptionUrl, isNull);
      expect(repository.profiles, isEmpty);

      const retryUrl = 'https://example.com/retry';
      expect(await controller.importSubscription(retryUrl), 1);
      expect(repository.subscriptionUrl, retryUrl);
      expect(repository.profiles.single.name, 'Example');
    },
  );
  test(
    'Subscription body errors redact credentials and cancel the response',
    () async {
      var cancelled = false;
      final body = StreamController<List<int>>(
        onCancel: () {
          cancelled = true;
          throw http.ClientException('private-stream-token');
        },
      );
      final client = SubscriptionClient(
        client: MockClient.streaming((request, _) async {
          scheduleMicrotask(
            () => body.addError(
              http.ClientException('private-stream-token', request.url),
            ),
          );
          return http.StreamedResponse(body.stream, 200);
        }),
      );
      addTearDown(client.close);
      addTearDown(body.close);
      await expectLater(
        client.fetch('https://example.com/sub?token=private-stream-token'),
        throwsA(
          predicate(
            (error) =>
                error is StateError &&
                !error.toString().contains('private-stream-token'),
          ),
        ),
      );
      expect(cancelled, isTrue);
    },
  );
  test(
    'Subscription total deadline stops a continuously streaming response',
    () async {
      var cancelled = false;
      Timer? timer;
      final body = StreamController<List<int>>(
        onCancel: () {
          cancelled = true;
          timer?.cancel();
        },
      );
      final client = SubscriptionClient(
        timeout: const Duration(milliseconds: 100),
        client: MockClient.streaming((_, _) async {
          timer = Timer.periodic(
            const Duration(milliseconds: 5),
            (_) => body.add([32]),
          );
          return http.StreamedResponse(body.stream, 200);
        }),
      );
      addTearDown(client.close);
      addTearDown(() async {
        timer?.cancel();
        await body.close();
      });
      await expectLater(
        client.fetch('https://example.com/sub'),
        throwsStateError,
      );
      expect(cancelled, isTrue);
    },
    timeout: const Timeout(Duration(seconds: 3)),
  );
  test('subscription accepts plain and base64 VLESS lists', () {
    expect(
      parseSubscription('$link\n# comment').single.endpoint,
      'vpn.example.com:443',
    );
    expect(
      parseSubscription(base64.encode(utf8.encode(link))).single.name,
      'Example',
    );
  });

  test('subscription URL requires HTTPS and no embedded credentials', () {
    expect(
      () => parseSubscriptionUrl('http://example.com/secret'),
      throwsFormatException,
    );
    expect(
      () => parseSubscriptionUrl('https://name:password@example.com/list'),
      throwsFormatException,
    );
    expect(
      parseSubscriptionUrl('https://example.com/list?token=abc').host,
      'example.com',
    );
  });

  test('controller saves URL only after successful fetch and preserves profile identity on refresh', () async {
    var response = link;
    final client = SubscriptionClient(
      client: MockClient((request) async {
        expect(request.url.scheme, 'https');
        return http.Response(response, 200);
      }),
    );
    final repository = MemoryRepository();
    final controller = AppController(
      repository: repository,
      backend: _Backend(),
      subscriptionClient: client,
      zapretManager: MemoryZapretManager(),
      xrayInstaller: MemoryXrayInstaller(),
    );
    await controller.initialize();
    expect(
      await controller.importSubscription(
        'https://example.com/sub?token=private',
      ),
      1,
    );
    final id = controller.profiles.single.id;
    response = link.replaceFirst('#Example', '#Renamed');
    expect(await controller.refreshSubscription(), 1);
    expect(controller.profiles.single.id, id);
    expect(controller.profiles.single.name, 'Renamed');
    response = 'invalid';
    await expectLater(controller.refreshSubscription(), throwsFormatException);
    expect(repository.subscriptionUrl, 'https://example.com/sub?token=private');
    expect(controller.profiles.single.name, 'Renamed');
    client.close();
  });

  test('subscription fetch rejects redirects without following them', () async {
    final client = SubscriptionClient(
      client: MockClient(
        (request) async => http.Response(
          '',
          302,
          headers: {'location': 'http://example.com/unsafe'},
        ),
      ),
    );
    await expectLater(
      client.fetch('https://example.com/sub'),
      throwsStateError,
    );
    client.close();
  });

  test('subscription network errors do not disclose a secret URL', () async {
    final client = SubscriptionClient(
      client: MockClient((request) async {
        throw http.ClientException('token=private', request.url);
      }),
    );
    await expectLater(
      client.fetch('https://example.com/sub?token=private'),
      throwsA(predicate((error) => !error.toString().contains('private'))),
    );
    client.close();
  });
}
