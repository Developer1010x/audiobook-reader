import 'package:flutter/material.dart';

/// Asks for a card's question and answer, filled in from a highlight.
///
/// A highlight is an answer without a question, so the reader writes the
/// question: that small act of rephrasing is half the learning. Returns null
/// on cancel.
Future<({String front, String back})?> showCardEditor({
  required BuildContext context,
  String? front,
  required String back,
}) {
  final frontField = TextEditingController(text: front ?? '');
  final backField = TextEditingController(text: back);

  return showDialog<({String front, String back})>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        final ready = frontField.text.trim().isNotEmpty &&
            backField.text.trim().isNotEmpty;
        return AlertDialog(
          title: const Text('Make a card'),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: frontField,
                  autofocus: true,
                  maxLines: 3,
                  minLines: 1,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Question',
                    hintText: 'What does this passage answer?',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: backField,
                  maxLines: 6,
                  minLines: 2,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Answer',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: ready
                  ? () => Navigator.pop(context, (
                        front: frontField.text.trim(),
                        back: backField.text.trim(),
                      ))
                  : null,
              child: const Text('Save card'),
            ),
          ],
        );
      },
    ),
  );
}
