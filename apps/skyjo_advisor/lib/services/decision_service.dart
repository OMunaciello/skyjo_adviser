import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:skyjo_engine/skyjo_engine.dart';

/// How much search to spend per decision.
enum SearchQuality {
  fast(800, 'Fast'),
  normal(1600, 'Normal'),
  accurate(3200, 'Accurate');

  const SearchQuality(this.samples, this.label);

  /// Determinized worlds per decision, passed to [DecisionEngine.samples].
  final int samples;
  final String label;

  /// Determinized deals per candidate opening flip.
  ///
  /// Four times the mid-round budget, which still costs less: the deal has
  /// two candidates to weigh where a mid-round turn has a dozen or more, and
  /// the gap between two openings is far smaller than the gap between two
  /// moves, so it needs the extra resolution to show up at all.
  int get openingFlipSamples => samples * 4;
}

/// Runs [DecisionEngine] off the UI thread and keeps the latest result.
///
/// [DecisionEngine.decide] plays every candidate action out to the end of
/// the round across hundreds of sampled worlds, which is far too slow for
/// the UI thread on a phone. Requests are therefore debounced, coalesced to
/// one in-flight computation, and run in a background isolate.
///
/// While a new result is being computed the previous one stays available
/// (flagged [isStale]) rather than blanking the panel — a recommendation
/// that is a few edits out of date is more useful at the table than an
/// empty box.
class DecisionService extends ChangeNotifier {
  static const Duration _debounceDelay = Duration(milliseconds: 250);

  Decision? _decision;
  OpeningFlipDecision? _openingFlip;
  String? _error;
  bool _busy = false;
  bool _stale = false;
  SearchQuality _quality = SearchQuality.normal;

  _Request? _queued;
  Timer? _debounce;

  /// Incremented on every new request so a slow result from a superseded
  /// request cannot overwrite a newer one.
  int _generation = 0;

  Decision? get decision => _decision;

  /// The latest deal-time recommendation, or `null` if the last request was
  /// for a move. The two are mutually exclusive — only one of them can apply
  /// at a given point in a round.
  OpeningFlipDecision? get openingFlip => _openingFlip;

  /// A readable explanation of why the last decision failed, or `null`.
  String? get error => _error;

  /// Whether a computation is currently running.
  bool get isBusy => _busy;

  /// Whether [decision] predates the current table state.
  bool get isStale => _stale;

  SearchQuality get quality => _quality;

  set quality(SearchQuality value) {
    if (value == _quality) return;
    _quality = value;
    notifyListeners();
  }

  /// Asks for a move recommendation at [state], replacing any pending
  /// request.
  void request(PublicGameState state) =>
      _enqueue(state, isOpeningFlip: false);

  /// Asks which cards [state]'s current player should turn face up for the
  /// deal, replacing any pending request.
  void requestOpeningFlip(PublicGameState state) =>
      _enqueue(state, isOpeningFlip: true);

  void _enqueue(PublicGameState state, {required bool isOpeningFlip}) {
    _queued = _Request(state, isOpeningFlip: isOpeningFlip);
    _stale = isOpeningFlip ? _openingFlip != null : _decision != null;
    _generation++;
    notifyListeners();

    _debounce?.cancel();
    _debounce = Timer(_debounceDelay, _drain);
  }

  /// Drops the current recommendation — used when it stops applying, e.g.
  /// when the turn passes to an opponent.
  void clear() {
    _debounce?.cancel();
    _queued = null;
    _generation++;
    _decision = null;
    _openingFlip = null;
    _error = null;
    _stale = false;
    notifyListeners();
  }

  Future<void> _drain() async {
    if (_busy) return; // _drain runs again when the current pass finishes.
    final request = _queued;
    if (request == null) return;
    _queued = null;

    final generation = _generation;
    // Locals: the closures below must not capture `this`, which is not
    // sendable to an isolate.
    final state = request.state;
    final samples = _quality.samples;
    final openingSamples = _quality.openingFlipSamples;

    _busy = true;
    notifyListeners();

    Decision? move;
    OpeningFlipDecision? flip;
    String? failure;
    try {
      if (request.isOpeningFlip) {
        flip = await Isolate.run(
          () => OpeningFlipAdvisor(samples: openingSamples).advise(state),
        );
      } else {
        move = await Isolate.run(
          () => DecisionEngine(samples: samples).decide(state),
        );
      }
    } on Object catch (e) {
      failure = _describe(e);
    }

    _busy = false;
    if (generation == _generation) {
      _decision = move;
      _openingFlip = flip;
      _error = failure;
      _stale = false;
    }
    notifyListeners();

    if (_queued != null) unawaited(_drain());
  }

  /// Turns an engine exception into something worth showing at a table.
  static String _describe(Object error) => switch (error) {
    StateError(:final message) => message,
    ArgumentError(:final message) => '$message',
    _ => error.toString(),
  };

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }
}

/// A pending search: the table it applies to, and which question to ask of
/// it.
class _Request {
  final PublicGameState state;

  /// True for "which cards should I turn up", false for "what should I do".
  final bool isOpeningFlip;

  const _Request(this.state, {required this.isOpeningFlip});
}
