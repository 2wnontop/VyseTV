import 'tmdb.dart';

/// A resolved film franchise: display name and every installment in release order.
class Franchise {
  const Franchise({required this.name, required this.items});

  final String name;
  final List<Media> items;
}

class FranchiseCollectionData {
  const FranchiseCollectionData({required this.id, required this.name, required this.parts});

  final int id;
  final String name;
  final List<Media> parts;
}

/// Pluggable data source for [FranchiseResolver] (defaults to live [Tmdb] endpoints).
class FranchiseSource {
  const FranchiseSource({
    required this.fetchCollection,
    required this.searchCollections,
    required this.searchMovies,
    required this.lookupMovieCollection,
  });

  final Future<FranchiseCollectionData?> Function(int id) fetchCollection;
  final Future<List<MediaCollection>> Function(String query) searchCollections;
  final Future<List<Media>> Function(String query) searchMovies;
  final Future<MediaCollection?> Function(int movieId) lookupMovieCollection;

  static final live = FranchiseSource(
    fetchCollection: _fetchCollection,
    searchCollections: _searchCollections,
    searchMovies: _searchMovies,
    lookupMovieCollection: _lookupMovieCollection,
  );

  static Future<FranchiseCollectionData?> _fetchCollection(int id) async {
    try {
      final json = await Tmdb.get('/collection/$id');
      final parts = ((json['parts'] as List?) ?? const [])
          .cast<Map<String, dynamic>>()
          .map((p) => Media.fromJson(p, tv: false))
          .toList();
      return FranchiseCollectionData(
        id: (json['id'] as int?) ?? id,
        name: (json['name'] as String?) ?? '',
        parts: parts,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<List<MediaCollection>> _searchCollections(String query) async {
    try {
      final json = await Tmdb.get('/search/collection', {'query': query, 'include_adult': 'false'});
      return ((json['results'] as List?) ?? const [])
          .cast<Map<String, dynamic>>()
          .where((c) => c['id'] is int && (c['name'] as String?)?.isNotEmpty == true)
          .map(MediaCollection.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<List<Media>> _searchMovies(String query) async {
    try {
      return await Tmdb.search(query, tv: false);
    } catch (_) {
      return const [];
    }
  }

  static Future<MediaCollection?> _lookupMovieCollection(int movieId) async {
    try {
      final json = await Tmdb.get('/movie/$movieId');
      final col = json['belongs_to_collection'];
      if (col is Map && col['id'] is int) {
        return MediaCollection.fromJson(col.cast<String, dynamic>());
      }
      return null;
    } catch (_) {
      return null;
    }
  }
}

/// Resolves a movie's full franchise (core collection, related/reboot collections, standalone
/// reboots, and crossovers) sorted in release order.
class FranchiseResolver {
  static const _documentaryGenreId = 99;
  static const _tvMovieGenreId = 10770;

  static final _trailingQualifiers = RegExp(
    r'\s*(?:\([^)]*\)\s*)*'
    r'(?:collection|film\s+series|movie\s+series|series|anthology|trilogy|quadrilogy|saga|movies|films)\s*$',
    caseSensitive: false,
  );
  static final _trailingParens = RegExp(r'\s*\([^)]*\)\s*$');
  static final _leadingArticle = RegExp(r'^(?:the|a|an)\s+', caseSensitive: false);
  static final _vsPattern = RegExp(r'\b(?:vs\.?|versus)\b', caseSensitive: false);

  static const _genericWords = <String>{
    'about', 'after', 'again', 'alive', 'among', 'another', 'attack', 'awakening', 'awakens',
    'back', 'battle', 'before', 'begin', 'beginning', 'begins', 'beyond', 'black', 'blood',
    'born', 'break', 'burn', 'chapter', 'child', 'children', 'chronicle', 'chronicles', 'city',
    'club', 'collection', 'comes', 'coming', 'curse', 'dark', 'darkness', 'dawn', 'days',
    'dead', 'death', 'deep', 'demon', 'destiny', 'devil', 'doom', 'down', 'dream', 'dreams',
    'earth', 'edition', 'endgame', 'ends', 'episode', 'escape', 'eternal', 'evil', 'fall',
    'fallen', 'falls', 'family', 'fast', 'fate', 'fear', 'fifth', 'fight', 'film', 'films',
    'final', 'fire', 'first', 'force', 'forever', 'fourth', 'free', 'friday', 'from', 'furious',
    'fury', 'future', 'game', 'games', 'genesis', 'genisys', 'ghost', 'girl', 'goes', 'gold',
    'good', 'great', 'hard', 'hell', 'here', 'high', 'home', 'homecoming', 'horror', 'hour',
    'house', 'hunt', 'infinity', 'into', 'iron', 'island', 'judgment', 'kill', 'killer', 'kills',
    'king', 'kingdom', 'lake', 'last', 'legacy', 'legend', 'life', 'light', 'little', 'live',
    'lives', 'long', 'lost', 'love', 'magic', 'make', 'making', 'manhattan', 'mask', 'master',
    'mission', 'monster', 'moon', 'more', 'movie', 'movies', 'murder', 'mystery', 'never',
    'next', 'night', 'nightmare', 'nights', 'only', 'open', 'origin', 'original', 'origins',
    'other', 'over', 'panic', 'part', 'past', 'planet', 'play', 'power', 'presents', 'queen',
    'rage', 'real', 'reborn', 'redemption', 'reload', 'reloaded', 'remake', 'reboot',
    'resurrection', 'return', 'returns', 'revenge', 'revolutions', 'rise', 'rises', 'rising',
    'road', 'rock', 'room', 'rush', 'saga', 'salvation', 'second', 'secret', 'secrets', 'seed',
    'series', 'seventh', 'shadow', 'shadows', 'silver', 'sixth', 'space', 'special', 'speed',
    'star', 'steel', 'stone', 'story', 'street', 'strike', 'strikes', 'super', 'takes', 'terror',
    'that', 'their', 'there', 'these', 'they', 'third', 'this', 'time', 'tomorrow', 'trilogy',
    'true', 'under', 'ultra', 'until', 'vengeance', 'versus', 'volume', 'wars', 'water',
    'what', 'when', 'where', 'which', 'while', 'white', 'wild', 'will', 'wind', 'with', 'woman',
    'women', 'wonder', 'world', 'year', 'years', 'zero',
  };

  /// Strips TMDB collection suffixes ("Collection", "(Rob Zombie)", etc.) for display.
  static String cleanFranchiseName(String raw) {
    var s = raw.trim();
    while (true) {
      final next = s.replaceFirst(_trailingQualifiers, '').trim();
      if (next == s || next.isEmpty) break;
      s = next;
    }
    while (true) {
      final next = s.replaceFirst(_trailingParens, '').trim();
      if (next == s || next.isEmpty) break;
      s = next;
    }
    return s.isEmpty ? raw.trim() : s;
  }

  /// Canonical key used for exact and whole-word franchise title matching.
  static String normalizeKey(String raw) {
    var s = cleanFranchiseName(raw).toLowerCase();
    s = s.replaceAll('&', ' and ');
    s = s.replaceAll(RegExp(r"['’]s\b"), '');
    s = s.replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
    s = s.replaceFirst(_leadingArticle, '').trim();
    return s;
  }

  /// Splits `"Freddy vs. Jason"` or `"Aliens vs Predator: Requiem"` into `['freddy', 'jason']`.
  static List<String> extractVsSides(String title) {
    final m = _vsPattern.firstMatch(title);
    if (m == null) return const [];
    final left = normalizeKey(title.substring(0, m.start));
    var rightRaw = title.substring(m.end);
    final colon = rightRaw.indexOf(':');
    if (colon != -1) rightRaw = rightRaw.substring(0, colon);
    final right = normalizeKey(rightRaw);
    if (left.isEmpty || right.isEmpty) return const [];
    return [left, right];
  }

  static bool _matchesSide(String side, String candidate) {
    if (side == candidate) return true;
    if (side.length >= 4 && candidate.length >= 4) {
      if (side == '${candidate}s' || candidate == '${side}s') return true;
    }
    return false;
  }

  static bool _containsWholePhrase(String text, String phrase) {
    if (phrase.isEmpty) return false;
    final escaped = RegExp.escape(phrase);
    return RegExp('(?:^| )$escaped(?: |\$)').hasMatch(text);
  }

  /// Finds distinctive character/sub-brand words appearing in 2+ collection parts outside [baseKey]
  /// (e.g. `"jason"` across Friday the 13th parts, `"freddy"` across Nightmare on Elm Street).
  static List<String> extractRecurringTokens(List<Media> parts, String baseKey) {
    final baseWords = baseKey.split(' ').where((w) => w.isNotEmpty).toSet();
    final counts = <String, int>{};
    for (final p in parts) {
      final words = normalizeKey(p.title).split(' ').toSet();
      for (final w in words) {
        if (w.length < 4 || baseWords.contains(w) || _genericWords.contains(w)) continue;
        if (RegExp(r'^\d+$').hasMatch(w)) continue;
        counts[w] = (counts[w] ?? 0) + 1;
      }
    }
    final ranked = [
      for (final e in counts.entries)
        if (e.value >= 2) e,
    ]..sort((a, b) {
        final cmp = b.value.compareTo(a.value);
        return cmp != 0 ? cmp : a.key.compareTo(b.key);
      });
    return [for (final e in ranked.take(2)) e.key];
  }

  static Set<int> _coreGenres(Iterable<Media> items) => {
        for (final m in items)
          for (final g in m.genreIds)
            if (g != _documentaryGenreId && g != _tvMovieGenreId) g,
      };

  static bool _sharesCoreGenre(Iterable<int> genres, Set<int> core) {
    if (core.isEmpty) return true;
    final clean = [for (final g in genres) if (g != _documentaryGenreId && g != _tvMovieGenreId) g];
    if (clean.isEmpty) return true;
    return clean.any(core.contains);
  }

  static bool _isRelatedCollection(MediaCollection candidate, String baseKey) {
    final candKey = normalizeKey(candidate.name);
    if (candKey.isEmpty || baseKey.isEmpty) return false;
    if (candKey == baseKey) return true;
    final sides = extractVsSides(candidate.name);
    if (sides.any((s) => _matchesSide(s, baseKey))) return true;
    if (baseKey.length >= 5 || baseKey.contains(' ')) {
      return _containsWholePhrase(candKey, baseKey);
    }
    return false;
  }

  static bool _passesVoteThreshold(Media m, int minVotes) {
    if (m.voteCount >= minVotes) return true;
    final y = int.tryParse(m.year ?? '');
    return y != null && y >= DateTime.now().year;
  }

  static bool _isStandaloneInstallment(Media candidate, String baseKey, Set<int> coreGenres) {
    if (candidate.posterPath == null) return false;
    if (candidate.genreIds.contains(_documentaryGenreId)) return false;
    if (!_passesVoteThreshold(candidate, 25)) return false;
    if (!_sharesCoreGenre(candidate.genreIds, coreGenres)) return false;
    final candKey = normalizeKey(candidate.title);
    if (candKey == baseKey) return true;
    if ((baseKey.length >= 5 || baseKey.contains(' ')) && candKey.startsWith('$baseKey ')) {
      return true;
    }
    return false;
  }

  static bool _isCrossoverInstallment(
    Media candidate, {
    required String baseKey,
    required Set<String> recurringTokens,
    required Set<String> keywordHeads,
    required Set<int> coreGenres,
  }) {
    if (candidate.posterPath == null) return false;
    if (candidate.genreIds.contains(_documentaryGenreId)) return false;
    if (!_passesVoteThreshold(candidate, 50)) return false;
    if (!_sharesCoreGenre(candidate.genreIds, coreGenres)) return false;
    final sides = extractVsSides(candidate.title);
    if (sides.length < 2) return false;
    for (final side in sides) {
      if (_matchesSide(side, baseKey)) return true;
      if (recurringTokens.any((t) => _matchesSide(side, t))) return true;
      if (side.length >= 5 && keywordHeads.any((k) => _matchesSide(side, k))) return true;
    }
    return false;
  }

  static List<Media> sortReleaseOrder(Iterable<Media> items) {
    final list = items.toList();
    list.sort((a, b) {
      final ad = a.date.trim();
      final bd = b.date.trim();
      if (ad.isEmpty != bd.isEmpty) return ad.isEmpty ? 1 : -1;
      if (ad.isNotEmpty) {
        final cmp = ad.compareTo(bd);
        if (cmp != 0) return cmp;
      }
      final titleCmp = a.title.toLowerCase().compareTo(b.title.toLowerCase());
      return titleCmp != 0 ? titleCmp : a.id.compareTo(b.id);
    });
    return list;
  }

  static void _mergeItem(Map<int, Media> map, Media item) {
    final existing = map[item.id];
    if (existing == null) {
      map[item.id] = item;
      return;
    }
    // Prefer the entry with more complete metadata (date, poster, votes).
    final existingScore = (existing.date.isNotEmpty ? 4 : 0) +
        (existing.posterPath != null ? 2 : 0) +
        (existing.voteCount > 0 ? 1 : 0);
    final nextScore =
        (item.date.isNotEmpty ? 4 : 0) + (item.posterPath != null ? 2 : 0) + (item.voteCount > 0 ? 1 : 0);
    if (nextScore > existingScore) map[item.id] = item;
  }

  static Future<Franchise?> resolve(MediaDetails details, {FranchiseSource? source}) async {
    if (details.media.isTv || details.media.anime || details.media.isAddon || details.parts.isNotEmpty) {
      return null;
    }
    final api = source ?? FranchiseSource.live;
    final media = details.media;
    final byId = <int, Media>{};
    final loadedCollectionIds = <int>{};
    final movieCoreGenres = _coreGenres([media]);

    FranchiseCollectionData? primary;
    final directCol = details.collection;
    if (directCol != null) {
      primary = await api.fetchCollection(directCol.id);
      if (primary != null) loadedCollectionIds.add(primary.id);
    }

    // Standalone reboot (e.g. Friday the 13th 2009) with belongs_to_collection == null.
    if (primary == null) {
      final titleKey = normalizeKey(media.title);
      if (titleKey.isNotEmpty) {
        final foundCols = await api.searchCollections(cleanFranchiseName(media.title));
        for (final col in foundCols) {
          final colKey = normalizeKey(col.name);
          final exact = colKey == titleKey;
          final prefix = (colKey.length >= 5 || colKey.contains(' ')) && titleKey.startsWith('$colKey ');
          if (!exact && !prefix) continue;
          final fetched = await api.fetchCollection(col.id);
          if (fetched == null || fetched.parts.isEmpty) continue;
          if (!_sharesCoreGenre(media.genreIds, _coreGenres(fetched.parts))) continue;
          primary = fetched;
          loadedCollectionIds.add(fetched.id);
          break;
        }
      }
    }

    // Standalone crossover (e.g. Freddy vs. Jason) with belongs_to_collection == null.
    if (primary == null) {
      final vsSides = extractVsSides(media.title);
      if (vsSides.length >= 2) {
        final connected = <FranchiseCollectionData>[];
        final seenRecCols = <int>{};
        final recCandidates = [
          for (final r in details.recommendations)
            if (!r.isTv && !r.genreIds.contains(_documentaryGenreId) && _sharesCoreGenre(r.genreIds, movieCoreGenres))
              r,
        ].take(5);
        final lookups = await Future.wait([for (final r in recCandidates) api.lookupMovieCollection(r.id)]);
        final toFetch = <int>[];
        for (final col in lookups.nonNulls) {
          if (seenRecCols.add(col.id)) toFetch.add(col.id);
        }
        final fetchedCols = await Future.wait([for (final id in toFetch.take(4)) api.fetchCollection(id)]);
        for (final col in fetchedCols.nonNulls) {
          final colKey = normalizeKey(col.name);
          final tokens = extractRecurringTokens(col.parts, colKey);
          final matches = vsSides.any((side) =>
              _matchesSide(side, colKey) ||
              tokens.any((t) => _matchesSide(side, t)) ||
              col.parts.any((p) => _containsWholePhrase(normalizeKey(p.title), side)));
          if (matches) {
            connected.add(col);
            loadedCollectionIds.add(col.id);
          }
        }
        if (connected.isNotEmpty) {
          for (final col in connected) {
            for (final p in col.parts) {
              _mergeItem(byId, p);
            }
          }
          _mergeItem(byId, media);
          final sorted = sortReleaseOrder(byId.values);
          if (sorted.length < 2) return null;
          final displayName = connected.length == 1
              ? cleanFranchiseName(connected.first.name)
              : connected.map((c) => cleanFranchiseName(c.name)).take(2).join(' & ');
          return Franchise(name: displayName, items: sorted);
        }
      }
      return null;
    }

    for (final p in primary.parts) {
      _mergeItem(byId, p);
    }
    _mergeItem(byId, media);

    final displayName = cleanFranchiseName(primary.name.isNotEmpty ? primary.name : (directCol?.name ?? media.title));
    final baseKey = normalizeKey(displayName);
    final coreGenres = _coreGenres(byId.values);
    final recurringTokens = extractRecurringTokens(primary.parts, baseKey);
    final keywordHeads = <String>{
      for (final kw in details.keywords)
        if (kw.name.trim().contains(' '))
          normalizeKey(kw.name).split(' ').first
    }..removeWhere((w) => w.length < 5 || _genericWords.contains(w));

    // Fetch related collections, standalone reboots, and crossover candidates in parallel.
    final crossoverQueries = <String>[
      for (final token in recurringTokens) '$token vs',
      if (recurringTokens.isEmpty && baseKey.length >= 5 && !baseKey.contains(' ')) '$baseKey vs',
    ];

    final relatedCollectionsFuture =
        baseKey.isNotEmpty ? api.searchCollections(displayName) : Future.value(const <MediaCollection>[]);
    final movieSearchFuture =
        baseKey.isNotEmpty ? api.searchMovies(displayName) : Future.value(const <Media>[]);
    final crossoverSearchFuture = crossoverQueries.isEmpty
        ? Future.value(const <List<Media>>[])
        : Future.wait([for (final q in crossoverQueries.take(2)) api.searchMovies(q)]);

    final relatedCollections = await relatedCollectionsFuture;
    final movieSearchResults = await movieSearchFuture;
    final crossoverSearchLists = await crossoverSearchFuture;

    // Fetch up to 4 related / reboot / crossover collections (e.g. Halloween Rob Zombie, AVP).
    final extraCollectionIds = <int>[
      for (final col in relatedCollections)
        if (!loadedCollectionIds.contains(col.id) && _isRelatedCollection(col, baseKey)) col.id,
    ].take(4);
    if (extraCollectionIds.isNotEmpty) {
      final extraCollections = await Future.wait([for (final id in extraCollectionIds) api.fetchCollection(id)]);
      for (final col in extraCollections.nonNulls) {
        if (col.parts.isEmpty) continue;
        if (!_sharesCoreGenre(_coreGenres(col.parts), coreGenres)) continue;
        for (final p in col.parts) {
          if (!p.genreIds.contains(_documentaryGenreId)) _mergeItem(byId, p);
        }
      }
    }

    // Merge standalone reboots & missing installments (e.g. Friday the 13th 2009, Evil Dead Rise).
    for (final m in movieSearchResults) {
      if (byId.containsKey(m.id)) continue;
      if (_isStandaloneInstallment(m, baseKey, coreGenres)) {
        _mergeItem(byId, m);
      }
    }

    // Merge crossovers from recommendations, similar, and targeted "vs" searches (e.g. Freddy vs. Jason).
    final recurringSet = recurringTokens.toSet();
    final crossoverPool = <Media>[
      ...details.recommendations,
      ...details.similar,
      for (final list in crossoverSearchLists) ...list,
    ];
    for (final m in crossoverPool) {
      if (byId.containsKey(m.id)) continue;
      if (_isCrossoverInstallment(
        m,
        baseKey: baseKey,
        recurringTokens: recurringSet,
        keywordHeads: keywordHeads,
        coreGenres: coreGenres,
      )) {
        _mergeItem(byId, m);
      }
    }

    final sorted = sortReleaseOrder(byId.values);
    if (sorted.length < 2) return null;
    return Franchise(name: displayName, items: sorted);
  }
}
