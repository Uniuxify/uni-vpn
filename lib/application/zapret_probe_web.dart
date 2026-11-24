import 'zapret_strategy_test.dart';

class PreviewZapretProbe implements ZapretProbe {
  @override
  Future<Duration?> check(ZapretTarget target) async => null;
}

ZapretProbe createZapretProbe() => PreviewZapretProbe();
