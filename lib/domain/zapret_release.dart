const pinnedZapretRelease = ZapretRelease(
  version: '1.10.4',
  sha256: '291af673bd0238506f9548e0e94ca0abf244000f4c9a06960544fb01c5f97b34',
);

class ZapretRelease {
  const ZapretRelease({required this.version, required this.sha256});

  final String version;
  final String sha256;

  factory ZapretRelease.fromGitHub(Map<String, dynamic> json) {
    final version = json['tag_name'];
    if (json['draft'] != false ||
        json['prerelease'] != false ||
        version is! String ||
        !RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version)) {
      throw const FormatException('Zapret release metadata is invalid.');
    }
    final expectedName = 'zapret-discord-youtube-$version.zip';
    final assets = json['assets'];
    if (assets is! List) {
      throw const FormatException('Zapret release has no assets.');
    }
    for (final asset in assets) {
      if (asset is! Map || asset['name'] != expectedName) continue;
      final digest = asset['digest'];
      final size = asset['size'];
      if (digest is! String ||
          !RegExp(r'^sha256:[0-9a-fA-F]{64}$').hasMatch(digest) ||
          size is! int ||
          size < 100000 ||
          size > 100000000) {
        throw const FormatException('Zapret ZIP has no valid SHA-256 digest.');
      }
      return ZapretRelease(
        version: version,
        sha256: digest.substring(7).toLowerCase(),
      );
    }
    throw const FormatException('Zapret release has no supported ZIP asset.');
  }
}
