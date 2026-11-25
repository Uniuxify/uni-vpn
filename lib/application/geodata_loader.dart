import 'geodata_loader_io.dart'
    if (dart.library.html) 'geodata_loader_web.dart'
    as implementation;
import '../domain/geodata.dart';
import '../domain/policy.dart';
import '../domain/route_inspector.dart';

class GeoDataSnapshot {
  const GeoDataSnapshot({
    this.sites = const {},
    this.ips = const {},
    this.note = '',
  });
  final Map<String, GeoSiteCategory> sites;
  final Map<String, GeoIpCategory> ips;
  final String note;
  RouteMatch match(Condition condition, String? domain, String? ip) =>
      switch (condition.kind) {
        ConditionKind.geosite =>
          domain == null
              ? RouteMatch.unknown
              : sites[condition.value.toLowerCase()]?.matches(domain) ??
                    RouteMatch.unknown,
        ConditionKind.geoip =>
          ip == null
              ? RouteMatch.unknown
              : ips[condition.value.toLowerCase()]?.matches(ip) ??
                    RouteMatch.unknown,
        _ => RouteMatch.unknown,
      };
}

abstract interface class GeoDataLoader {
  Future<GeoDataSnapshot> load(RoutingPolicy policy);
}

GeoDataLoader createGeoDataLoader() => implementation.createGeoDataLoader();
