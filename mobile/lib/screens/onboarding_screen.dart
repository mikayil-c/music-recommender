import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../db.dart';

/// First-launch screen where the user picks favorite genres.
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  final Set<String> _selected = <String>{};
  bool _saving = false;

  String _genreLabel(String genre) {
    switch (genre) {
      case 'r&b':
        return 'R&B';
      case 'edm':
        return 'EDM';
      default:
        return genre[0].toUpperCase() + genre.substring(1);
    }
  }

  Future<void> _continue() async {
    final genres = kGenreOptions.where(_selected.contains).toList();
    if (genres.isEmpty || _saving) {
      return;
    }
    setState(() => _saving = true);
    try {
      await ref.read(settingsProvider.notifier).completeOnboarding(genres);
      if (!mounted) {
        return;
      }
      context.go('/home');
    } catch (_) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save your favorite genres')),
      );
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 24),
              Text('Music Recommender', style: theme.textTheme.headlineMedium),
              const SizedBox(height: 8),
              Text(
                'Pick the genres you love. They are stored only on this device and seed your first recommendations.',
                style: theme.textTheme.bodyLarge,
              ),
              const SizedBox(height: 24),
              Text('Favorite genres', style: theme.textTheme.titleMedium),
              const SizedBox(height: 12),
              Expanded(
                child: SingleChildScrollView(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: kGenreOptions.map((genre) {
                      final selected = _selected.contains(genre);
                      return FilterChip(
                        label: Text(_genreLabel(genre)),
                        selected: selected,
                        onSelected: (value) {
                          setState(() {
                            if (value) {
                              _selected.add(genre);
                            } else {
                              _selected.remove(genre);
                            }
                          });
                        },
                      );
                    }).toList(),
                  ),
                ),
              ),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _selected.isEmpty || _saving ? null : _continue,
                  child: _saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Continue'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
