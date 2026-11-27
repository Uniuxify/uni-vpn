import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/rule_data_validator_io.dart';
import 'package:uni_vpn_client/domain/policy.dart';

void main() {
  final executable = File('runtime/xray/v26.10.31/xray.exe');

  test(
    'installed Xray accepts known geodata and rejects unknown categories',
    () async {
      final validator = WindowsRuleDataValidator(
        findExecutable: () async => executable.absolute,
      );
      RoutingPolicy policy(Condition condition) => RoutingPolicy(
        paths: [
          createPath(
            name: 'Category',
            conditions: [condition],
            exit: ExitKind.direct,
            priority: 10,
          ),
        ],
      );
      await validator.validate(
        policy(const Condition(ConditionKind.geosite, ' CATEGORY-RU ')),
      );
      await validator.validate(
        policy(const Condition(ConditionKind.geoip, ' RU ')),
      );
      await expectLater(
        validator.validate(
          policy(
            const Condition(
              ConditionKind.geosite,
              'category-that-does-not-exist',
            ),
          ),
        ),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('geosite:category-that-does-not-exist'),
          ),
        ),
      );
    },
    skip: !Platform.isWindows || !executable.existsSync(),
  );
}
