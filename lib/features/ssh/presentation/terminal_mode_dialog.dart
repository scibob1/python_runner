import 'package:flutter/material.dart';

import 'pages/terminal_settings_page.dart';

/// Opens the terminal mode settings. They used to be a dialog; the content is
/// long enough that it now has a page of its own, and this keeps the old entry
/// point for the screens that open it.
Future<void> showTerminalModeDialog(BuildContext context) {
  return Navigator.push<void>(
    context,
    MaterialPageRoute<void>(builder: (_) => const TerminalSettingsPage()),
  );
}
