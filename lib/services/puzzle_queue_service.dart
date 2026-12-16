import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:chess/chess.dart' as ch;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../ui.dart' show ChessPuzzle, titleCase;
import 'beginner_puzzles.dart';
import 'offline_puzzles.dart';

const String startingFen =
    "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1";

class PuzzleQueueService {
  PuzzleQueueService(
    this._prefsFuture, {
    required List<String> difficultyOptions,
    this.queueTarget = 10,
    this.queueRefillWhenBelow = 3,
    this.seenCap = 200,
  })  : difficultyOptions = List.unmodifiable(difficultyOptions),
        _queueByDiff = {
          for (final d in difficultyOptions) d: <ChessPuzzle>[],
        },
        _seenIdsByDiff = {
          for (final d in difficultyOptions) d: LinkedHashSet<String>(),
        };

  final Future<SharedPreferences> _prefsFuture;
  final List<String> difficultyOptions;
  final int queueTarget;
  final int queueRefillWhenBelow;
  final int seenCap;

  final Map<String, List<ChessPuzzle>> _queueByDiff;
  final Map<String, LinkedHashSet<String>> _seenIdsByDiff;
  final Set<String> _refillingDiffs = <String>{};
  final Map<String, Future<void>> _queuedDeliveryPersistenceByDiff =
      <String, Future<void>>{};

  String _queueKey(String diff) => "queue.$diff";
  String _seenKey(String diff) => "seen.$diff";
  String _lastPuzzleKey(String diff) => "cache.lastPuzzleJson.$diff";

  Future<void> loadFromPrefs() async {
    final prefs = await _prefsFuture;

    for (final diff in difficultyOptions) {
      final rawQ = prefs.getString(_queueKey(diff));
      if (rawQ != null && rawQ.trim().isNotEmpty) {
        try {
          final arr = jsonDecode(rawQ);
          if (arr is List) {
            final list = <ChessPuzzle>[];
            for (final item in arr) {
              if (item is Map) {
                final p = _puzzleFromMap(
                  Map<String, dynamic>.from(item),
                );
                if (p != null) list.add(p);
              }
            }
            _queueByDiff[diff] = list;
          }
        } catch (_) {}
      }

      final seen = prefs.getStringList(_seenKey(diff)) ?? <String>[];
      final set = LinkedHashSet<String>();
      for (final s in seen) {
        if (s.trim().isNotEmpty) set.add(s.trim());
      }
      _seenIdsByDiff[diff] = set;
    }
  }

  /// Returns a puzzle for [diff]: from the Lichess puzzles already stored on
  /// the device first, then straight from Lichess. Only when Lichess can't
  /// be reached does it use a built-in puzzle, so the user can always unlock
  /// their apps. It never serves the puzzle the user just solved when
  /// another one exists.
  Future<ChessPuzzle?> nextPuzzle(String diff) async {
    final q = _queueByDiff[diff] ??= <ChessPuzzle>[];
    if (q.isNotEmpty) {
      final next = q.removeAt(0);
      _persistQueuedDelivery(diff, next);
      return next;
    }

    final seen = _seenIdsByDiff[diff] ??= LinkedHashSet<String>();
    // Lichess sends a new puzzle on every call, so a used or broken one is
    // just asked for again. The user is waiting, so fail fast.
    for (var tries = 0; tries < 3; tries++) {
      var unreachable = false;
      final fetched = await _withRetry(
        (timeout) => _fetchOnePuzzleFromLichess(diff, timeout: timeout),
        interactive: true,
        onUnreachable: (value) => unreachable = value,
      );
      if (fetched != null && !seen.contains(fetched.id)) {
        await _cacheLastPuzzleForDiff(diff, fetched);
        _markSeen(diff, fetched.id);
        await _persistSeen(diff);
        _maybeKickRefill(diff);
        return fetched;
      }
      if (fetched == null && unreachable) break;
    }
    _maybeKickRefill(diff);
    return offlinePuzzle(diff);
  }

  void _persistQueuedDelivery(String diff, ChessPuzzle puzzle) {
    final previous =
        _queuedDeliveryPersistenceByDiff[diff] ?? Future<void>.value();
    late final Future<void> write;
    write = previous.catchError((_) {}).then((_) async {
      await _persistQueue(diff);
      await _cacheLastPuzzleForDiff(diff, puzzle);
    }).whenComplete(() {
      if (identical(_queuedDeliveryPersistenceByDiff[diff], write)) {
        _queuedDeliveryPersistenceByDiff.remove(diff);
      }
    });

    _queuedDeliveryPersistenceByDiff[diff] = write;
    unawaited(
      write.whenComplete(() => _maybeKickRefill(diff)).catchError((_) {}),
    );
  }

  void _maybeKickRefill(String diff) {
    final q = _queueByDiff[diff] ??= <ChessPuzzle>[];
    if (q.length < queueRefillWhenBelow) {
      unawaited(refillIfNeeded(diff).catchError((_) {}));
    }
  }

  Future<void> refillIfNeeded(String diff) async {
    final q = _queueByDiff[diff] ??= <ChessPuzzle>[];
    if (q.length >= queueTarget) return;
    if (_refillingDiffs.contains(diff)) return;

    _refillingDiffs.add(diff);
    try {
      int attempts = 0;
      var changed = false;
      ChessPuzzle? lastAdded;
      while (q.length < queueTarget && attempts < 20) {
        attempts++;

        final p = await _fetchOneWithRetry(diff);
        if (p == null) break;

        final seen = _seenIdsByDiff[diff] ??= LinkedHashSet<String>();
        if (seen.contains(p.id)) {
          continue;
        }

        q.add(p);
        _markSeen(diff, p.id);
        changed = true;
        lastAdded = p;
      }

      if (changed) {
        await _persistQueue(diff);
        await _persistSeen(diff);
        await _cacheLastPuzzleForDiff(diff, lastAdded!);
      }
    } finally {
      _refillingDiffs.remove(diff);
    }
  }

  // =========================
  // Built-in offline puzzles (bundled with the app, from Lichess's CC0
  // puzzle database), so a puzzle always loads without internet.
  // =========================
  static const _offlineServedKey = "offline.served";

  LinkedHashSet<String>? _offlineServed;
  List<OfflinePuzzleRef>? _offlineRefs;

  /// True when the last Lichess request failed because Lichess couldn't be
  /// reached (no internet, timeout or a server error), not because of a bad
  /// puzzle. Only then should a built-in puzzle be used.
  bool get lichessUnreachable => _lichessUnreachable;
  bool _lichessUnreachable = false;

  /// Rating range of the built-in puzzles used for [diff].
  static (int, int) offlineRatingBand(String diff) => switch (diff) {
    beginnerDifficulty => (0, 849),
    "easiest" => (850, 1049),
    "easier" => (1050, 1349),
    "normal" => (1350, 1649),
    "harder" => (1650, 1949),
    "hardest" => (1950, 9999),
    _ => (1350, 1649),
  };

  List<OfflinePuzzleRef> get _allOfflineRefs =>
      _offlineRefs ??= offlinePuzzleRows
          .map(OfflinePuzzleRef.tryParse)
          .whereType<OfflinePuzzleRef>()
          .toList(growable: false);

  /// A built-in puzzle for [diff], for when Lichess can't be reached.
  ///
  /// Serves ones the user hasn't seen first, easiest first. Once every
  /// built-in puzzle for the level has been used, it repeats the one used
  /// longest ago, never the one just served. For the hidden Beginner level,
  /// [minRating] keeps placement moving up when it can.
  Future<ChessPuzzle?> offlinePuzzle(String diff, {int minRating = 0}) async {
    final prefs = await _prefsFuture;
    if (diff == beginnerDifficulty) await _loadBeginnerState();
    final served = _offlineServed ??= LinkedHashSet<String>.from(
      prefs.getStringList(_offlineServedKey) ?? const <String>[],
    );
    final (low, high) = offlineRatingBand(diff);
    var band = [
      for (final ref in _allOfflineRefs)
        if (ref.rating >= low && ref.rating <= high && ref.rating >= minRating)
          ref,
    ];
    if (band.isEmpty) {
      band = [
        for (final ref in _allOfflineRefs)
          if (ref.rating >= low && ref.rating <= high) ref,
      ];
    }
    if (band.isEmpty) return null;

    final seenOnline = diff == beginnerDifficulty
        ? (_beginnerSeen ?? const <String>{})
        : (_seenIdsByDiff[diff] ?? const <String>{});
    final justServed = served.isEmpty ? null : served.last;
    final ids = {for (final ref in band) ref.id};

    // Unseen ones first, in rating order; then the least recently used.
    final order = <OfflinePuzzleRef>[
      for (final ref in band)
        if (!served.contains(ref.id) && !seenOnline.contains(ref.id)) ref,
      for (final ref in band)
        if (!served.contains(ref.id) && seenOnline.contains(ref.id)) ref,
      for (final id in served)
        if (ids.contains(id) && id != justServed)
          band.firstWhere((ref) => ref.id == id),
    ];
    if (order.isEmpty) {
      // Only the puzzle just served is left for this level.
      order.addAll(band);
    }

    for (final ref in order) {
      final puzzle = ref.toPuzzle();
      if (puzzle == null) continue;
      served
        ..remove(ref.id)
        ..add(ref.id);
      await prefs.setStringList(_offlineServedKey, served.toList());
      if (diff != beginnerDifficulty && _seenIdsByDiff.containsKey(diff)) {
        _markSeen(diff, puzzle.id);
        await _persistSeen(diff);
      }
      await _cacheLastPuzzleForDiff(diff, puzzle);
      return puzzle;
    }
    return null;
  }

  // =========================
  // Hidden Beginner level (stored list of Lichess puzzle IDs below ~900)
  // =========================
  static const beginnerDifficulty = "beginner";
  static const _beginnerSeenKey = "seen.beginner";
  static const _beginnerCacheKey = "cache.beginnerPuzzles.v1";
  static const beginnerPrefetchCount = 3;

  LinkedHashSet<String>? _beginnerSeen;
  Map<String, ChessPuzzle>? _beginnerCache;
  bool _beginnerPrefetching = false;

  Future<void> _loadBeginnerState() async {
    if (_beginnerSeen != null && _beginnerCache != null) return;
    final prefs = await _prefsFuture;
    _beginnerSeen = LinkedHashSet<String>.from(
      prefs.getStringList(_beginnerSeenKey) ?? const <String>[],
    );
    final cache = <String, ChessPuzzle>{};
    final raw = prefs.getString(_beginnerCacheKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map) {
              final p = _puzzleFromMap(Map<String, dynamic>.from(item));
              if (p != null) cache[p.id] = p;
            }
          }
        }
      } catch (_) {}
    }
    _beginnerCache = cache;
  }

  Future<void> _persistBeginnerState() async {
    final prefs = await _prefsFuture;
    await prefs.setStringList(_beginnerSeenKey, _beginnerSeen!.toList());
    await prefs.setString(
      _beginnerCacheKey,
      jsonEncode(_beginnerCache!.values.map(_puzzleToMap).toList()),
    );
  }

  /// Unused Beginner puzzles rated at least [minRating], easiest first.
  List<BeginnerPuzzleRef> _beginnerCandidates(int minRating) => [
        for (final ref in beginnerPuzzlePool)
          if (ref.rating >= minRating && !_beginnerSeen!.contains(ref.id)) ref,
      ];

  /// Returns the easiest unused Beginner puzzle rated at least [minRating].
  ///
  /// Puzzles already fetched are kept on the device, so a few stay playable
  /// offline. Returns null when every Beginner puzzle at or above
  /// [minRating] has been used, or none can be loaded; the caller then moves
  /// on to Lichess's easiest level. When the whole list has been used, it
  /// starts over so a Beginner player never runs out.
  Future<ChessPuzzle?> nextBeginnerPuzzle({int minRating = 0}) async {
    for (var tries = 0; tries < 3; tries++) {
      final result = await _nextBeginnerPuzzleOnce(minRating);
      if (result != _missingOnLichess) return result;
    }
    return null;
  }

  static const _missingOnLichess = ChessPuzzle(
    id: "",
    rating: 0,
    type: "",
    fen: "",
    solutionUci: [],
  );

  Future<ChessPuzzle?> _nextBeginnerPuzzleOnce(int minRating) async {
    await _loadBeginnerState();
    var candidates = _beginnerCandidates(minRating);
    if (candidates.isEmpty &&
        beginnerPuzzlePool.every((ref) => _beginnerSeen!.contains(ref.id))) {
      _beginnerSeen!.clear();
      candidates = _beginnerCandidates(minRating);
    }
    if (candidates.isEmpty) return null;

    ChessPuzzle? picked;
    // Try the next puzzle from the network if it isn't stored yet.
    final first = candidates.first;
    picked = _beginnerCache![first.id];
    picked ??= await _withRetry(
      (timeout) => _fetchPuzzleByIdFromLichess(first.id, timeout: timeout),
      interactive: true,
    );
    if (picked == null && _lastHttpStatus == 404) {
      // Lichess removed this one: skip it for good and try the next.
      _beginnerSeen!.add(first.id);
      await _persistBeginnerState();
      return _missingOnLichess;
    }
    // Offline: fall back to the easiest stored one that fits.
    if (picked == null) {
      for (final ref in candidates.skip(1)) {
        final cached = _beginnerCache![ref.id];
        if (cached != null) {
          picked = cached;
          break;
        }
      }
    }
    if (picked == null) return null;

    final rating = _poolRating(picked.id) ?? picked.rating;
    final served = ChessPuzzle(
      id: picked.id,
      rating: rating,
      type: picked.type,
      fen: picked.fen,
      solutionUci: picked.solutionUci,
    );
    _beginnerSeen!.add(served.id);
    _beginnerCache!.remove(served.id);
    await _persistBeginnerState();
    await _cacheLastPuzzleForDiff(beginnerDifficulty, served);
    unawaited(prefetchBeginner(minRating: minRating).catchError((_) {}));
    return served;
  }

  /// How many Beginner puzzles rated at least [minRating] are still unused.
  Future<int> beginnerPuzzlesLeft({int minRating = 0}) async {
    await _loadBeginnerState();
    return _beginnerCandidates(minRating).length;
  }

  int? _poolRating(String id) {
    for (final ref in beginnerPuzzlePool) {
      if (ref.id == id) return ref.rating;
    }
    return null;
  }

  /// Stores the next few Beginner puzzles so they work offline.
  Future<void> prefetchBeginner({int minRating = 0}) async {
    if (_beginnerPrefetching) return;
    _beginnerPrefetching = true;
    try {
      await _loadBeginnerState();
      var changed = false;
      for (final ref
          in _beginnerCandidates(minRating).take(beginnerPrefetchCount)) {
        if (_beginnerCache!.containsKey(ref.id)) continue;
        final p = await _withRetry(
          (timeout) => _fetchPuzzleByIdFromLichess(ref.id, timeout: timeout),
        );
        if (p == null) break;
        _beginnerCache![p.id] = p;
        changed = true;
      }
      if (changed) await _persistBeginnerState();
    } finally {
      _beginnerPrefetching = false;
    }
  }

  Map<String, dynamic> _puzzleToMap(ChessPuzzle p) => {
        "id": p.id,
        "rating": p.rating,
        "type": p.type,
        "fen": p.fen,
        "solutionUci": p.solutionUci,
      };

  ChessPuzzle? _puzzleFromMap(Map<String, dynamic> m) {
    try {
      final id = (m["id"] ?? "unknown").toString();
      final rating = (m["rating"] is int)
          ? (m["rating"] as int)
          : int.tryParse((m["rating"] ?? "0").toString()) ?? 0;
      final type = (m["type"] ?? "Tactics").toString();
      final fen = (m["fen"] ?? startingFen).toString();

      final solRaw = m["solutionUci"];
      final solution = (solRaw is List)
          ? solRaw.map((e) => e.toString()).toList()
          : <String>[];

      if (!_validSolution(fen, solution)) return null;

      return ChessPuzzle(
        id: id,
        rating: rating,
        type: type,
        fen: fen,
        solutionUci: solution,
      );
    } catch (_) {
      return null;
    }
  }

  bool _validSolution(String fen, List<String> solution) {
    if (solution.isEmpty) return false;
    final game = ch.Chess();
    try {
      if (!game.load(fen)) return false;
      return solution.every((move) => _applyUci(game, move));
    } catch (_) {
      return false;
    }
  }

  Future<void> _persistQueue(String diff) async {
    final prefs = await _prefsFuture;
    final q = _queueByDiff[diff] ?? <ChessPuzzle>[];
    final arr = q.map(_puzzleToMap).toList();
    await prefs.setString(_queueKey(diff), jsonEncode(arr));
  }

  Future<void> _persistSeen(String diff) async {
    final prefs = await _prefsFuture;
    final set = _seenIdsByDiff[diff] ?? LinkedHashSet<String>();
    await prefs.setStringList(_seenKey(diff), set.toList());
  }

  Future<void> _cacheLastPuzzleForDiff(String diff, ChessPuzzle puzzle) async {
    final prefs = await _prefsFuture;
    await prefs.setString(
        _lastPuzzleKey(diff), jsonEncode(_puzzleToMap(puzzle)));
  }

  void _markSeen(String diff, String id) {
    final set = _seenIdsByDiff[diff] ??= LinkedHashSet<String>();
    if (set.contains(id)) return;
    set.add(id);
    while (set.length > seenCap) {
      set.remove(set.first);
    }
  }

  bool _shouldRetryStatus(int code) =>
      code == 429 || code == 500 || code == 502 || code == 503 || code == 504;

  Duration _retryDelay(int attempt, int? statusCode) {
    if (statusCode == 429) return const Duration(seconds: 60);
    const steps = [1, 2, 4, 8];
    final s = steps[attempt.clamp(0, steps.length - 1)];
    final jitterMs = Random().nextInt(250);
    return Duration(seconds: s, milliseconds: jitterMs);
  }

  /// Timeout for a puzzle the user is waiting for right now.
  static const interactiveTimeout = Duration(seconds: 8);
  static const backgroundTimeout = Duration(seconds: 15);

  Future<ChessPuzzle?> _fetchOnePuzzleFromLichess(
    String diff, {
    Duration timeout = backgroundTimeout,
  }) {
    final uri = Uri.parse("https://lichess.org/api/puzzle/next")
        .replace(queryParameters: {"difficulty": diff});
    return _fetchLichessPuzzle(uri, timeout: timeout);
  }

  Future<ChessPuzzle?> _fetchPuzzleByIdFromLichess(
    String id, {
    Duration timeout = backgroundTimeout,
  }) {
    final uri = Uri.parse("https://lichess.org/api/puzzle/")
        .resolve(Uri.encodeComponent(id));
    return _fetchLichessPuzzle(uri, timeout: timeout);
  }

  Future<ChessPuzzle?> _fetchLichessPuzzle(
    Uri uri, {
    required Duration timeout,
  }) async {
    final res = await http.get(
      uri,
      headers: const {
        "Accept": "application/json",
        "User-Agent": "ChessUnlock/1.0",
      },
    ).timeout(timeout);

    if (res.statusCode != 200) {
      throw HttpException("HTTP ${res.statusCode}", uri: uri);
    }

    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final puzzle = data["puzzle"] as Map<String, dynamic>;
    final game = data["game"] as Map<String, dynamic>;

    final id = (puzzle["id"] ?? "unknown").toString();
    final rating = (puzzle["rating"] is int) ? puzzle["rating"] as int : 0;

    final themes = (puzzle["themes"] is List)
        ? (puzzle["themes"] as List).map((e) => e.toString()).toList()
        : <String>[];
    final type = themes.isNotEmpty ? themes.first : "Tactics";

    final solution =
        (puzzle["solution"] as List).map((e) => e.toString()).toList();
    final initialPly =
        (puzzle["initialPly"] is int) ? puzzle["initialPly"] as int : 0;

    final pgnMoves = (game["pgn"] ?? "").toString().trim();
    if (pgnMoves.isEmpty || solution.isEmpty) {
      throw Exception("Bad payload");
    }

    final fenPlusOne = _fenFromPgnAtPly(pgnMoves, initialPly + 1);
    final fenExact = _fenFromPgnAtPly(pgnMoves, initialPly);
    final startFen =
        _isUciLegalFromFen(fenPlusOne, solution.first) ? fenPlusOne : fenExact;

    if (!_validSolution(startFen, solution)) {
      throw const FormatException("Invalid puzzle solution");
    }

    return ChessPuzzle(
      id: id,
      rating: rating,
      type: titleCase(type),
      fen: startFen,
      solutionUci: solution,
    );
  }

  Future<ChessPuzzle?> _fetchOneWithRetry(
    String diff, {
    bool interactive = false,
  }) =>
      _withRetry(
        (timeout) => _fetchOnePuzzleFromLichess(diff, timeout: timeout),
        interactive: interactive,
      );

  int? _lastHttpStatus;

  Future<ChessPuzzle?> _withRetry(
    Future<ChessPuzzle?> Function(Duration timeout) fetch, {
    bool interactive = false,
    void Function(bool unreachable)? onUnreachable,
  }) async {
    _lastHttpStatus = null;
    _lichessUnreachable = false;
    var networkFailure = false;
    // Interactive: one retry at most, short timeout, no 60 s rate-limit wait,
    // so the user sees an error with Retry within about 20 seconds.
    final maxAttempts = interactive ? 2 : 4;
    final lastAttempt = maxAttempts - 1;
    final timeout = interactive ? interactiveTimeout : backgroundTimeout;
    for (int attempt = 0; attempt < maxAttempts; attempt++) {
      try {
        final result = await fetch(timeout);
        onUnreachable?.call(false);
        return result;
      } on HttpException catch (e) {
        final msg = e.message;
        final m = RegExp(r"HTTP\s+(\d+)").firstMatch(msg);
        final code = m != null ? int.tryParse(m.group(1) ?? "") : null;
        _lastHttpStatus = code;

        // Any refusal from Lichess counts as not reachable, except a single
        // puzzle that no longer exists.
        networkFailure = code != 404;
        if (interactive && code == 429) break;
        if (code != null && _shouldRetryStatus(code) && attempt < lastAttempt) {
          await Future.delayed(_retryDelay(attempt, code));
          continue;
        }
        break;
      } on TimeoutException {
        networkFailure = true;
        if (attempt < lastAttempt) {
          await Future.delayed(_retryDelay(attempt, null));
          continue;
        }
        break;
      } on SocketException {
        // No connection fails at once; the user shouldn't wait for a retry.
        networkFailure = true;
        if (!interactive && attempt < lastAttempt) {
          await Future.delayed(_retryDelay(attempt, null));
          continue;
        }
        break;
      } on http.ClientException {
        // http's wrapper for "no internet" and dropped connections.
        networkFailure = true;
        if (!interactive && attempt < lastAttempt) {
          await Future.delayed(_retryDelay(attempt, null));
          continue;
        }
        break;
      } on FormatException {
        // Bad data won't fix itself on a retry.
        networkFailure = false;
        break;
      } on TypeError {
        networkFailure = false;
        break;
      } catch (_) {
        // A puzzle the app couldn't read. Lichess itself was reached.
        networkFailure = false;
        break;
      }
    }
    _lichessUnreachable = networkFailure;
    onUnreachable?.call(networkFailure);
    return null;
  }

  String _fenFromPgnAtPly(String sanList, int plyCount) {
    final tokens = _extractSanTokens(sanList);
    final game = ch.Chess();

    final limit = plyCount.clamp(0, tokens.length);
    for (int i = 0; i < limit; i++) {
      if (!_safeMoveSan(game, tokens[i])) {
        throw Exception("Bad SAN at ply ${i + 1}");
      }
    }
    return game.fen;
  }

  bool _safeMoveSan(ch.Chess game, String san) {
    try {
      final dynamic result = game.move(san);
      return result == true;
    } catch (_) {
      return false;
    }
  }

  List<String> _extractSanTokens(String text) {
    final raw = text
        .replaceAll(RegExp(r"\{[^}]*\}"), " ")
        .replaceAll(RegExp(r"\([^)]*\)"), " ")
        .replaceAll(RegExp(r"\$\d+"), " ")
        .replaceAll(RegExp(r"1-0|0-1|1/2-1/2|\*"), " ")
        .split(RegExp(r"\s+"))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    final out = <String>[];
    for (final t in raw) {
      if (RegExp(r"^\d+\.{1,3}$").hasMatch(t)) continue;
      out.add(t);
    }
    return out;
  }

  bool _isUciLegalFromFen(String fen, String uci) {
    try {
      final game = ch.Chess.fromFEN(fen);
      return _applyUci(game, uci);
    } catch (_) {
      return false;
    }
  }

  bool _applyUci(ch.Chess game, String uci) {
    if (uci.length < 4) return false;
    final from = uci.substring(0, 2);
    final to = uci.substring(2, 4);
    final promo = (uci.length >= 5) ? uci[4].toLowerCase() : null;

    try {
      final dynamic result = game.move({
        'from': from,
        'to': to,
        if (promo != null) 'promotion': promo,
      });
      return result == true;
    } catch (_) {
      return false;
    }
  }
}

/// One built-in puzzle, kept as its raw row until it is needed.
class OfflinePuzzleRef {
  const OfflinePuzzleRef(this.id, this.rating, this._row);

  final String id;
  final int rating;
  final String _row;

  static OfflinePuzzleRef? tryParse(String row) {
    final parts = row.split("|");
    if (parts.length != 5) return null;
    final rating = int.tryParse(parts[3]);
    if (rating == null || parts[0].isEmpty) return null;
    return OfflinePuzzleRef(parts[0], rating, row);
  }

  /// The puzzle as the app plays it: the opponent's first move is applied,
  /// so the position has the user to move and the solution starts with the
  /// user's move. Returns null if any move is illegal.
  ChessPuzzle? toPuzzle() {
    final parts = _row.split("|");
    final moves = parts[2].split(" ").where((m) => m.isNotEmpty).toList();
    if (moves.length < 2) return null;
    try {
      final game = ch.Chess();
      if (!game.load(parts[1])) return null;
      if (!_applyUciMove(game, moves.first)) return null;
      final fen = game.fen;
      final solution = moves.sublist(1);
      for (final move in solution) {
        if (!_applyUciMove(game, move)) return null;
      }
      return ChessPuzzle(
        id: id,
        rating: rating,
        type: titleCase(parts[4]),
        fen: fen,
        solutionUci: solution,
      );
    } catch (_) {
      return null;
    }
  }

  static bool _applyUciMove(ch.Chess game, String uci) {
    if (uci.length < 4) return false;
    final promo = uci.length >= 5 ? uci[4].toLowerCase() : null;
    try {
      final dynamic result = game.move({
        'from': uci.substring(0, 2),
        'to': uci.substring(2, 4),
        if (promo != null) 'promotion': promo,
      });
      return result == true;
    } catch (_) {
      return false;
    }
  }
}
