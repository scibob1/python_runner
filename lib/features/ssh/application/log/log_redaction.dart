/// Keeps connection details out of the terminal log.
///
/// For an SSH session the log may say who connected (the user name) and
/// nothing else about the login: no host name or address, no port, no
/// password, key, passphrase or fingerprint. Those never reach the log
/// through the app's own messages (they use the user name only); this cleans
/// what the server prints itself.
library;

final RegExp _lastLogin = RegExp(r'(Last (?:failed )?login:[^\n]*? from )\S+');

/// [text] with the server's own name or address ([host]) replaced by
/// `<host>`, and the address a "Last login ... from" line names replaced by
/// `<address>`. Anything else the server prints is left as it is.
String redactConnectionDetails(String text, {required String host}) {
  var result = text;
  final name = host.trim();
  if (name.length >= 3) {
    result = result.replaceAll(
      RegExp(RegExp.escape(name), caseSensitive: false),
      '<host>',
    );
  }
  return result.replaceAllMapped(_lastLogin, (m) => '${m[1]}<address>');
}

final List<RegExp> _tokens = <RegExp>[
  RegExp(r'\bgh[pousr]_[A-Za-z0-9]{20,}'),
  RegExp(r'\bgithub_pat_[A-Za-z0-9_]{20,}'),
  RegExp(r'\bsk-[A-Za-z0-9_-]{20,}'),
  RegExp(r'\bAKIA[0-9A-Z]{16}\b'),
  RegExp(r'\bxox[abprs]-[A-Za-z0-9-]{10,}'),
  RegExp(r'\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}'),
  RegExp(
    r'-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(-----END [A-Z ]*PRIVATE KEY-----|$)',
  ),
];

/// A value after `Bearer`, after `token=` and the like, or in `user:value@host`.
/// A call such as `token = load_token()` is left alone.
final List<RegExp> _labelled = <RegExp>[
  RegExp(r'(\bbearer\s+)[A-Za-z0-9._~+/=-]{16,}', caseSensitive: false),
  RegExp(
    r'''((?:token|password|passwd|secret|api[_-]?key)["']?\s*[=:]\s*["']?)(?![A-Za-z0-9_.]*[(\[<])[^\s"'()\[\]{},;&<>$]{6,}''',
    caseSensitive: false,
  ),
  RegExp(r'([a-z][a-z0-9+.-]*://[^/\s:@]+:)[^@\s/]+(?=@)', caseSensitive: false),
];

/// [text] with access tokens, passwords and private keys replaced by
/// `<redacted>`. It knows common shapes only, not every possible secret.
String redactSecrets(String text) {
  var result = text;
  for (final pattern in _tokens) {
    result = result.replaceAll(pattern, '<redacted>');
  }
  for (final pattern in _labelled) {
    result = result.replaceAllMapped(pattern, (m) => '${m[1]}<redacted>');
  }
  return result;
}
