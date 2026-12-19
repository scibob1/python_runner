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
