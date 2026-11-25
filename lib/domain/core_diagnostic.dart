enum CoreIssue {
  udp443Rejected,
  connectionRefused,
  connectionTimeout,
  dnsFailure,
  realityFailure,
  tlsFailure,
  networkUnreachable,
  permissionDenied,
  transportFailure,
  otherWarning,
  outputUnavailable;

  String get message => switch (this) {
    udp443Rejected => 'The selected VLESS flow rejected UDP on port 443.',
    connectionRefused => 'A connection was refused by its destination.',
    connectionTimeout => 'A network connection timed out.',
    dnsFailure => 'Xray could not resolve a destination name.',
    realityFailure => 'A REALITY connection failed.',
    tlsFailure => 'A TLS connection failed.',
    networkUnreachable => 'A destination network is unreachable.',
    permissionDenied => 'Windows denied a network or adapter operation.',
    transportFailure => 'Xray could not establish an outbound connection.',
    otherWarning => 'Xray reported an unclassified warning or error.',
    outputUnavailable => 'Some Xray diagnostic output could not be read.',
  };
}

class CoreDiagnostic {
  const CoreDiagnostic({
    required this.issue,
    required this.count,
    required this.lastSeen,
  });

  final CoreIssue issue;
  final int count;
  final DateTime lastSeen;
}
