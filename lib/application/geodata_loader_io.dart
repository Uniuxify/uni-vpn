import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../domain/geodata.dart';
import '../domain/policy.dart';
import 'geodata_loader.dart';
import 'xray_executable_io.dart';

class WindowsGeoDataLoader implements GeoDataLoader {
  WindowsGeoDataLoader({
    Future<XrayCoreSelection> Function()? selectCore,
    Map<String, String>? environment,
  }) : _environment = environment ?? Platform.environment,
       _selectCore =
           selectCore ??
           (() => selectXrayCore(
             action: 'inspecting geodata',
             environment: environment,
           ));
  final Map<String, String> _environment;
  final Future<XrayCoreSelection> Function() _selectCore;

  GeoDataSource _source(XrayCoreSelection core) =>
      core.comparison ? GeoDataSource.comparison : GeoDataSource.pinned;

  @override
  Future<GeoDataSource> source({required bool pinnedInstalled}) async {
    if (!_environment.containsKey('UNI_VPN_XRAY_PATH')) {
      return pinnedInstalled ? GeoDataSource.pinned : GeoDataSource.unavailable;
    }
    try {
      return _source(await _selectCore());
    } catch (_) {
      return GeoDataSource.unavailable;
    }
  }

  @override
  Future<GeoDataSnapshot> load(RoutingPolicy policy) async {
    final conditions = [
      for (final path in policy.paths.where((p) => p.enabled))
        ...analyzePath(path).selector.conditions,
    ];
    final sites = conditions
        .where((c) => c.kind == ConditionKind.geosite)
        .map((c) => c.value.toLowerCase())
        .toSet();
    final ips = conditions
        .where((c) => c.kind == ConditionKind.geoip)
        .map((c) => c.value.toLowerCase())
        .toSet();
    if (sites.isEmpty && ips.isEmpty) return const GeoDataSnapshot();
    try {
      final core = await _selectCore();
      final source = _source(core).description;
      Future<Uint8List?> read(String name) async {
        try {
          final file = File(
            '${core.executable.parent.path}${Platform.pathSeparator}$name.dat',
          );
          if (await file.length() > 64 * 1024 * 1024) return null;
          return await file.readAsBytes();
        } catch (_) {
          return null;
        }
      }

      final siteBytes = sites.isEmpty ? null : await read('geosite');
      final ipBytes = ips.isEmpty ? null : await read('geoip');
      return await Isolate.run(() {
        final foundSites = <String, GeoSiteCategory>{};
        final foundIps = <String, GeoIpCategory>{};
        for (final code in sites) {
          try {
            final category = siteBytes == null
                ? null
                : GeoSiteCategory.read(siteBytes, code);
            if (category != null) foundSites[code] = category;
          } catch (_) {
            /* Keep corrupt or unsupported categories uncertain. */
          }
        }
        for (final code in ips) {
          try {
            final category = ipBytes == null
                ? null
                : GeoIpCategory.read(ipBytes, code);
            if (category != null) foundIps[code] = category;
          } catch (_) {
            /* Keep corrupt or unsupported categories uncertain. */
          }
        }
        return GeoDataSnapshot(
          sites: foundSites,
          ips: foundIps,
          note:
              '$source ${foundSites.length + foundIps.length}/${sites.length + ips.length} categories read. Missing or unsupported matches remain uncertain; category membership is approximate.',
        );
      });
    } catch (_) {
      return const GeoDataSnapshot(
        note: 'Selected Xray geodata is unavailable. Category matches remain uncertain.',
      );
    }
  }
}

GeoDataLoader createGeoDataLoader() => WindowsGeoDataLoader();
