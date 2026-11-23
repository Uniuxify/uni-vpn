import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/domain/zapret_release.dart';

Map<String, dynamic> release({String version = '1.10.4', String? digest}) => {
  'tag_name': version,
  'draft': false,
  'prerelease': false,
  'assets': [
    {
      'name': 'zapret-discord-youtube-$version.zip',
      'digest': digest ?? 'sha256:${'a' * 64}',
      'size': 1518649,
    },
  ],
};

void main() {
  test('official Zapret release metadata yields a pinned digest', () {
    final parsed = ZapretRelease.fromGitHub(release());
    expect(parsed.version, '1.10.4');
    expect(parsed.sha256, 'a' * 64);
  });

  test('Zapret release rejects missing checksum and unsafe version', () {
    expect(
      () => ZapretRelease.fromGitHub(release(digest: '')),
      throwsFormatException,
    );
    expect(
      () => ZapretRelease.fromGitHub(release(version: '../bad')),
      throwsFormatException,
    );
  });
}
