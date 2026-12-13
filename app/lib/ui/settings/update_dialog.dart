import 'dart:async';
import 'dart:io';

import 'package:audiobook_reader/core/app_version.dart';
import 'package:audiobook_reader/core/runtime_env.dart';
import 'package:audiobook_reader/services/llm/llm_error.dart';
import 'package:audiobook_reader/services/updates/installer.dart';
import 'package:audiobook_reader/services/updates/release_info.dart';
import 'package:audiobook_reader/services/updates/updater.dart';
import 'package:audiobook_reader/ui/assist/markdown_text.dart';
import 'package:flutter/material.dart';

/// Offer [release], then download, check and install it.
Future<void> showUpdateDialog(BuildContext context, ReleaseInfo release) =>
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _UpdateDialog(release),
    );

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog(this.release);
  final ReleaseInfo release;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  CancellationToken? _working;
  double? _progress;
  String? _stage;
  String? _error;

  @override
  void dispose() {
    _working?.cancel();
    super.dispose();
  }

  Future<void> _update() async {
    final kind = InstallKind.current();
    if (kind == null || widget.release.assetFor(kind) == null) {
      await openInBrowser(widget.release.page);
      if (mounted) Navigator.pop(context);
      return;
    }
    final token = CancellationToken();
    setState(() {
      _working = token;
      _error = null;
      _stage = 'Downloading…';
    });
    try {
      final file = await Updater().download(widget.release, kind,
          cancel: token,
          onProgress: (p) => setState(() => _progress = p));
      setState(() {
        _progress = null;
        _stage = 'Installing…';
      });
      final outcome = await Installer.install(file, kind);
      if (!mounted) return;
      if (outcome == InstallOutcome.restarting) {
        setState(() => _stage = 'Restarting…');
        // Gives the script a moment to start before this process goes.
        await Future<void>.delayed(const Duration(milliseconds: 600));
        exit(0);
      }
      setState(() {
        _working = null;
        _stage = 'Your system installer has the update. Approve it there, '
            'then reopen Audier.';
      });
    } on Cancelled {
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() {
          _working = null;
          _stage = null;
          _error = '$e'.replaceFirst('Exception: ', '');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final release = widget.release;
    final busy = _working != null;
    return AlertDialog(
      title: Text('Audier ${release.version} is available'),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('You have $appVersion. Your books, notes and settings are kept.'),
            if (release.notes.isNotEmpty) ...[
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 260),
                child: SingleChildScrollView(child: MarkdownText(release.notes)),
              ),
            ],
            if (_stage != null) ...[
              const SizedBox(height: 16),
              Text(_stage!),
              if (busy) ...[
                const SizedBox(height: 8),
                LinearProgressIndicator(value: _progress),
              ],
            ],
            if (_error != null) ...[
              const SizedBox(height: 16),
              Text(_error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? () => _working?.cancel() : () => Navigator.pop(context),
          child: Text(busy ? 'Cancel' : 'Later'),
        ),
        if (!busy)
          FilledButton(
            onPressed: _update,
            child: Text(_error == null ? 'Update and restart' : 'Try again'),
          ),
      ],
    );
  }
}
