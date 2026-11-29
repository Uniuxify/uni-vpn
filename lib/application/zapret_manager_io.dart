import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'process_shutdown_io.dart';
import 'installer_process_io.dart';
import 'tun_readiness_io.dart';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../domain/zapret_release.dart';
import '../domain/zapret_plan.dart';
import 'zapret_manager.dart';

class WindowsZapretManager implements ZapretManager {
  // Both verified release archives contain identical program files.
  static const _programHashes = {
    'bin/winws.exe':
        'affb4f69d2ea302a7abccd5325d81826e140ddae014f1e070bc4a6c0dd555188',
    'bin/WinDivert.dll':
        'c1e060ee19444a259b2162f8af0f3fe8c4428a1c6f694dce20de194ac8d7d9a2',
    'bin/WinDivert64.sys':
        '8da085332782708d8767bcace5327a6ec7283c17cfb85e40b03cd2323a90ddc2',
    'bin/cygwin1.dll':
        '103104a52e5293ce418944725df19e2bf81ad9269b9a120d71d39028e821499b',
  };
  static const _archiveHashes = {
    '1.10.3':
        '244314ae1c24538a0d751601da8e0c925c843371eec4456eb15f14c4fd6b7058',
  };

  static String? _archiveHash(String version) =>
      version == pinnedZapretRelease.version
      ? pinnedZapretRelease.sha256
      : _archiveHashes[version];

  WindowsZapretManager({
    http.Client? client,
    InstallerProcessRunner? processRunner,
    Future<Directory> Function()? supportDirectory,
    this.captureInterfaceIndex,
  }) : _client = client ?? http.Client(),
       _processRunner = processRunner ?? InstallerProcessRunner(),
       _supportDirectory = supportDirectory ?? getApplicationSupportDirectory;
  final http.Client _client;
  final InstallerProcessRunner _processRunner;
  final int? captureInterfaceIndex;
  final Future<Directory> Function() _supportDirectory;
  Process? _process;
  File? _hostlist;
  bool _ready = false;
  int? _earlyExitCode;
  final _unexpectedExits = StreamController<String>.broadcast();

  @override
  Stream<String> get unexpectedExits => _unexpectedExits.stream;

  Future<Directory> get _root async {
    final support = await _supportDirectory();
    return Directory('${support.path}${Platform.pathSeparator}zapret');
  }

  @override
  Future<ZapretRelease> checkLatest() async {
    final request = http.Request(
      'GET',
      Uri.https(
        'api.github.com',
        '/repos/Flowseal/zapret-discord-youtube/releases/latest',
      ),
    )..followRedirects = false;
    final http.StreamedResponse response;
    try {
      response = await _client
          .send(request)
          .timeout(const Duration(seconds: 15));
    } catch (_) {
      throw StateError('Could not check Zapret releases.');
    }
    if (response.statusCode != 200) {
      throw StateError(
        'GitHub release check returned HTTP ${response.statusCode}.',
      );
    }
    final bytes = <int>[];
    await for (final chunk in response.stream.timeout(
      const Duration(seconds: 15),
    )) {
      bytes.addAll(chunk);
      if (bytes.length > 1024 * 1024) {
        throw const FormatException('Zapret release metadata is too large.');
      }
    }
    return ZapretRelease.fromGitHub(
      jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>,
    );
  }

  @override
  Future<List<String>> installedVersions() async {
    final root = await _root;
    if (!await root.exists()) return [];
    final names = <String>[];
    await for (final entry in root.list(followLinks: false)) {
      if (entry is! Directory) continue;
      final version = entry.uri.pathSegments
          .where((segment) => segment.isNotEmpty)
          .last;
      if (!RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version)) continue;
      names.add(version);
    }
    names.sort((a, b) {
      final left = a.split('.').map(BigInt.parse).toList();
      final right = b.split('.').map(BigInt.parse).toList();
      for (var i = 0; i < 3; i++) {
        if (left[i] != right[i]) return left[i].compareTo(right[i]);
      }
      return 0;
    });
    return [
      for (final version in names.reversed)
        if ((await strategies(version)).isNotEmpty) version,
    ];
  }

  @override
  Future<void> install(ZapretRelease release) async {
    if (!Platform.isWindows) {
      throw StateError('Zapret is available on Windows only.');
    }
    final root = await _root;
    await root.create(recursive: true);
    final support = await _supportDirectory();
    final script = File(
      '${support.path}${Platform.pathSeparator}install-zapret.ps1',
    );
    final exitCode = await _processRunner.run(
      'Zapret',
      'powershell.exe',
      [
        '-NoProfile',
        '-NonInteractive',
        '-WindowStyle',
        'Hidden',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        script.path,
        '-Version',
        release.version,
        '-Sha256',
        release.sha256,
        '-DestinationRoot',
        root.path,
        if (_archiveHash(release.version) != null &&
            (await strategies(release.version)).isEmpty)
          '-Repair',
      ],
      prepare: () async {
        await script.writeAsString(
          await rootBundle.loadString('scripts/install-zapret.ps1'),
          flush: true,
        );
      },
      cleanup: () async {
        if (await script.exists()) await script.delete();
      },
    );
    if (exitCode != 0) {
      throw StateError('Zapret download or checksum validation failed.');
    }
  }

  @override
  Future<List<String>> strategies(String version) async {
    if (!RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version)) {
      throw const FormatException('Invalid Zapret version.');
    }
    try {
      return await _readInstalledStrategies(version);
    } on FileSystemException {
      // A damaged or inaccessible version must not hide an older usable one.
      return [];
    }
  }

  Future<List<String>> _readInstalledStrategies(String version) async {
    final root = await _root;
    final package = Directory(
      '${root.path}${Platform.pathSeparator}$version${Platform.pathSeparator}zapret-discord-youtube-$version',
    );
    final marker = File(
      '${root.path}${Platform.pathSeparator}$version${Platform.pathSeparator}.verified-release',
    );
    if (!await marker.exists() || await marker.length() > 256) return [];
    final verification = ascii
        .decode(await marker.readAsBytes(), allowInvalid: true)
        .trim();
    final archiveHash = _archiveHash(version);
    if (!RegExp('^${RegExp.escape(version)} [0-9a-f]{64}\$')
            .hasMatch(verification) ||
        (archiveHash != null && verification != '$version $archiveHash')) {
      return [];
    }
    if (!await package.exists()) return [];
    for (final path in [
      'bin/winws.exe',
      'bin/WinDivert.dll',
      'bin/WinDivert64.sys',
      'lists/list-google.txt',
    ]) {
      if (await FileSystemEntity.type(
            '${package.path}/$path',
            followLinks: false,
          ) !=
          FileSystemEntityType.file) {
        return [];
      }
    }
    if (archiveHash != null) {
      for (final entry in _programHashes.entries) {
        final file = File('${package.path}/${entry.key}');
        if (await FileSystemEntity.type(file.path, followLinks: false) !=
            FileSystemEntityType.file) {
          return [];
        }
        final digest = await sha256.bind(file.openRead()).first;
        if (digest.toString() != entry.value) return [];
      }
    }
    final result = <String>[];
    await for (final entry in package.list(followLinks: false)) {
      if (entry is File &&
          RegExp(
            r'^general.*\.bat$',
            caseSensitive: false,
          ).hasMatch(entry.uri.pathSegments.last)) {
        result.add(entry.uri.pathSegments.last);
      }
    }
    final digits = RegExp(r'\d+');
    String order(String value) => value.toLowerCase().replaceAllMapped(
      digits,
      (match) => match[0]!.padLeft(10, '0'),
    );
    result.sort((a, b) => order(a).compareTo(order(b)));
    return result;
  }

  @override
  Future<void> prepareStrategyTests() async {
    const checkError = 'Could not check for an existing Zapret process.';
    final ProcessResult result;
    try {
      result = await Process.run('powershell.exe', [
        '-NoProfile',
        '-NonInteractive',
        '-WindowStyle',
        'Hidden',
        '-Command',
        r'@(Get-Process -Name winws,winws2 -ErrorAction SilentlyContinue).Count',
      ]);
    } on ProcessException {
      throw StateError(checkError);
    }
    final count = int.tryParse(result.stdout.toString().trim());
    if (result.exitCode != 0 || count == null) {
      throw StateError(checkError);
    }
    if (count > 0) {
      throw StateError(
        'Stop the other Zapret instance before testing strategies.',
      );
    }
    await findWindowsPhysicalInterface();
  }

  @override
  Future<void> start(
    ZapretPlan plan, {
    required String version,
    required String strategy,
    bool bindToPhysicalInterface = false,
  }) async {
    if (!Platform.isWindows) {
      throw StateError('Zapret is available on Windows only.');
    }
    if (_process != null) throw StateError('Zapret is already running.');
    if (_archiveHash(version) == null) {
      throw StateError(
        'This build does not support the selected Zapret release.',
      );
    }
    _ready = false;
    _earlyExitCode = null;
    if (!(await strategies(version)).contains(strategy)) {
      throw StateError(
        'Zapret strategy is unavailable. Reopen the app and check the verified installation in Settings.',
      );
    }
    final interfaceIndex = bindToPhysicalInterface
        ? await findWindowsPhysicalInterface()
        : captureInterfaceIndex;
    final root = await _root;
    final package = Directory(
      '${root.path}${Platform.pathSeparator}$version${Platform.pathSeparator}zapret-discord-youtube-$version',
    );
    final bin = Directory('${package.path}${Platform.pathSeparator}bin');
    final executable = File('${bin.path}${Platform.pathSeparator}winws.exe');
    if (!await executable.exists()) {
      throw StateError(
        'Zapret executable is missing. Reinstall the verified release.',
      );
    }
    final strategyFile = File(
      '${package.path}${Platform.pathSeparator}$strategy',
    );
    final hostlist = File(
      '${root.path}${Platform.pathSeparator}selected-hosts.txt',
    );
    _hostlist = hostlist;
    try {
      await hostlist.writeAsString('${plan.domains.join('\n')}\n', flush: true);
      final googleList = File('${package.path}/lists/list-google.txt');
      if (await FileSystemEntity.type(googleList.path, followLinks: false) !=
          FileSystemEntityType.file) {
        throw StateError(
          'Zapret domain list is missing. Reinstall the verified release.',
        );
      }
      final googleDomains = (await googleList.readAsLines())
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty && !line.startsWith('#'));
      final arguments = compileZapretStrategy(
        await strategyFile.readAsString(),
        plan,
        binDirectory: bin.path,
        hostlistPath: hostlist.path,
        googleDomains: googleDomains,
      );
      final process = await Process.start(executable.path, [
        if (interfaceIndex != null) '--wf-iface=$interfaceIndex',
        ...arguments,
      ], workingDirectory: bin.path);
      _process = process;
      process.exitCode.then((code) {
        if (!identical(_process, process)) return;
        if (_ready) {
          _unexpectedExits.add(
            'Zapret stopped unexpectedly (exit code $code). Selected domains are no longer processed.',
          );
        } else {
          _earlyExitCode = code;
        }
      });
      process.stdout.drain<void>();
      process.stderr.drain<void>();
      final exitedEarly = await Future.any<bool>([
        process.exitCode.then((_) => true),
        Future<bool>.delayed(const Duration(seconds: 2), () => false),
      ]);
      if (exitedEarly) {
        throw StateError(
          'Zapret stopped during startup. Administrator rights may be required.',
        );
      }
      if (_earlyExitCode != null) {
        throw StateError('Zapret stopped before startup completed.');
      }
      _ready = true;
    } catch (_) {
      await stop();
      rethrow;
    }
  }

  @override
  Future<void> stop() async {
    _ready = false;
    final process = _process;
    if (process != null) {
      await stopOwnedProcess(process, 'Zapret');
      _process = null;
    }
    final hostlist = _hostlist;
    if (hostlist != null) {
      try {
        await hostlist.delete();
      } on PathNotFoundException {
        // The list is already absent.
      } on FileSystemException {
        throw StateError('Could not remove the temporary Zapret domain list.');
      }
    }
    _hostlist = null;
  }
}

ZapretManager createZapretManager() => WindowsZapretManager();
