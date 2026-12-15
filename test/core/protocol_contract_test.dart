import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/core/event.dart';
import 'package:fl_clash/core/desktop/model.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/core/method.dart';
import 'package:fl_clash/core/rule_preview.dart';
import 'package:fl_clash/core/spill.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

class _RecordingCoreHandler extends CoreHandlerInterface {
  final Map<CoreMethod, Object?> calls = {};
  int? previewInputVersion;
  Map<String, Object> ruleSetReply = {'behavior': 'ipcidr', 'format': 'text'};

  @override
  Future<CoreLifecycleResult> start() async => const CoreLifecycleResult(
    revision: 1,
    outcome: CoreLifecycleOutcome.applied,
  );

  @override
  Future<CoreLifecycleResult> restart() => start();

  @override
  Future<CoreLifecycleResult> stop() => start();

  @override
  Future<CoreLifecycleResult> close() => start();

  @override
  Future<Object?> invokeMethod({
    required CoreMethod method,
    Object? arguments,
    Duration? timeout,
    CoreResultModel? model,
  }) async {
    calls[method] = arguments;
    final result = switch (method) {
      CoreMethod.coreInitialized => true,
      CoreMethod.trafficCurrent ||
      CoreMethod.trafficTotal => {'up': 12, 'down': 34},
      CoreMethod.proxyTestDelay => {
        'name': 'DIRECT',
        'url': 'https://example.com',
        'value': 42,
      },
      CoreMethod.rulePreview => {
        'inputVersion': ?previewInputVersion,
        'status': 'matched',
        'policy': 'Proxy',
        'ruleMatch': {
          'index': 2,
          'table': '',
          'type': 'RuleSet',
          'payload': 'work',
          'target': 'Proxy',
          'profileId': 17,
          'profileLine': 24,
          'entry': {'type': 'DomainSuffix', 'payload': 'example.org'},
        },
        'hops': [
          {'name': 'Proxy', 'type': 'Selector'},
          {'name': 'office', 'type': 'Direct'},
        ],
      },
      CoreMethod.ruleList => {
        'rules': [
          {'type': 'DOMAIN-SUFFIX', 'payload': 'example.com', 'target': 'A'},
          {'type': 'MATCH', 'payload': '', 'target': 'DIRECT'},
        ],
      },
      CoreMethod.connectionList => {
        'connections': [
          {
            'id': 'connection-1',
            'metadata': {'network': 'tcp'},
            'upload': 0,
            'download': 0,
            'start': '2024-01-01',
            'chains': ['DIRECT'],
            'rule': 'DIRECT',
            'rulePayload': '',
          },
        ],
      },
      CoreMethod.providerList => [
        {
          'name': 'provider-1',
          'type': 'Proxy',
          'count': 1,
          'vehicle-type': 'HTTP',
          'update-at': '2024-01-01T00:00:00.000Z',
        },
      ],
      CoreMethod.providerGet => {
        'name': 'provider-1',
        'type': 'Proxy',
        'count': 1,
        'vehicle-type': 'HTTP',
        'update-at': '2024-01-01T00:00:00.000Z',
      },
      CoreMethod.configRead => {
        'mode': 'rule',
        'rule': ['MATCH,DIRECT'],
      },
      CoreMethod.profileOutbounds => {
        'proxies': [
          {'name': 'a', 'type': 'ss'},
        ],
        'proxy-groups': <Object>[],
      },
      CoreMethod.proxyDefinition
          when arguments is Map && arguments['name'] == 'a' =>
        {
          'name': 'a',
          'type': 'ss',
          'plugin-opts': {'mode': 'websocket'},
        },
      CoreMethod.profileBuild => '/home/responses/1.yaml',
      CoreMethod.profileBase => {
        'config': {'mode': 'rule', 'rule': null},
        'digest': 'abc',
        'match-rules': ['MATCH,DIRECT'],
        'proxies': 2,
        'proxy-groups': 1,
        'rules': 3,
      },
      CoreMethod.coreMemory => {
        'rss': 2048,
        'heap-inuse': 1024,
        'heap-idle': 256,
        'stack-inuse': 64,
        'runtime-other': 32,
      },
      CoreMethod.proxySelect => {'message': '', 'changed': true},
      CoreMethod.ruleSetCompile => ruleSetReply,
      CoreMethod.ruleSetDump => '/home/responses/2.yaml',
      CoreMethod.configDecrypt => 'mode: rule',
      CoreMethod.connectionCount => 3,
      CoreMethod.proxyValidate || CoreMethod.filterValidate => [
        {'index': 1, 'message': 'missing closing )'},
      ],
      CoreMethod.mitmValidate => {
        'url-rewrite': [
          {'index': 1, 'message': 'unknown type "x"'},
        ],
      },
      CoreMethod.mitmCertificate => {
        'pem': '-----BEGIN CERTIFICATE-----',
        'fingerprint': 'AB:CD',
        'subject': 'FlClash CA 0000ABCD',
        'not-before': '2026-10-20T00:00:00Z',
        'not-after': '2036-10-22T00:00:00Z',
      },
      CoreMethod.mitmIssueCertificate => '-----BEGIN CERTIFICATE-----',
      CoreMethod.mitmExchanges => {
        'capturing': true,
        'since': '2026-10-28T00:00:00Z',
        'exchanges': [
          {
            'id': 7,
            'start': '2026-10-28T00:00:01Z',
            'pending': true,
            'duration': 12,
            'method': 'GET',
            'url': 'https://a.test/x',
            'status': 0,
            'request-size': 0,
            'response-size': 0,
          },
        ],
      },
      CoreMethod.mitmQuery => {
        'capturing': true,
        'version': 9,
        'oldest': 3,
        'held': 2,
        'matched': 2,
        'exchanges': [
          {
            'id': 8,
            'start': '2026-10-28T00:00:02Z',
            'duration': 30,
            'method': 'POST',
            'url': 'https://a.test/x?y=1',
            'status': 502,
            'request-size': 10,
            'response-size': 20,
            'host': 'a.test',
            'path': '/x?y=1',
            'content-type': 'application/json',
            'status-class': '5xx',
            'kind': 'json',
            'rewritten': true,
            'connection-id': 41,
            'app': {'process': 'curl', 'process-path': '/usr/bin/curl'},
          },
        ],
        'next': 8,
      },
      CoreMethod.routeWatch => {
        'core-epoch': 1,
        'route-version': 0,
        'running': true,
      },
      CoreMethod.routeCheck => {
        'core-epoch': 1,
        'route-version': 3,
        'held': [true, false],
      },
      _ => null,
    };
    return model == null ? result : model(result);
  }
}

class _FailingConfigCoreHandler extends _RecordingCoreHandler {
  @override
  Future<Object?> invokeMethod({
    required CoreMethod method,
    Object? arguments,
    Duration? timeout,
    CoreResultModel? model,
  }) async {
    if (method == CoreMethod.configRead) {
      throw const CoreMethodException(
        code: 'core_error',
        message: 'config not found',
        details: {'path': '/missing.yaml'},
      );
    }
    return super.invokeMethod(
      method: method,
      arguments: arguments,
      timeout: timeout,
      model: model,
    );
  }
}

class _EmptyConfigCoreHandler extends _RecordingCoreHandler {
  @override
  Future<Object?> invokeMethod({
    required CoreMethod method,
    Object? arguments,
    Duration? timeout,
    CoreResultModel? model,
  }) async {
    if (method == CoreMethod.configRead) {
      return null;
    }
    return super.invokeMethod(
      method: method,
      arguments: arguments,
      timeout: timeout,
      model: model,
    );
  }
}

void main() {
  test('method call keeps structured arguments', () async {
    final fixture =
        json.decode(
              await File('test/fixtures/core_protocol.json').readAsString(),
            )
            as Map<String, dynamic>;
    final call = CoreMethodCall.fromJson(
      Map<String, Object?>.from(fixture['methodCall'] as Map),
    );

    expect(call.method, CoreMethod.configUpdate);
    expect(call.arguments, isA<Map<String, dynamic>>());
    expect((call.arguments as Map)['mixed-port'], 7890);
    expect(call.toJson(), containsPair('arguments', call.arguments));
    expect(call.toJson(), isNot(contains('data')));
  });

  test('the Dart and Go method tables name the same methods', () async {
    final protocol = await File('core/protocol.go').readAsString();
    final goNames = {
      for (final match in RegExp(
        r'^\s*\w+Method\s+CoreMethod\s*=\s*"([^"]+)"',
        multiLine: true,
      ).allMatches(protocol))
        match.group(1)!,
    };

    expect(goNames, isNotEmpty);
    expect({for (final method in CoreMethod.values) method.wireName}, goNames);
  });

  test(
    'core call logs exclude arguments that can contain credentials',
    () async {
      final handler = _RecordingCoreHandler();
      final messages = <String>[];
      final previousDebugPrint = debugPrint;
      debugPrint = (message, {wrapWidth}) {
        if (message != null) messages.add(message);
      };
      try {
        await handler.decryptConfig(
          '/profiles/private-profile.yaml',
          'AGE-SECRET-KEY-PRIVATE-TEST',
        );
        await handler.sideLoadExternalProvider(
          providerName: 'private-provider',
          data: 'password: private-subscription-token',
        );
      } finally {
        debugPrint = previousDebugPrint;
      }

      final output = messages.join('\n');
      if (watchExecution) {
        expect(output, contains('config.decrypt'));
        expect(output, contains('provider.sideLoad'));
      } else {
        expect(output, isEmpty);
      }
      for (final secret in [
        'private-profile.yaml',
        'AGE-SECRET-KEY-PRIVATE-TEST',
        'private-provider',
        'private-subscription-token',
      ]) {
        expect(output, isNot(contains(secret)));
      }
      expect(handler.calls[CoreMethod.providerSideLoad], {
        'name': 'private-provider',
        'data': 'password: private-subscription-token',
      });
    },
  );

  test('core interface sends structured request parameters', () async {
    final handler = _RecordingCoreHandler();

    await handler.init(const InitParams(homeDir: '/tmp/flclash', version: 35));
    await handler.setupConfig(
      const SetupParams(
        selectedMap: {'GLOBAL': 'DIRECT'},
        options: CoreOptions(testUrl: 'test'),
      ),
    );
    final switched = await handler.changeProxy(
      const ChangeProxyParams(groupName: 'GLOBAL', proxyName: 'DIRECT'),
    );
    expect(switched, const ChangeProxyResult(changed: true));
    final route = await handler.watchRoute(true);
    expect(route, const RouteSnapshot(coreEpoch: 1, running: true));
    final check = await handler.checkRoutes(
      const CheckRoutesParams(
        routes: [
          [RouteHit(host: 'example.com:443', proxy: 'DIRECT', exit: 'x')],
          [],
        ],
      ),
    );
    expect(
      check,
      const RouteCheck(coreEpoch: 1, routeVersion: 3, held: [true, false]),
    );
    await handler.sideLoadExternalProvider(providerName: 'provider', data: 'x');
    await handler.testDelay(
      const TestDelayParams(
        proxyName: 'DIRECT',
        testUrl: 'https://example.com',
        timeout: 8000,
      ),
    );
    await handler.clearEffect(42);
    await handler.getTraffic(true);
    await handler.closeConnection('connection-1');
    await handler.updateGeoData('GeoIp');

    for (final method in CoreMethod.values) {
      if (handler.calls[method] case final Object arguments) {
        expect(arguments, isA<Map>(), reason: method.wireName);
      }
    }
    expect(handler.calls[CoreMethod.coreInit], {
      'home-dir': '/tmp/flclash',
      'version': 35,
    });
    expect(json.decode(json.encode(handler.calls[CoreMethod.configSetup])), {
      'selected-map': {'GLOBAL': 'DIRECT'},
      'options': {
        'test-url': 'test',
        'skip-cert-verify': false,
        'delay-test-timeout': defaultDelayTestTimeout,
        'mitm-capture': false,
        'http-map-local': [],
        'http-url-rewrite': [],
      },
    });
    expect(handler.calls[CoreMethod.routeWatch], {'watch': true});
    expect(json.decode(json.encode(handler.calls[CoreMethod.routeCheck])), {
      'routes': [
        [
          {'host': 'example.com:443', 'proxy': 'DIRECT', 'exit': 'x'},
        ],
        <Object?>[],
      ],
    });
    expect(handler.calls[CoreMethod.providerSideLoad], {
      'name': 'provider',
      'data': 'x',
    });
    expect(handler.calls[CoreMethod.proxyTestDelay], {
      'proxy-name': 'DIRECT',
      'test-url': 'https://example.com',
      'timeout': 8000,
    });
    expect(handler.calls[CoreMethod.profileClearEffect], {'profile-id': 42});
    expect(handler.calls[CoreMethod.trafficCurrent], {'only-proxy': true});
    expect(handler.calls[CoreMethod.connectionClose], {'id': 'connection-1'});
    expect(handler.calls[CoreMethod.geoUpdate], {'type': 'GeoIp'});
  });

  test('rule preview sends metadata and preserves the Core decision', () async {
    final handler = _RecordingCoreHandler();
    final preview = await handler.previewRule(
      host: 'example.org',
      port: 443,
      network: 'tcp',
    );
    expect(handler.calls[CoreMethod.rulePreview], {
      'host': 'example.org',
      'port': 443,
      'network': 'tcp',
    });
    expect(preview.status, RulePreviewStatus.matched);
    expect(preview.policy, 'Proxy');
    expect(preview.ruleMatch?.index, 2);
    expect(preview.ruleMatch?.profileId, 17);
    expect(preview.ruleMatch?.profileLine, 24);
    expect(preview.ruleMatch?.entry, (
      type: 'DomainSuffix',
      payload: 'example.org',
    ));
    expect(preview.hops.last, (name: 'office', type: 'Direct'));

    await expectLater(
      handler.previewRule(
        host: 'example.org',
        port: 443,
        network: 'tcp',
        sourcePort: 53,
      ),
      throwsA(
        isA<CoreMethodException>().having(
          (error) => error.code,
          'code',
          'unsupported_preview_inputs',
        ),
      ),
    );

    handler.previewInputVersion = 2;
    await handler.previewRule(
      host: 'example.org',
      port: 443,
      network: 'udp',
      destinationIP: '192.0.2.1',
      process: 'example-app',
      sourceIP: '2001:db8::5',
      sourcePort: 60999,
      processPath: '/opt/example app/bin/client',
    );
    expect(handler.calls[CoreMethod.rulePreview], {
      'host': 'example.org',
      'port': 443,
      'network': 'udp',
      'destinationIP': '192.0.2.1',
      'process': 'example-app',
      'sourceIP': '2001:db8::5',
      'sourcePort': 60999,
      'processPath': '/opt/example app/bin/client',
    });

    await handler.previewRule(
      host: 'example.org',
      port: 443,
      network: 'tcp',
      sourceIP: '',
      sourcePort: 65535,
      processPath: '',
    );
    expect(handler.calls[CoreMethod.rulePreview], {
      'host': 'example.org',
      'port': 443,
      'network': 'tcp',
      'sourcePort': 65535,
    });
  });

  test('partial and unknown preview decisions never imply a match', () {
    for (final reason in [
      RulePreviewReason.sourceIP,
      RulePreviewReason.sourcePort,
      RulePreviewReason.processPath,
    ]) {
      final preview = CoreRulePreview.fromJson({
        'status': 'incomplete',
        'reason': reason.name,
      });
      expect(preview.reason, reason);
      expect(preview.ruleMatch, isNull);
    }
    final preview = CoreRulePreview.fromJson({
      'status': 'incomplete',
      'reason': 'newReason',
      'ruleIndex': 0,
      'ruleType': 'GeoIP',
    });
    expect(preview.status, RulePreviewStatus.incomplete);
    expect(preview.reason, RulePreviewReason.unknown);
    expect(preview.ruleIndex, 0);
    expect(preview.ruleType, 'GeoIP');
    expect(preview.ruleMatch, isNull);
    expect(preview.policy, isNull);
    expect(preview.hops, isEmpty);
    expect(preview.trace, isEmpty);
    expect(preview.traceTruncated, isFalse);
    for (final response in [
      {'status': 'newStatus', 'policy': 'DIRECT'},
      {'status': 'matched'},
      {'status': 'incomplete'},
    ]) {
      expect(() => CoreRulePreview.fromJson(response), throwsFormatException);
    }
  });

  test('nested preview evidence keeps its verified preorder prefix', () {
    final preview = CoreRulePreview.fromJson({
      'status': 'incomplete',
      'reason': 'metadata',
      'trace': [
        {'depth': 0, 'type': 'SubRules', 'outcome': 'incomplete'},
        {
          'depth': 1,
          'type': 'Domain',
          'payload': 'old.test',
          'outcome': 'skipped',
          'table': 'work',
          'index': 0,
          'profileId': 42,
          'profileLine': 27,
        },
        {
          'depth': 1,
          'type': 'ProcessPath',
          'outcome': 'incomplete',
          'profileId': 41,
        },
        {'depth': 3, 'type': 'Domain', 'outcome': 'matched'},
        {'depth': 1, 'type': 'Match', 'outcome': 'matched'},
      ],
    });
    expect(preview.trace.length, 3);
    final member = preview.trace[1];
    expect(member.outcome, RulePreviewOutcome.skipped);
    expect(member.position, (table: 'work', index: 0));
    expect(member.profileLine, 27);
    expect(member.profileId, 42);
    expect(preview.trace.last.profileId, isNull);
    expect(preview.traceTruncated, isTrue);
  });

  test('a bounded trace may explain an earlier miss before fallback', () {
    final preview = CoreRulePreview.fromJson({
      'status': 'fallback',
      'policy': 'DIRECT',
      'traceRuleIndex': 12,
      'trace': [
        {'depth': 0, 'type': 'Or', 'outcome': 'missed'},
        for (var i = 0; i < 32; i++)
          {'depth': 1, 'type': 'Domain', 'outcome': 'missed'},
      ],
    });
    expect(preview.trace.length, 32);
    expect(preview.traceTruncated, isTrue);
    expect(preview.traceRuleIndex, 12);
    expect(preview.ruleMatch, isNull);
    expect(preview.policy, 'DIRECT');
  });

  test('a list validation reads only the entries the Core refuses', () async {
    final handler = _RecordingCoreHandler();

    final filters = await handler.validateFilters(['hk`jp', '(hk']);
    final proxies = await handler.validateProxies([
      {'name': 'a'},
      {'name': 'b'},
    ]);

    expect(handler.calls[CoreMethod.filterValidate], {
      'filters': ['hk`jp', '(hk'],
    });
    expect(filters, {1: 'missing closing )'});
    expect(proxies, {1: 'missing closing )'});
  });

  test('validateMitm sends the section and reads issues by list', () async {
    final handler = _RecordingCoreHandler();
    const rules = MitmRules(urlRewrite: ['^a _ reject', '^b c x']);

    final issues = await handler.validateMitm(rules);

    expect(handler.calls[CoreMethod.mitmValidate], rules.toJson());
    expect(issues, {
      MitmList.urlRewrite: {1: 'unknown type "x"'},
    });
  });

  test('captured requests are listed by connection and read by id', () async {
    final handler = _RecordingCoreHandler();

    final list = await handler.getMitmExchanges('connection-1');
    final cleared = await handler.getMitmExchange(7);

    expect(handler.calls[CoreMethod.mitmExchanges], {'id': 'connection-1'});
    expect(handler.calls[CoreMethod.mitmExchange], {'id': 7});
    expect(list.capturing, isTrue);
    expect(list.since, DateTime.utc(2026, 10, 28));
    expect(list.exchanges.single.pending, isTrue);
    expect(cleared, isNull);
  });

  test('every connection\'s requests are read a page at a time in the '
      'shape Concord answers', () async {
    final handler = _RecordingCoreHandler();

    final page = await handler.queryMitmExchanges(before: 20, limit: 64);

    expect(handler.calls[CoreMethod.mitmQuery], {'before': 20, 'limit': 64});
    expect(page.version, 9);
    expect(page.oldest, 3);
    expect(page.next, 8);
    final exchange = page.exchanges.single;
    expect(exchange.path, '/x?y=1');
    expect(exchange.statusClass, '5xx');
    expect(exchange.kind, 'json');
    expect(exchange.rewritten, isTrue);
    expect(exchange.connectionId, '41');
    expect(exchange.app?.processPath, '/usr/bin/curl');
  });

  test('the MITM certificate is read, and a missing answer fails', () async {
    final handler = _RecordingCoreHandler();

    final certificate = await handler.getMitmCertificate();

    expect(certificate?.subject, 'FlClash CA 0000ABCD');
    expect(certificate?.notAfter, DateTime.utc(2036, 10, 22));
    await expectLater(
      handler.generateMitmCertificate(),
      throwsA(
        isA<CoreMethodException>().having(
          (error) => error.code,
          'code',
          'empty_result',
        ),
      ),
    );
  });

  test('a check leaf is signed for the host it names', () async {
    final handler = _RecordingCoreHandler();

    final pem = await handler.issueMitmCertificate('check.invalid');

    expect(pem, '-----BEGIN CERTIFICATE-----');
    expect(handler.calls[CoreMethod.mitmIssueCertificate], {
      'host': 'check.invalid',
    });
  });

  test('a command answers nothing and a query answers its result', () async {
    final handler = _RecordingCoreHandler();

    await handler.forceGc();
    await handler.closeConnections();

    expect(await handler.isInit, isTrue);
    expect(await handler.validateConfig('/config.yaml'), isNull);
    expect(handler.calls[CoreMethod.configValidate], {'path': '/config.yaml'});
  });

  test(
    'getRules tells which rule stands at each place, in match order',
    () async {
      final handler = _RecordingCoreHandler();

      final rules = await handler.getRules();

      expect(rules.length, 2);
      expect(
        rules.holds(
          0,
          type: 'DOMAIN-SUFFIX',
          payload: 'example.com',
          target: 'A',
        ),
        isTrue,
      );
      expect(
        rules.holds(1, type: 'MATCH', payload: '', target: 'DIRECT'),
        isTrue,
      );
      expect(
        rules.holds(0, type: 'DOMAIN', payload: 'example.com', target: 'A'),
        isFalse,
      );
      expect(
        rules.holds(
          0,
          type: 'DOMAIN-SUFFIX',
          payload: 'example.co',
          target: 'A',
        ),
        isFalse,
      );
      expect(
        rules.holds(
          0,
          type: 'DOMAIN-SUFFIX',
          payload: 'example.com',
          target: 'B',
        ),
        isFalse,
      );
      expect(
        rules.holds(2, type: 'MATCH', payload: '', target: 'DIRECT'),
        isFalse,
      );
    },
  );

  test('dumpRuleSet sends the rule set path', () async {
    final handler = _RecordingCoreHandler();

    expect(await handler.dumpRuleSet('/rules.mrs'), '/home/responses/2.yaml');

    expect(handler.calls[CoreMethod.ruleSetDump], {'path': '/rules.mrs'});
  });

  test('decryptConfig sends the path and the age key', () async {
    final handler = _RecordingCoreHandler();

    await handler.decryptConfig('/profile.yaml', 'AGE-SECRET-KEY-1A');

    expect(handler.calls[CoreMethod.configDecrypt], {
      'path': '/profile.yaml',
      'age-secret-key': 'AGE-SECRET-KEY-1A',
    });
  });

  test(
    'compileRuleSet names a cached file and reads what the Core found',
    () async {
      final handler = _RecordingCoreHandler();

      final info = await handler.compileRuleSet(
        'abc',
        url: 'https://example.com/r.list',
      );

      expect(handler.calls[CoreMethod.ruleSetCompile], {
        'name': 'abc',
        'url': 'https://example.com/r.list',
      });
      expect(info, (
        behavior: RuleProviderBehavior.ipcidr,
        format: RuleProviderFormat.text,
      ));
    },
  );

  test(
    'a converted rule set requests strict validation without a URL',
    () async {
      final handler = _RecordingCoreHandler()
        ..ruleSetReply = {'behavior': 'classical', 'format': 'text'};
      Future<RuleSetInfo> validate() =>
          handler.compileRuleSet('abc.stage', validateClassical: true);
      for (final value in [null, false]) {
        if (value != null) handler.ruleSetReply['validated-classical'] = value;
        await expectLater(
          validate(),
          throwsA(
            isA<CoreMethodException>().having(
              (e) => e.code,
              'code',
              'unsupported_rule_set_validation',
            ),
          ),
        );
      }
      handler.ruleSetReply['validated-classical'] = true;
      expect((await validate()).behavior, RuleProviderBehavior.classical);
      expect(handler.calls[CoreMethod.ruleSetCompile], {
        'name': 'abc.stage',
        'url': '',
        'validate-classical': true,
      });
    },
  );

  test('event contract accepts batches and legacy single events', () async {
    final fixture =
        json.decode(
              await File('test/fixtures/core_protocol.json').readAsString(),
            )
            as Map<String, dynamic>;
    final call = CoreMethodCall.fromJson(
      Map<String, Object?>.from(fixture['eventCall'] as Map),
    );

    final events = coreEventsFromData(call.arguments);
    expect(events, hasLength(2));
    expect(events.first.type, CoreEventType.loaded);
    expect(events.last.type, CoreEventType.delay);

    final legacy = coreEventsFromData({'type': 'loaded', 'data': 'provider-b'});
    expect(legacy.single.data, 'provider-b');
  });

  test('event contract decodes the dns query the Core sends', () {
    final events = coreEventsFromData([
      {
        'type': 'dns',
        'data': {
          'domain': 'www.example.com',
          'type': 'A',
          'initiator': 'app',
          'answers': ['93.184.216.34'],
          'rcode': 'NOERROR',
          'delay': 0,
          'time': '2026-09-18T12:30:01.123456789+08:00',
        },
      },
      {
        'type': 'dns',
        'data': {
          'domain': 'missing.test',
          'type': 'AAAA',
          'initiator': 'unknown-initiator',
          'upstream': 'tls://1.1.1.1:853',
          'cached': true,
          'answers': <String>[],
          'error': 'i/o timeout',
          'delay': 5000,
          'time': '2026-09-18T04:30:02Z',
        },
      },
    ]);

    expect(events.map((event) => event.type), [
      CoreEventType.dns,
      CoreEventType.dns,
    ]);
    final queries = [
      for (final event in events)
        DnsQuery.fromJson(Map<String, Object?>.from(event.data as Map)),
    ];
    expect(queries.first.initiator, DnsQueryInitiator.app);
    expect(queries.first.upstream, isEmpty);
    expect(queries.first.cached, isFalse);
    expect(queries.first.answers, ['93.184.216.34']);
    expect(
      queries.first.time.toUtc(),
      DateTime.utc(2026, 9, 18, 4, 30, 1, 123, 456),
    );
    expect(queries.first.isFailed, isFalse);
    expect(queries.last.initiator, isNull);
    expect(queries.last.upstream, 'tls://1.1.1.1:853');
    expect(queries.last.cached, isTrue);
    expect(queries.last.rcode, isEmpty);
    expect(queries.last.isFailed, isTrue);
  });

  test('event contract skips malformed entries without dropping the batch', () {
    final events = coreEventsFromData([
      {'type': 'loaded', 'data': 'provider-a'},
      {'type': 'invalid-event', 'data': null},
      {'type': 'loaded', 'data': 'provider-b'},
    ]);

    expect(events.map((event) => event.data), ['provider-a', 'provider-b']);
  });

  test('core interface converts structured method results', () async {
    final handler = _RecordingCoreHandler();

    expect(await handler.getTraffic(false), const Traffic(up: 12, down: 34));
    expect(
      await handler.getTotalTraffic(false),
      const Traffic(up: 12, down: 34),
    );
    expect(
      await handler.testDelay(
        const TestDelayParams(
          proxyName: 'DIRECT',
          testUrl: 'https://example.com',
          timeout: 8000,
        ),
      ),
      const Delay(name: 'DIRECT', url: 'https://example.com', value: 42),
    );
    expect(
      await handler.getConnectionsWith((connections) => connections.single.id),
      'connection-1',
    );
    expect(await handler.getConnectionCount(), 3);
    expect((await handler.getExternalProviders()).single.name, 'provider-1');
    expect(
      (await handler.getExternalProvider('provider-1'))?.name,
      'provider-1',
    );
    expect(await handler.readConfig('/config.yaml'), {
      'mode': 'rule',
      'rule': ['MATCH,DIRECT'],
    });
    final memory = await handler.getMemoryStats();
    expect(memory.rss, 2048);
    expect(memory.runtimeTotal, 1024 + 256 + 64 + 32);
  });

  test('getProfileBase sends the path and reads what the Core kept', () async {
    final handler = _RecordingCoreHandler();

    final base = await handler.getProfileBase('/profiles/1.yaml');

    expect(handler.calls[CoreMethod.profileBase], {'path': '/profiles/1.yaml'});
    expect(
      base,
      const ProfileBase(
        config: {'mode': 'rule', 'rule': null},
        digest: 'abc',
        matchRules: ['MATCH,DIRECT'],
        proxies: 2,
        proxyGroups: 1,
        rules: 3,
      ),
    );
  });

  test('the outbounds and the built profile cross as plain JSON', () async {
    final handler = _RecordingCoreHandler();
    const base = SetupBase(path: '/profiles/1.yaml', overlay: 'mode: rule');

    final outbounds = await handler.getProfileOutbounds('/profiles/1.yaml');
    final built = await handler.buildProfile(base);

    expect(handler.calls[CoreMethod.profileOutbounds], {
      'path': '/profiles/1.yaml',
    });
    expect(outbounds['proxies'], [
      {'name': 'a', 'type': 'ss'},
    ]);
    expect(handler.calls[CoreMethod.profileBuild], base.toJson());
    expect(built, '/home/responses/1.yaml');
  });

  test('a proxy definition crosses as a nested mapping or null', () async {
    final handler = _RecordingCoreHandler();

    final definition = await handler.getProxyDefinition('a');
    final missing = await handler.getProxyDefinition('from-provider');

    expect(handler.calls[CoreMethod.proxyDefinition], {
      'name': 'from-provider',
    });
    expect(definition, {
      'name': 'a',
      'type': 'ss',
      'plugin-opts': {'mode': 'websocket'},
    });
    expect(missing, isNull);
  });

  test('setupConfig names a base only when the Core applies one', () async {
    final handler = _RecordingCoreHandler();
    const params = SetupParams(
      selectedMap: {},
      options: CoreOptions(testUrl: 'test'),
    );
    Object? sent() =>
        json.decode(json.encode(handler.calls[CoreMethod.configSetup]));

    await handler.setupConfig(params);
    expect(sent(), isNot(contains('base')));

    await handler.setupConfig(
      params.copyWith(
        base: const SetupBase(path: '/profiles/1.yaml', overlay: 'mode: rule'),
      ),
    );
    expect((sent()! as Map)['base'], {
      'path': '/profiles/1.yaml',
      'overlay': 'mode: rule',
    });
  });

  test('readConfig preserves structured core errors', () async {
    final handler = _FailingConfigCoreHandler();

    await expectLater(
      handler.readConfig('/missing.yaml'),
      throwsA(
        isA<CoreMethodException>()
            .having((error) => error.code, 'code', 'core_error')
            .having((error) => error.details, 'details', {
              'path': '/missing.yaml',
            }),
      ),
    );
  });

  test('readConfig rejects empty transport results', () async {
    final handler = _EmptyConfigCoreHandler();

    await expectLater(
      handler.readConfig('/config.yaml'),
      throwsA(
        isA<CoreMethodException>().having(
          (error) => error.code,
          'code',
          'empty_result',
        ),
      ),
    );
  });

  test('method response separates result and structured errors', () async {
    final fixture =
        json.decode(
              await File('test/fixtures/core_protocol.json').readAsString(),
            )
            as Map<String, dynamic>;
    final success = CoreMethodResponse.fromJson(
      Map<String, Object?>.from(fixture['successResponse'] as Map),
    );
    final structured = CoreMethodResponse.fromJson(
      Map<String, Object?>.from(fixture['structuredResponse'] as Map),
    );
    final failure = CoreMethodResponse.fromJson(
      Map<String, Object?>.from(fixture['errorResponse'] as Map),
    );
    final spilled = CoreMethodResponse.fromJson(
      Map<String, Object?>.from(fixture['spilledResponse'] as Map),
    );

    expect(success.unwrap<Object?>(), isNull);
    expect(success.toJson(), containsPair('result', null));
    expect(structured.result, isA<Map>());
    expect(structured.result, isNot(isA<String>()));
    expect(structured.unwrap<Map<String, dynamic>>()?['up'], 12);
    expect(
      () => failure.unwrap<Object?>(),
      throwsA(
        isA<CoreMethodException>()
            .having((error) => error.code, 'code', 'core_error')
            .having((error) => error.message, 'message', 'config not found'),
      ),
    );
    expect(failure.toJson(), contains('error'));
    expect(failure.toJson(), isNot(contains('code')));
    expect(failure.file, isNull);
    expect(failure.toJson(), isNot(contains('file')));
    expect(spilled.file, '/home/responses/1234.json');
    expect(spilled.toJson(), containsPair('file', '/home/responses/1234.json'));
  });
}
