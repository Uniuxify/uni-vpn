import '../domain/policy.dart';
import 'geodata_loader.dart';

class UnavailableGeoDataLoader implements GeoDataLoader {
  @override
  Future<GeoDataSource> source({required bool pinnedInstalled}) async =>
      GeoDataSource.unavailable;

  @override
  Future<GeoDataSnapshot> load(RoutingPolicy policy) async =>
      const GeoDataSnapshot(
        note: 'Installed geodata is unavailable on this platform.',
      );
}

GeoDataLoader createGeoDataLoader() => UnavailableGeoDataLoader();
