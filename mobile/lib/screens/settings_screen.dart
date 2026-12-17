import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../db.dart';
import '../player.dart';

/// Settings screen for backend URL, speed multiplier and local data.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  late final TextEditingController _urlController;

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController(
      text: ref.read(settingsProvider).backendUrl,
    );
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _saveBackendUrl() async {
    final raw = _urlController.text.trim();
    var normalized = raw;
    while (normalized.endsWith('/')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    final uri = Uri.tryParse(normalized);
    final valid =
        uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
    if (!valid) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Enter a valid http(s) URL')),
        );
      }
      return;
    }
    await ref.read(settingsProvider.notifier).setBackendUrl(normalized);
    if (!mounted) {
      return;
    }
    _urlController.text = normalized;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Backend URL saved')));
  }

  Future<void> _clearAllData() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Clear all data?'),
        content: const Text(
          'This deletes your listening history, liked tracks and settings '
          'from this device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }
    await ref.read(settingsProvider.notifier).clearAllData();
    ref.read(playerProvider.notifier).clear();
    if (!mounted) {
      return;
    }
    context.go('/onboarding');
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final selectedSpeed = const [1, 10, 60].contains(settings.speedMultiplier)
        ? settings.speedMultiplier
        : 1;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Backend', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          TextField(
            controller: _urlController,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'Backend URL',
              helperText: 'Android emulator default: http://10.0.2.2:8000',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton(
              onPressed: () => unawaited(_saveBackendUrl()),
              child: const Text('Save'),
            ),
          ),
          const Divider(height: 32),
          Text(
            'Simulated player speed',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 1, label: Text('1x')),
              ButtonSegment(value: 10, label: Text('10x')),
              ButtonSegment(value: 60, label: Text('60x')),
            ],
            selected: {selectedSpeed},
            onSelectionChanged: (selection) {
              if (selection.isNotEmpty) {
                unawaited(
                  ref
                      .read(settingsProvider.notifier)
                      .setSpeedMultiplier(selection.first),
                );
              }
            },
          ),
          const Divider(height: 32),
          Text(
            'Favorite genres',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: settings.favoriteGenres
                .map((genre) => Chip(label: Text(genre)))
                .toList(),
          ),
          const Divider(height: 32),
          Text('Local data', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => unawaited(_clearAllData()),
            icon: const Icon(Icons.delete_forever),
            label: const Text('Clear all data'),
          ),
          const SizedBox(height: 24),
          Center(
            child: Text('v0.7', style: Theme.of(context).textTheme.bodySmall),
          ),
        ],
      ),
    );
  }
}
