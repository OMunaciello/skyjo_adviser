import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:skyjo_engine/skyjo_engine.dart';

import '../models/match_state.dart';
import '../models/turn_entry.dart';
import '../services/decision_service.dart';
import '../services/profile_store.dart';
import 'action_text.dart';
import 'advice_detail_screen.dart';
import 'card_palette.dart';
import 'profiles_screen.dart';
import 'widgets/advice_panel.dart';
import 'widgets/card_chip.dart';
import 'widgets/opponent_strip.dart';
import 'widgets/player_grid_view.dart';
import 'widgets/value_pad.dart';

/// The table screen: every grid, the piles, and the live recommendation.
///
/// The bottom zone has two faces — the advice panel, and the value pad that
/// replaces it whenever a card value is being asked for. They never need to
/// be visible at once (you record what happened, then read what to do), so
/// sharing one zone keeps the grids on screen.
class GameScreen extends StatefulWidget {
  const GameScreen({
    super.key,
    required this.match,
    required this.profiles,
    required this.onNewMatch,
    this.decisions,
  });

  final MatchState match;
  final ProfileStore profiles;
  final VoidCallback onNewMatch;

  /// Search backend, injectable so tests can drive the screen without
  /// spinning up rollouts. The screen creates and owns one when omitted.
  final DecisionService? decisions;

  @override
  State<GameScreen> createState() => _GameScreenState();
}

class _GameScreenState extends State<GameScreen> {
  late final DecisionService _decisions = widget.decisions ?? DecisionService();
  late final bool _ownsDecisions = widget.decisions == null;
  final FocusNode _keyboardFocus = FocusNode();

  /// The turn currently being logged, if any.
  TurnEntry? _entry;

  /// Cell being set directly (long-press escape hatch), as (player, cell).
  (int, int)? _editing;

  /// Waiting for the value of the card the user just drew.
  bool _awaitingDrawnCard = false;

  /// Waiting for a card to add to the discard pile by hand.
  bool _pushingDiscard = false;

  /// Digits typed on a physical keyboard, pending commit.
  String _typed = '';

  Map<int, OpponentEstimate> _estimates = const {};

  MatchState get _match => widget.match;

  @override
  void initState() {
    super.initState();
    _match.addListener(_onMatchChanged);
    _decisions.addListener(_onServiceChanged);
    _refresh();
  }

  @override
  void dispose() {
    _match.removeListener(_onMatchChanged);
    _decisions.removeListener(_onServiceChanged);
    if (_ownsDecisions) _decisions.dispose();
    _keyboardFocus.dispose();
    super.dispose();
  }

  void _onServiceChanged() {
    if (mounted) setState(() {});
  }

  void _onMatchChanged() {
    if (!mounted) return;
    setState(_refresh);
  }

  void _refresh() {
    _recomputeEstimates();
    _syncAdvice();
  }

  /// Points the engine at whichever question the user can actually act on,
  /// and leaves it idle when that is none of them rather than burning
  /// battery on a recommendation nobody can use.
  ///
  /// During the deal that question is which two cards to turn face up; after
  /// it, on the user's own turn, it is what to play.
  void _syncAdvice() {
    if (_match.consistencyError != null) {
      _decisions.clear();
      return;
    }
    if (_match.awaitingMyOpeningFlips) {
      // Asked from the user's own seat: during the deal nobody is on turn,
      // and the starting player isn't known until the last card is entered.
      _decisions.requestOpeningFlip(
        _match.publicStateFor(MatchState.myIndex),
      );
      return;
    }
    if (_match.isMyTurn && !_match.isRoundOver) {
      _decisions.request(_match.publicState);
    } else {
      _decisions.clear();
    }
  }

  void _recomputeEstimates() {
    try {
      final state = _match.publicState;
      final belief = BeliefState.fromPublicGameState(state);
      final profiles = <int, PlayerProfile>{};
      for (var p = 0; p < _match.playerCount; p++) {
        final name = _match.seats[p].profileName;
        if (name == null) continue;
        final profile = widget.profiles.byName(name);
        if (profile != null) profiles[p] = profile;
      }
      final estimates = const RuleBasedOpponentEstimator().estimateOpponents(
        state: state,
        belief: belief,
        selfIndex: MatchState.myIndex,
        profiles: profiles,
      );
      _estimates = {for (final e in estimates) e.playerIndex: e};
    } on Object {
      // An inconsistent entry is reported by the advice panel; the strip
      // just drops its summaries until it is fixed.
      _estimates = const {};
    }
  }

  // ------------------------------------------------------------ interaction

  void _arm(TurnShape shape, {int? keptValue, int? discardedValue}) {
    setState(() {
      _editing = null;
      _awaitingDrawnCard = false;
      _typed = '';
      _entry = TurnEntry(
        shape: shape,
        playerIndex: _match.currentPlayerIndex,
        keptValue: keptValue,
        discardedValue: discardedValue,
      );
    });
  }

  void _cancelEntry() => setState(() {
    _entry = null;
    _editing = null;
    _awaitingDrawnCard = false;
    _pushingDiscard = false;
    _typed = '';
  });

  void _onCellTapped(int playerIndex, int cellIndex) {
    final entry = _entry;
    if (entry != null &&
        entry.playerIndex == playerIndex &&
        entry.nextPrompt(_match.gridOf(playerIndex)) is CellPrompt) {
      setState(() {
        _typed = '';
        _entry = entry.copyWith(cellIndex: cellIndex);
      });
      _maybeApply();
      return;
    }
    _startDirectEdit(playerIndex, cellIndex);
  }

  void _startDirectEdit(int playerIndex, int cellIndex) => setState(() {
    _entry = null;
    _awaitingDrawnCard = false;
    _typed = '';
    _editing = (playerIndex, cellIndex);
  });

  /// Feeds a picked value into whichever prompt is open.
  void _onValuePicked(int value) {
    _typed = '';

    if (_pushingDiscard) {
      setState(() => _pushingDiscard = false);
      _match.pushDiscard(value);
      return;
    }

    if (_awaitingDrawnCard) {
      setState(() => _awaitingDrawnCard = false);
      _match.setDrawnCard(value);
      return;
    }

    final editing = _editing;
    if (editing != null) {
      setState(() => _editing = null);
      _match.editCell(editing.$1, editing.$2, RevealedGridCell(value));
      return;
    }

    final entry = _entry;
    if (entry == null) return;
    final prompt = entry.nextPrompt(_match.gridOf(entry.playerIndex));
    if (prompt is! ValuePrompt) return;
    setState(() => _entry = entry.withValue(prompt.field, value));
    _maybeApply();
  }

  /// Applies the turn once every field has been answered.
  void _maybeApply() {
    final entry = _entry;
    if (entry == null) return;
    if (entry.nextPrompt(_match.gridOf(entry.playerIndex)) != null) return;

    setState(() => _entry = null);
    try {
      _match.applyTurn(entry);
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_messageOf(error))),
      );
    }
  }

  static String _messageOf(Object error) => switch (error) {
    StateError(:final message) => message,
    ArgumentError(:final message) => '$message',
    _ => error.toString(),
  };

  bool _cellEnabled(int playerIndex, int cellIndex) {
    final entry = _entry;
    if (entry == null) return true;
    if (entry.playerIndex != playerIndex) return false;
    final grid = _match.gridOf(playerIndex);
    if (entry.nextPrompt(grid) is! CellPrompt) return false;
    return entry.isLegalTarget(grid, cellIndex);
  }

  /// The cells the recommendation points at, outlined on the user's grid.
  ///
  /// A move picks out one cell; the deal recommends a pair of them.
  Set<int> get _recommendedCells {
    if (_entry != null) return const {};

    final opening = _decisions.openingFlip;
    if (opening != null) {
      if (!_match.awaitingMyOpeningFlips) return const {};
      // Between entering the first card and the search catching up, the
      // recommendation still names it. Outline only what is still face-down.
      final grid = _match.gridOf(MatchState.myIndex);
      return {
        for (final cell in opening.bestFlip.cellIndices)
          if (grid.cells[cell] is HiddenGridCell) cell,
      };
    }

    if (!_match.isMyTurn) return const {};
    final decision = _decisions.decision;
    if (decision == null) return const {};
    final cell = actionTargetCell(decision.bestAction);
    return cell == null ? const {} : {cell};
  }

  // -------------------------------------------------------------- keyboard

  /// Physical-keyboard entry, which is the fast path on Windows.
  ///
  /// Values that cannot be the prefix of a longer card value commit as soon
  /// as they are typed; `1` waits, since it could still become 10, 11 or 12.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (_activeValuePrompt == null) return KeyEventResult.ignored;

    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      _cancelEntry();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.backspace) {
      setState(() {
        _typed = _typed.isEmpty
            ? ''
            : _typed.substring(0, _typed.length - 1);
      });
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      _commitTyped();
      return KeyEventResult.handled;
    }

    final char = event.character;
    if (char == null) return KeyEventResult.ignored;
    if (char == '-' && _typed.isEmpty) {
      setState(() => _typed = '-');
      return KeyEventResult.handled;
    }
    if (char.length != 1 || char.codeUnitAt(0) < 0x30 || char.codeUnitAt(0) > 0x39) {
      return KeyEventResult.ignored;
    }

    final next = '$_typed$char';
    final parsed = int.tryParse(next);
    if (parsed == null) return KeyEventResult.ignored;

    // Commit immediately unless a longer value could still start with this.
    final isPrefix = kCardValues.any(
      (v) => v != parsed && v.toString().startsWith(next),
    );
    if (!isPrefix && kCardValues.contains(parsed)) {
      _onValuePicked(parsed);
      setState(() {});
      return KeyEventResult.handled;
    }
    setState(() => _typed = next);
    return KeyEventResult.handled;
  }

  void _commitTyped() {
    final parsed = int.tryParse(_typed);
    if (parsed != null && kCardValues.contains(parsed)) {
      _onValuePicked(parsed);
    }
    setState(() => _typed = '');
  }

  /// The value prompt currently on screen, if the pad is showing one.
  ValuePrompt? get _activeValuePrompt {
    if (_pushingDiscard) {
      return const ValuePrompt('Card for the discard', TurnField.discarded);
    }
    if (_awaitingDrawnCard) {
      return const ValuePrompt('Card you drew', TurnField.kept);
    }
    if (_editing != null) {
      return const ValuePrompt('Set this cell', TurnField.revealed);
    }
    final entry = _entry;
    if (entry == null) return null;
    final prompt = entry.nextPrompt(_match.gridOf(entry.playerIndex));
    return prompt is ValuePrompt ? prompt : null;
  }

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Focus(
      focusNode: _keyboardFocus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: Scaffold(
        appBar: AppBar(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Round ${_match.roundNumber}'),
              Text(
                _match.isMyTurn
                    ? 'Your turn'
                    : '${_match.seats[_match.currentPlayerIndex].name}\'s turn',
                style: theme.textTheme.labelSmall,
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'Undo',
              icon: const Icon(Icons.undo),
              onPressed: _match.canUndo
                  ? () {
                      _cancelEntry();
                      _match.undo();
                    }
                  : null,
            ),
            _buildMenu(context),
          ],
        ),
        body: LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 900;
            final table = _buildTable(context, isWide: isWide);
            final zone = _buildBottomZone(context);

            if (isWide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: table),
                  const VerticalDivider(width: 1),
                  SizedBox(
                    width: 380,
                    child: SingleChildScrollView(child: zone),
                  ),
                ],
              );
            }

            return Column(
              children: [
                Expanded(child: table),
                Material(
                  elevation: 8,
                  color: theme.colorScheme.surface,
                  child: SafeArea(top: false, child: zone),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildMenu(BuildContext context) {
    return PopupMenuButton<void Function()>(
      onSelected: (action) => action(),
      itemBuilder: (context) => [
        PopupMenuItem(
          value: () {
            _cancelEntry();
            _match.startNextRound();
          },
          child: const ListTile(
            leading: Icon(Icons.restart_alt),
            title: Text('Next round'),
            contentPadding: EdgeInsets.zero,
          ),
        ),
        PopupMenuItem(
          value: _promptRoundCloser,
          child: const ListTile(
            leading: Icon(Icons.flag_outlined),
            title: Text('Who closed the round?'),
            contentPadding: EdgeInsets.zero,
          ),
        ),
        PopupMenuItem(
          value: () => _match.popDiscard(),
          child: const ListTile(
            leading: Icon(Icons.layers_clear),
            title: Text('Remove top discard'),
            contentPadding: EdgeInsets.zero,
          ),
        ),
        const PopupMenuDivider(),
        for (final quality in SearchQuality.values)
          PopupMenuItem(
            value: () => setState(() {
              _decisions.quality = quality;
              _syncAdvice();
            }),
            child: ListTile(
              leading: Icon(
                _decisions.quality == quality
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
              ),
              title: Text('${quality.label} search'),
              subtitle: Text('${quality.samples} sampled worlds'),
              contentPadding: EdgeInsets.zero,
            ),
          ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => ProfilesScreen(store: widget.profiles),
            ),
          ),
          child: const ListTile(
            leading: Icon(Icons.people_outline),
            title: Text('Profiles'),
            contentPadding: EdgeInsets.zero,
          ),
        ),
        PopupMenuItem(
          value: widget.onNewMatch,
          child: const ListTile(
            leading: Icon(Icons.exit_to_app),
            title: Text('New match'),
            contentPadding: EdgeInsets.zero,
          ),
        ),
      ],
    );
  }

  Widget _buildTable(BuildContext context, {required bool isWide}) {
    final theme = Theme.of(context);
    final lap = _match.finalLapTurnsRemaining;

    return ListView(
      padding: const EdgeInsets.only(bottom: 16),
      children: [
        if (_match.isOpeningPhase)
          Container(
            width: double.infinity,
            color: theme.colorScheme.primaryContainer,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(
              _dealBannerText,
              style: TextStyle(color: theme.colorScheme.onPrimaryContainer),
            ),
          ),
        if (lap != null)
          Container(
            width: double.infinity,
            color: theme.colorScheme.errorContainer,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(
              lap == 0
                  ? 'Round over — everyone has had their last turn.'
                  : '${_match.seats[_match.roundCloserIndex!].name} closed the '
                        'round. $lap turn${lap == 1 ? '' : 's'} left.',
              style: TextStyle(color: theme.colorScheme.onErrorContainer),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (_match.roundCloserIndex == MatchState.myIndex) ...[
                        Icon(
                          Icons.flag,
                          size: 14,
                          color: theme.colorScheme.error,
                        ),
                        const SizedBox(width: 4),
                      ],
                      Text(
                        _match.seats[MatchState.myIndex].name,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  Text(
                    '${_match.visibleScoreOf(MatchState.myIndex)} showing · '
                    '${_match.hiddenCountOf(MatchState.myIndex)} face-down',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 6),
                  PlayerGridView(
                    grid: _match.gridOf(MatchState.myIndex),
                    cellExtent: isWide ? 62 : 54,
                    highlightedCells: _recommendedCells,
                    isCellEnabled: (cell) =>
                        _cellEnabled(MatchState.myIndex, cell),
                    onTapCell: (cell) =>
                        _onCellTapped(MatchState.myIndex, cell),
                    onLongPressCell: (cell) =>
                        _startDirectEdit(MatchState.myIndex, cell),
                  ),
                ],
              ),
              const SizedBox(width: 20),
              _buildPiles(context),
            ],
          ),
        ),
        const SizedBox(height: 10),
        OpponentStrip(
          match: _match,
          estimates: _estimates,
          cellExtent: isWide ? 36 : 30,
          isCellEnabled: _cellEnabled,
          onTapCell: _onCellTapped,
          onLongPressCell: _startDirectEdit,
        ),
      ],
    );
  }

  /// What the deal banner asks for next: the user's own cards first, then
  /// everyone else's, then who that makes the starting player.
  String get _dealBannerText {
    if (_match.awaitingMyOpeningFlips) {
      final owed = _match.openingFlipsRemainingFor(MatchState.myIndex);
      return 'The deal — turn $owed of your cards face up, then tap them to '
          'enter what they are.';
    }
    final pending = [
      for (var p = 0; p < _match.playerCount; p++)
        if (p != MatchState.myIndex && _match.openingFlipsRemainingFor(p) > 0)
          _match.seats[p].name,
    ];
    return 'The deal — enter the two cards turned up by '
        '${_joinNames(pending)}. Highest total starts, and the engine counts '
        'those cards either way.';
  }

  static String _joinNames(List<String> names) => switch (names.length) {
    0 => 'everyone else',
    1 => names.single,
    _ => '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}',
  };

  Widget _buildPiles(BuildContext context) {
    final theme = Theme.of(context);
    final labelStyle = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('DISCARD', style: labelStyle),
        const SizedBox(height: 4),
        CardChip(
          value: _match.discardTop,
          onTap: () => setState(() {
            _entry = null;
            _editing = null;
            _awaitingDrawnCard = false;
            _pushingDiscard = true;
          }),
        ),
        const SizedBox(height: 12),
        Text('DRAWN', style: labelStyle),
        const SizedBox(height: 4),
        CardChip(
          value: _match.drawnCard,
          onTap: () {
            if (_match.drawnCard != null) {
              _match.setDrawnCard(null);
            } else {
              setState(() {
                _entry = null;
                _editing = null;
                _awaitingDrawnCard = true;
              });
            }
          },
        ),
      ],
    );
  }

  Widget _buildBottomZone(BuildContext context) {
    if (_pushingDiscard) {
      return ValuePad(
        prompt: _withTyped('Card to put on top of the discard pile'),
        onCancel: _cancelEntry,
        onValue: _onValuePicked,
      );
    }

    if (_awaitingDrawnCard) {
      return ValuePad(
        prompt: _withTyped('Card you drew from the deck'),
        onCancel: _cancelEntry,
        onValue: _onValuePicked,
      );
    }

    final editing = _editing;
    if (editing != null) {
      final name = _match.seats[editing.$1].name;
      return ValuePad(
        prompt: _withTyped('$name · ${cellLabel(editing.$2)}'),
        onCancel: _cancelEntry,
        onValue: _onValuePicked,
        actions: [
          PadAction(
            label: 'Face-down',
            icon: Icons.visibility_off_outlined,
            onPressed: () {
              setState(() => _editing = null);
              _match.editCell(editing.$1, editing.$2, const HiddenGridCell());
            },
          ),
        ],
      );
    }

    final entry = _entry;
    if (entry != null) {
      final prompt = entry.nextPrompt(_match.gridOf(entry.playerIndex));
      if (prompt is ValuePrompt) {
        return ValuePad(
          prompt: _withTyped(prompt.label),
          onCancel: _cancelEntry,
          onValue: _onValuePicked,
        );
      }
      if (prompt is CellPrompt) {
        return _PromptBar(label: prompt.label, onCancel: _cancelEntry);
      }
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AdvicePanel(
          match: _match,
          service: _decisions,
          onOpenDetail: _openDetail,
        ),
        const Divider(height: 1),
        _buildTurnBar(context),
      ],
    );
  }

  /// Shows what has been typed so far on a physical keyboard, so multi-digit
  /// values are visible before they commit.
  String _withTyped(String label) => _typed.isEmpty ? label : '$label — $_typed';

  Widget _buildTurnBar(BuildContext context) {
    final theme = Theme.of(context);
    final hasDiscard = _match.discardTop != null;
    final children = <Widget>[];

    if (_match.awaitingMyOpeningFlips) {
      // No move is legal until the opening cards are up, so the bar offers
      // none — only the escape hatch, for a game joined already in progress.
      children.add(
        Text(
          'Tap each card you turned over to enter its value.',
          style: theme.textTheme.bodyMedium,
        ),
      );
    } else if (_match.isRoundOver) {
      children.add(
        FilledButton.icon(
          onPressed: () {
            _cancelEntry();
            _match.startNextRound();
          },
          icon: const Icon(Icons.restart_alt),
          label: const Text('Next round'),
        ),
      );
    } else if (_match.isMyTurn) {
      if (_match.drawnCard == null) {
        children.addAll([
          FilledButton.tonalIcon(
            onPressed: hasDiscard
                ? () => _arm(TurnShape.tookDiscard)
                : null,
            icon: const Icon(Icons.download),
            label: Text(
              hasDiscard
                  ? 'Take the ${_match.discardTop}'
                  : 'Discard empty',
            ),
          ),
          FilledButton.tonalIcon(
            onPressed: () => setState(() {
              _entry = null;
              _editing = null;
              _awaitingDrawnCard = true;
            }),
            icon: const Icon(Icons.style),
            label: const Text('Draw from deck'),
          ),
        ]);
      } else {
        children.addAll([
          FilledButton.tonalIcon(
            onPressed: () => _arm(
              TurnShape.drewAndKept,
              keptValue: _match.drawnCard,
            ),
            icon: const Icon(Icons.swap_horiz),
            label: const Text('Swap it in'),
          ),
          FilledButton.tonalIcon(
            onPressed: () => _arm(
              TurnShape.drewAndDiscarded,
              discardedValue: _match.drawnCard,
            ),
            icon: const Icon(Icons.flip),
            label: const Text('Throw it away & flip'),
          ),
        ]);
      }
    } else {
      for (final shape in TurnShape.values) {
        final enabled = shape != TurnShape.tookDiscard || hasDiscard;
        children.add(
          FilledButton.tonal(
            onPressed: enabled ? () => _arm(shape) : null,
            child: Text(shape.shortLabel),
          ),
        );
      }
    }

    children.add(
      TextButton(
        onPressed: () {
          _cancelEntry();
          _match.skipTurn();
        },
        child: const Text('Skip'),
      ),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            switch (_match) {
              final m when m.awaitingMyOpeningFlips => 'THE DEAL',
              final m when m.isMyTurn => 'YOUR MOVE',
              _ => 'LOG THEIR TURN',
            },
            style: theme.textTheme.labelSmall?.copyWith(
              letterSpacing: 1.2,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 8, children: children),
        ],
      ),
    );
  }

  void _openDetail() {
    final decision = _decisions.decision;
    if (decision == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AdviceDetailScreen(
          decision: decision,
          discardTop: _match.discardTop,
          drawnCard: _match.drawnCard,
        ),
      ),
    );
  }

  Future<void> _promptRoundCloser() async {
    final chosen = await showDialog<int?>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Who ended the round?'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, -1),
            child: const Text('Nobody yet'),
          ),
          for (var p = 0; p < _match.playerCount; p++)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, p),
              child: Text(_match.seats[p].name),
            ),
        ],
      ),
    );
    if (chosen == null) return;
    _match.setRoundCloser(chosen < 0 ? null : chosen);
  }
}

/// The bar shown while the app is waiting for a cell to be tapped.
class _PromptBar extends StatelessWidget {
  const _PromptBar({required this.label, required this.onCancel});

  final String label;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      color: theme.colorScheme.primaryContainer,
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      child: Row(
        children: [
          Icon(
            Icons.touch_app_outlined,
            color: theme.colorScheme.onPrimaryContainer,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.onPrimaryContainer,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          TextButton(onPressed: onCancel, child: const Text('Cancel')),
        ],
      ),
    );
  }
}
