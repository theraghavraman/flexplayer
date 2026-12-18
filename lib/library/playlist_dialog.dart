import 'package:flutter/material.dart';

import '../app_theme.dart';
import 'library_model.dart';
import 'library_store.dart';

/// Lets the user pick a saved playlist (or make a new one) and adds [items]
/// to it. Returns a short message for a snack bar, or null when cancelled.
Future<String?> addToPlaylistDialog(BuildContext context, LibraryStore store, List<VideoItem> items) async {
  if (items.isEmpty) return null;
  final lists = store.playlists;
  final choice = await showDialog<String>(
    context: context,
    builder: (dialog) => SimpleDialog(
      backgroundColor: FlexTheme.elevated,
      title: Text(items.length == 1 ? 'Add to playlist' : 'Add ${items.length} items to playlist'),
      children: [
        SimpleDialogOption(
          onPressed: () => Navigator.of(dialog).pop('+new'),
          child: const Row(children: [
            Icon(Icons.add_rounded, color: FlexTheme.accent),
            SizedBox(width: 12),
            Text('New playlist…'),
          ]),
        ),
        for (final p in lists)
          SimpleDialogOption(
            onPressed: () => Navigator.of(dialog).pop(p.id),
            child: Row(children: [
              const Icon(Icons.playlist_play_rounded),
              const SizedBox(width: 12),
              Expanded(child: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
              Text('${p.items.length}', style: const TextStyle(color: FlexTheme.muted)),
            ]),
          ),
      ],
    ),
  );
  if (choice == null || !context.mounted) return null;
  if (choice == '+new') {
    final name = await askText(context, title: 'New playlist', label: 'Name', initial: '');
    if (name == null) return null;
    final p = await store.createPlaylist(name, items);
    return 'Added to new playlist "${p.name}"';
  }
  final added = await store.addToPlaylist(choice, items);
  final name = store.playlists.firstWhere((p) => p.id == choice).name;
  return added == 0 ? 'Already in "$name"' : 'Added ${added == 1 ? '1 item' : '$added items'} to "$name"';
}

/// A one-field text dialog; null when cancelled or left empty.
Future<String?> askText(BuildContext context, {required String title, required String label, String initial = ''}) async {
  final controller = TextEditingController(text: initial);
  final result = await showDialog<String>(
    context: context,
    builder: (dialog) => AlertDialog(
      backgroundColor: FlexTheme.elevated,
      title: Text(title),
      content: TextField(
        controller: controller,
        autofocus: true,
        decoration: InputDecoration(labelText: label),
        onSubmitted: (v) => Navigator.of(dialog).pop(v),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(dialog).pop(), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.of(dialog).pop(controller.text), child: const Text('OK')),
      ],
    ),
  );
  controller.dispose();
  final text = result?.trim();
  return text == null || text.isEmpty ? null : text;
}
