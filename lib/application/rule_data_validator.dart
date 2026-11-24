import 'rule_data_validator_io.dart'
    if (dart.library.html) 'rule_data_validator_web.dart'
    as implementation;

import '../domain/policy.dart';

abstract interface class RuleDataValidator {
  Future<void> validate(RoutingPolicy policy);
}

RuleDataValidator createRuleDataValidator() =>
    implementation.createRuleDataValidator();
