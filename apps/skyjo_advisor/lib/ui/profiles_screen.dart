import 'package:flutter/material.dart';
import 'package:skyjo_engine/skyjo_engine.dart';

import '../services/profile_store.dart';

/// Manage the saved profiles of recurring, real opponents.
class ProfilesScreen extends StatefulWidget {
  const ProfilesScreen({super.key, required this.store});

  final ProfileStore store;

  @override
  State<ProfilesScreen> createState() => _ProfilesScreenState();
}

class _ProfilesScreenState extends State<ProfilesScreen> {
  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.store,
      builder: (context, _) {
        final profiles = widget.store.profiles;
        return Scaffold(
          appBar: AppBar(title: const Text('Profiles')),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: () => _edit(null),
            icon: const Icon(Icons.person_add),
            label: const Text('New'),
          ),
          body: profiles.isEmpty
              ? const _EmptyState()
              : ListView.separated(
                  padding: const EdgeInsets.only(bottom: 88),
                  itemCount: profiles.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final profile = profiles[index];
                    return ListTile(
                      leading: CircleAvatar(
                        child: Text(profile.name.substring(0, 1).toUpperCase()),
                      ),
                      title: Text(profile.name),
                      subtitle: Text(_describe(profile)),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline),
                        tooltip: 'Delete',
                        onPressed: () => _confirmDelete(profile),
                      ),
                      onTap: () => _edit(profile),
                    );
                  },
                ),
        );
      },
    );
  }

  static String _describe(PlayerProfile profile) {
    if (profile.roundsObserved == 0) {
      return 'No games logged yet — generic model in use';
    }
    final pace = profile.averageTurnsToClose;
    return [
      '${profile.roundsObserved} rounds logged',
      if (pace != null) 'closes in ~${pace.toStringAsFixed(1)} turns',
      if (profile.closingRiskBias != 0)
        profile.closingRiskBias > 0 ? 'closes early' : 'closes late',
    ].join(' · ');
  }

  Future<void> _edit(PlayerProfile? existing) async {
    final result = await showDialog<PlayerProfile>(
      context: context,
      builder: (context) => _ProfileEditorDialog(
        existing: existing,
        takenNames: {
          for (final p in widget.store.profiles)
            if (p.name != existing?.name) p.name,
        },
      ),
    );
    if (result == null) return;
    await widget.store.save(result, replacing: existing?.name);
  }

  Future<void> _confirmDelete(PlayerProfile profile) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete ${profile.name}?'),
        content: const Text(
          'Their logged stats are removed. Matches in progress keep the '
          'name but fall back to the generic opponent model.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed ?? false) await widget.store.delete(profile.name);
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.people_outline,
              size: 48,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text('No profiles yet', style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              'Save the people you play with regularly. Their observed pace '
              'feeds the opponent model; card values are dealt at random, so '
              'no profile can predict those.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProfileEditorDialog extends StatefulWidget {
  const _ProfileEditorDialog({required this.existing, required this.takenNames});

  final PlayerProfile? existing;
  final Set<String> takenNames;

  @override
  State<_ProfileEditorDialog> createState() => _ProfileEditorDialogState();
}

class _ProfileEditorDialogState extends State<_ProfileEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _rounds;
  late final TextEditingController _pace;
  late double _closingRiskBias;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _name = TextEditingController(text: existing?.name ?? '');
    _rounds = TextEditingController(
      text: (existing?.roundsObserved ?? 0).toString(),
    );
    _pace = TextEditingController(
      text: existing?.averageTurnsToClose?.toString() ?? '',
    );
    _closingRiskBias = existing?.closingRiskBias ?? 0;
  }

  @override
  void dispose() {
    _name.dispose();
    _rounds.dispose();
    _pace.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(widget.existing == null ? 'New profile' : 'Edit profile'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextFormField(
                controller: _name,
                autofocus: true,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Name'),
                validator: (value) {
                  final name = value?.trim() ?? '';
                  if (name.isEmpty) return 'A name is required';
                  if (widget.takenNames.contains(name)) {
                    return 'That name is already used';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _rounds,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Rounds logged',
                  helperText: 'Stats below are ignored while this is 0',
                ),
                validator: (value) {
                  final parsed = int.tryParse(value?.trim() ?? '');
                  if (parsed == null || parsed < 0) {
                    return 'Whole number, 0 or more';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _pace,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: 'Average turns to finish their grid',
                  helperText:
                      'Leave blank for the generic pace. Counts turns taken, '
                      'so a typical player is near $kCellsToResolvePerRound.',
                  helperMaxLines: 3,
                ),
                validator: (value) {
                  final text = value?.trim() ?? '';
                  if (text.isEmpty) return null;
                  final parsed = double.tryParse(text);
                  if (parsed == null || parsed <= 0) {
                    return 'A positive number, or blank';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 16),
              Text('Closing risk bias', style: theme.textTheme.labelLarge),
              Slider(
                value: _closingRiskBias,
                min: -1,
                max: 1,
                divisions: 20,
                label: _closingRiskBias.toStringAsFixed(2),
                onChanged: (value) => setState(() => _closingRiskBias = value),
              ),
              Text(
                'Negative: waits for a safe position. Positive: closes early '
                'and carries risk. Recorded for later — the v1 opponent model '
                'does not read it yet.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Save')),
      ],
    );
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final pace = _pace.text.trim();
    Navigator.pop(
      context,
      PlayerProfile(
        name: _name.text.trim(),
        roundsObserved: int.parse(_rounds.text.trim()),
        averageTurnsToClose: pace.isEmpty ? null : double.parse(pace),
        closingRiskBias: _closingRiskBias,
      ),
    );
  }
}
