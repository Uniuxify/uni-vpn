import 'dart:async';
import 'dart:io';

class PrivateConfigDirectory {
  const PrivateConfigDirectory(this.directory, {this.legacyFile});

  final Directory directory;
  final File? legacyFile;

  Future<File> prepare() async {
    if (!Platform.isWindows) {
      throw StateError('Private Xray configuration requires Windows.');
    }
    if (await FileSystemEntity.type(directory.path, followLinks: false) ==
        FileSystemEntityType.link) {
      throw StateError('Private Xray configuration directory is a link.');
    }
    await directory.create(recursive: true);
    await _restrictAccess();
    final old = legacyFile;
    if (old != null && await old.exists()) await old.delete();
    return File('${directory.path}${Platform.pathSeparator}active-config.json');
  }

  Future<void> _restrictAccess() async {
    const script = r'''
$ErrorActionPreference = 'Stop'
Import-Module Microsoft.PowerShell.Security -ErrorAction Stop
$path = $env:UNI_VPN_PRIVATE_DIR
$acl = [System.Security.AccessControl.DirectorySecurity]::new()
$acl.SetAccessRuleProtection($true, $false)
$inherit = [System.Security.AccessControl.InheritanceFlags]::ContainerInherit -bor [System.Security.AccessControl.InheritanceFlags]::ObjectInherit
$full = [System.Security.AccessControl.FileSystemRights]::FullControl
$propagation = [System.Security.AccessControl.PropagationFlags]::None
$allow = [System.Security.AccessControl.AccessControlType]::Allow
$identities = @(
  [System.Security.Principal.WindowsIdentity]::GetCurrent().User,
  [System.Security.Principal.SecurityIdentifier]::new('S-1-5-18'),
  [System.Security.Principal.SecurityIdentifier]::new('S-1-5-32-544')
)
foreach ($identity in $identities) {
  $rule = [System.Security.AccessControl.FileSystemAccessRule]::new($identity, $full, $inherit, $propagation, $allow)
  $acl.AddAccessRule($rule)
}
Set-Acl -LiteralPath $path -AclObject $acl
''';
    final process = await Process.start(
      'powershell.exe',
      [
        '-NoProfile',
        '-NonInteractive',
        '-WindowStyle',
        'Hidden',
        '-Command',
        script,
      ],
      environment: {
        'UNI_VPN_PRIVATE_DIR': directory.path,
        'PSModulePath':
            '${Platform.environment['SystemRoot']}\\System32\\WindowsPowerShell\\v1.0\\Modules',
      },
    );
    process.stdout.drain<void>();
    process.stderr.drain<void>();
    final exitCode = await process.exitCode.timeout(
      const Duration(seconds: 10),
      onTimeout: () async {
        process.kill();
        await process.exitCode.timeout(const Duration(seconds: 2));
        throw TimeoutException('Xray configuration ACL setup timed out.');
      },
    );
    if (exitCode != 0) {
      throw StateError(
        'Could not protect the Xray configuration directory. No credentials were written.',
      );
    }
  }
}
