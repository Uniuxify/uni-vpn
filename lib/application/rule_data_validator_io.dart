import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../domain/policy.dart';
import 'android_backend.dart';
import 'rule_data_validator.dart';
import 'xray_executable_io.dart';

class WindowsRuleDataValidator implements RuleDataValidator {
  WindowsRuleDataValidator({Future<File> Function()? findExecutable})
    : _findExecutable =
          findExecutable ??
          (() => findXrayExecutable(action: 'using geosite or geoip rules'));

  final Future<File> Function() _findExecutable;

  @override
  Future<void> validate(RoutingPolicy policy) async {
    final categories = _categories(policy);
    if (categories.isEmpty) return;
    final executable = await _findExecutable();
    for (final condition in categories) {
      await _validateCategory(executable, condition);
    }
  }

  Future<void> _validateCategory(File executable, Condition condition) async {
    final directory = await Directory.systemTemp.createTemp('uni-vpn-geodata-');
    final config = File(
      '${directory.path}${Platform.pathSeparator}config.json',
    );
    try {
      final value = '${condition.kind.name}:${condition.matchValue}';
      await config.writeAsString(_validationConfig(condition), flush: true);
      final process = await Process.start(
        executable.path,
        ['run', '-test', '-c', config.path],
        workingDirectory: executable.parent.path,
        environment: {'XRAY_LOCATION_ASSET': executable.parent.path},
      );
      process.stdout.drain<void>();
      process.stderr.drain<void>();
      final exitCode = await process.exitCode.timeout(
        const Duration(seconds: 15),
        onTimeout: () async {
          process.kill();
          await process.exitCode;
          throw TimeoutException('Xray rule data check timed out.');
        },
      );
      if (exitCode != 0) {
        throw FormatException(
          'Xray rule data rejected $value. Check the category and installed geodata.',
        );
      }
    } finally {
      if (await config.exists()) await config.delete();
      await directory.delete();
    }
  }
}

class AndroidRuleDataValidator implements RuleDataValidator {
  const AndroidRuleDataValidator({this.channel = androidTunnelChannel});

  final MethodChannel channel;

  @override
  Future<void> validate(RoutingPolicy policy) async {
    for (final condition in _categories(policy)) {
      final valid = await channel.invokeMethod<bool>(
        'validate',
        _validationConfig(condition),
      );
      if (valid != true) {
        throw FormatException(
          'Xray could not validate ${condition.kind.name}:${condition.matchValue}. '
          'Check the category and disconnect before editing routes.',
        );
      }
    }
  }
}

Iterable<Condition> _categories(RoutingPolicy policy) => {
  for (final path in policy.paths)
    for (final condition in analyzePath(path).selector.conditions)
      if (condition.kind == ConditionKind.geosite ||
          condition.kind == ConditionKind.geoip)
        (condition.kind, condition.matchValue): condition,
}.values;

String _validationConfig(Condition condition) {
  final field = condition.kind == ConditionKind.geosite ? 'domain' : 'ip';
  return jsonEncode({
    'inbounds': <Object>[],
    'outbounds': [
      {'tag': 'direct', 'protocol': 'freedom'},
    ],
    'routing': {
      'rules': [
        {
          'type': 'field',
          field: ['${condition.kind.name}:${condition.matchValue}'],
          'outboundTag': 'direct',
        },
      ],
    },
  });
}

RuleDataValidator createRuleDataValidator() => Platform.isAndroid
    ? const AndroidRuleDataValidator()
    : WindowsRuleDataValidator();
