import 'package:audiobook_reader/models/book.dart';
import 'package:flutter/material.dart';

/// How a reader, which knows only its own book, offers the others.
class ReadNext {
  const ReadNext({required this.find, required this.open});

  /// Books to read after this one, each with why.
  final Future<List<(Book, String)>> Function() find;
  final void Function(Book) open;
}

/// What to read after this book.
class ReadNextList extends StatefulWidget {
  const ReadNextList(this.readNext, {super.key});

  final ReadNext readNext;

  @override
  State<ReadNextList> createState() => _ReadNextListState();
}

class _ReadNextListState extends State<ReadNextList> {
  late final _found = widget.readNext.find();

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: _found,
        builder: (context, snapshot) {
          final books = snapshot.data ?? const [];
          if (books.isEmpty) return const SizedBox.shrink();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Divider(height: 36),
              Text('Read next', style: Theme.of(context).textTheme.labelLarge),
              for (final (book, why) in books)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.auto_stories_outlined),
                  title: Text(book.title,
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(why),
                  onTap: () => widget.readNext.open(book),
                ),
            ],
          );
        },
      );
}
