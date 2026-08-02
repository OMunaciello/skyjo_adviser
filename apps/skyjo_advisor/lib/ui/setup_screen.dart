import 'package:flutter/material.dart';
import 'package:skyjo_engine/skyjo_engine.dart';

import '../models/seat.dart';
import '../services/profile_store.dart';
import 'profiles_screen.dart';

/// Match setup: how many people are at the table, and who they are.
class SetupScreen extends StatefulWidget {
  const SetupScreen({
    super.key,
    required this.profiles,
    required this.lastRoster,
    required this.onStart,
  });

  final ProfileStore profiles;

  /// The seating of the previous match, offered as a one-tap reuse.
  final List<Seat>? lastRoster;

  final void Function(List<Seat> seats) onStart;

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  static const int _minPlayers = 2;
  static const int _maxPlayers = 8;

  final List<_SeatDraft> _drafts = [];

  @override
  void initState() {
    super.initState();
    final roster = widget.lastRoster;
    if (roster != null && roster.length >= _minPlayers) {
      for (final seat in roster.take(_maxPlayers)) {
        _drafts.add(_SeatDraft(name: seat.name, profileName: seat.profileName));
      }
    } else {
      _drafts.addAll([
        _SeatDraft(name: 'Me'),
        _SeatDraft(name: 'Opponent 1'),
        _SeatDraft(name: 'Opponent 2'),
      ]);
    }
  }

  @override
  void dispose() {
    for (final draft in _drafts) {
      draft.dispose();
    }
    super.dispose();
  }

  void _setPlayerCount(int count) {
    setState(() {
      while (_drafts.length > count) {
        _drafts.removeLast().dispose();
      }
      while (_drafts.length < count) {
        _drafts.add(_SeatDraft(name: 'Opponent ${_drafts.length}'));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AnimatedBuilder(
      animation: widget.profiles,
      builder: (context, _) {
        final available = widget.profiles.profiles;
        final names = {for (final p in available) p.name};

        return Scaffold(
          appBar: AppBar(
            title: const Text('New match'),
            actions: [
              IconButton(
                tooltip: 'Profiles',
                icon: const Icon(Icons.people_outline),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ProfilesScreen(store: widget.profiles),
                  ),
                ),
              ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
            children: [
              Text('Players at the table', style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  for (var n = _minPlayers; n <= _maxPlayers; n++)
                    ChoiceChip(
                      label: Text('$n'),
                      selected: _drafts.length == n,
                      onSelected: (_) => _setPlayerCount(n),
                    ),
                ],
              ),
              const SizedBox(height: 20),
              Text('Seats', style: theme.textTheme.titleMedium),
              Text(
                'You are always the first seat. Link an opponent to a saved '
                'profile to use their observed pace in the estimates.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              for (var i = 0; i < _drafts.length; i++)
                _SeatRow(
                  key: ValueKey(_drafts[i]),
                  index: i,
                  draft: _drafts[i],
                  profiles: available,
                  onChanged: () => setState(() {}),
                  // A profile deleted since the last match should not leave
                  // a dangling selection in the dropdown.
                  isProfileValid: (name) => names.contains(name),
                ),
              const SizedBox(height: 12),
              Card(
                color: theme.colorScheme.surfaceContainerHighest.withValues(
                  alpha: 0.4,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Icon(
                        Icons.info_outline,
                        size: 18,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Deal, then flip $kInitialFaceUpCells cards each. '
                          'Long-press a cell on the next screen to enter '
                          'those starting cards.',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: _start,
            icon: const Icon(Icons.play_arrow),
            label: const Text('Start match'),
          ),
        );
      },
    );
  }

  void _start() {
    final seats = <Seat>[];
    for (var i = 0; i < _drafts.length; i++) {
      final draft = _drafts[i];
      final typed = draft.controller.text.trim();
      seats.add(
        Seat(
          name: typed.isEmpty ? (i == 0 ? 'Me' : 'Opponent $i') : typed,
          profileName: draft.profileName,
        ),
      );
    }
    widget.onStart(seats);
  }
}

class _SeatRow extends StatelessWidget {
  const _SeatRow({
    super.key,
    required this.index,
    required this.draft,
    required this.profiles,
    required this.onChanged,
    required this.isProfileValid,
  });

  final int index;
  final _SeatDraft draft;
  final List<PlayerProfile> profiles;
  final VoidCallback onChanged;
  final bool Function(String name) isProfileValid;

  @override
  Widget build(BuildContext context) {
    final selected = draft.profileName != null && isProfileValid(draft.profileName!)
        ? draft.profileName
        : null;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 34,
            child: Text(
              index == 0 ? 'You' : '#${index + 1}',
              style: Theme.of(context).textTheme.labelMedium,
            ),
          ),
          Expanded(
            flex: 3,
            child: TextField(
              controller: draft.controller,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                isDense: true,
                border: OutlineInputBorder(),
                labelText: 'Name',
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 3,
            child: DropdownButtonFormField<String?>(
              initialValue: selected,
              isExpanded: true,
              decoration: const InputDecoration(
                isDense: true,
                border: OutlineInputBorder(),
                labelText: 'Profile',
              ),
              items: [
                const DropdownMenuItem<String?>(child: Text('None')),
                for (final profile in profiles)
                  DropdownMenuItem<String?>(
                    value: profile.name,
                    child: Text(profile.name, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (value) {
                draft.profileName = value;
                if (value != null) draft.controller.text = value;
                onChanged();
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _SeatDraft {
  _SeatDraft({required String name, this.profileName})
    : controller = TextEditingController(text: name);

  final TextEditingController controller;
  String? profileName;

  void dispose() => controller.dispose();
}
