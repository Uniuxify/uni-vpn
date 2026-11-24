import '../domain/policy.dart';
import 'rule_data_validator.dart';

class PreviewRuleDataValidator implements RuleDataValidator {
  @override
  Future<void> validate(RoutingPolicy policy) async {
    if (policy.paths.any(
      (path) => path.nodes.any(
        (node) => node.conditions.any(
          (condition) =>
              condition.kind == ConditionKind.geosite ||
              condition.kind == ConditionKind.geoip,
        ),
      ),
    )) {
      throw StateError('Rule data validation requires Windows Xray.');
    }
  }
}

RuleDataValidator createRuleDataValidator() => PreviewRuleDataValidator();
