import 'dart:async';
import 'dart:io';

import 'package:dartssh2/dartssh2.dart';

import '../ssh_connection.dart';

/// A short, fixed description of why a connection attempt or a connection
/// failed, for the log. The exception's own text can contain the address that
/// was connected to, so it is never logged.
String safeErrorKind(Object error) {
  if (error is SshCancelled) return 'cancelled';
  if (error is SshFailure) return error.kind.name;
  if (error is SSHAuthError) return 'authentication failed';
  if (error is SSHHostkeyError) return 'host key rejected';
  if (error is SSHKeyDecodeError) return 'private key unreadable';
  if (error is TimeoutException) return 'timeout';
  if (error is SocketException || error is SSHSocketError) {
    return 'network error';
  }
  if (error is SSHError) return 'ssh protocol error';
  return 'error';
}

/// Whether trying again can help. A wrong password, a rejected host key, an
/// unreadable key or a dismissed prompt will fail the same way every time, and
/// retrying a login with a wrong password would also risk locking the account
/// or being banned by the server.
bool isRetryableConnectError(Object error) {
  if (error is SshCancelled || error is SshFailure) return false;
  if (error is SSHAuthError ||
      error is SSHHostkeyError ||
      error is SSHKeyDecodeError) {
    return false;
  }
  return true;
}
