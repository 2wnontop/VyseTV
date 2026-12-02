import '../anime/anilist.dart';
import 'tmdb.dart';

enum AdvisorySeverity {
  none,
  mild,
  moderate,
  severe;

  String get label => switch (this) {
        AdvisorySeverity.none => 'none',
        AdvisorySeverity.mild => 'mild',
        AdvisorySeverity.moderate => 'moderate',
        AdvisorySeverity.severe => 'severe',
      };
}

enum AdvisoryCategory {
  violence('VIOLENCE'),
  profanity('PROFANITY'),
  nudity('NUDITY'),
  alcoholDrugs('ALCOHOL/DRUGS');

  const AdvisoryCategory(this.label);
  final String label;
}

class ContentWarning {
  const ContentWarning({this.rating, required this.levels});

  final String? rating;
  final Map<AdvisoryCategory, AdvisorySeverity> levels;

  AdvisorySeverity levelOf(AdvisoryCategory category) => levels[category] ?? AdvisorySeverity.none;

  List<({AdvisoryCategory category, AdvisorySeverity severity})> get activeEntries => [
        for (final category in AdvisoryCategory.values)
          if (levelOf(category) != AdvisorySeverity.none) (category: category, severity: levelOf(category)),
      ];

  bool get isEmpty => activeEntries.isEmpty;
}

/// Derives Netflix-style content advisories (Violence, Profanity, Nudity, Alcohol/Drugs) from
/// official TMDB certifications, rating descriptors, keywords, genres, or AniList crowd-voted tags.
class ContentWarningResolver {
  static AdvisorySeverity _max(AdvisorySeverity a, AdvisorySeverity b) => a.index >= b.index ? a : b;
  static AdvisorySeverity _min(AdvisorySeverity a, AdvisorySeverity b) => a.index <= b.index ? a : b;

  /// Age tier from official certifications:
  /// 0 = all ages (G/TV-G/TV-Y), 1 = mild (PG/TV-PG/TV-Y7), 2 = teen (PG-13/TV-14/12A),
  /// 3 = mature (R/TV-MA/15/16/18), 4 = explicit (NC-17/X), null = unknown.
  static int? _ratingTier(String? raw) {
    if (raw == null) return null;
    final c = raw.trim().toUpperCase();
    if (c.isEmpty || c == 'NR' || c == 'NOT RATED' || c == 'UNRATED') return null;
    switch (c) {
      case 'G':
      case 'TV-Y':
      case 'TV-G':
      case 'U':
      case 'AL':
      case '0':
        return 0;
      case 'PG':
      case 'TV-Y7':
      case 'TV-Y7-FV':
      case 'TV-PG':
      case '6':
      case '7':
      case '9':
      case 'APTA':
        return 1;
      case 'PG-13':
      case 'TV-14':
      case '12':
      case '12A':
      case '13':
      case '14':
      case '14A':
      case 'M':
      case 'PG13':
        return 2;
      case 'R':
      case 'TV-MA':
      case '15':
      case '16':
      case '18':
      case '18+':
      case '18A':
      case 'MA':
      case 'MA15+':
      case 'R18+':
      case 'R-15':
      case 'R15+':
        return 3;
      case 'NC-17':
      case 'X':
      case 'XXX':
        return 4;
    }
    if (c.startsWith('TV-MA') || c.startsWith('MA')) return 3;
    if (c.startsWith('TV-14')) return 2;
    if (c.startsWith('TV-PG') || c.startsWith('TV-Y7')) return 1;
    if (c.startsWith('TV-G') || c.startsWith('TV-Y')) return 0;
    return null;
  }

  static AdvisorySeverity _capForTier(int? tier, {required bool explicitDescriptor}) => switch (tier) {
        0 => explicitDescriptor ? AdvisorySeverity.mild : AdvisorySeverity.none,
        1 => explicitDescriptor ? AdvisorySeverity.moderate : AdvisorySeverity.mild,
        2 => AdvisorySeverity.moderate,
        3 || 4 => AdvisorySeverity.severe,
        _ => AdvisorySeverity.severe,
      };

  static const _violenceSevere = [
    'gore', 'splatter', 'torture', 'extreme violence', 'graphic violence', 'bloody violence',
    'brutality', 'massacre', 'slasher', 'beheading', 'dismemberment', 'cannibalism',
    'serial killer', 'bloodbath', 'sadism', 'ultra violence', 'body horror', 'gory', 'decapitation',
  ];
  static const _violenceModerate = [
    'violence', 'murder', 'blood', 'gunfight', 'shootout', 'assassination', 'hitman', 'gangster',
    'cartel', 'mafia', 'war', 'combat', 'terrorism', 'hostage', 'kidnapping', 'revenge', 'zombie',
    'vampire', 'homicide', 'police brutality', 'sword fight', 'martial arts', 'prison', 'crime',
    'battle', 'monster', 'werewolf', 'demon', 'apocalypse', 'dystopia', 'assassin', 'mercenary',
    'vigilante', 'home invasion', 'gang', 'stalker', 'killer', 'fighting',
  ];
  static const _violenceMild = [
    'fight', 'action', 'chase', 'explosion', 'danger', 'peril', 'superhero', 'spy', 'heist',
    'duel', 'weapon', 'gun', 'threat', 'frightening', 'scary', 'suspense',
  ];

  static const _profanitySevere = [
    'pervasive language', 'extreme profanity', 'vulgarity', 'obscene', 'foul language',
    'strong language', 'very strong language', 'explicit language',
  ];
  static const _profanityModerate = [
    'profanity', 'swearing', 'coarse language', 'bad language', 'language', 'crude humor',
    'raunchy', 'dark comedy', 'stand-up comedy', 'gangster', 'cartel', 'mafia', 'prison',
    'hip-hop', 'rap', 'satire', 'crude',
  ];
  static const _profanityMild = [
    'mild language', 'sarcasm', 'slang', 'banter', 'college', 'high school', 'workplace',
  ];

  static const _nuditySevere = [
    'full frontal nudity', 'explicit sex', 'graphic nudity', 'strong sexual content',
    'pornography', 'orgy', 'bdsm', 'erotica', 'hardcore', 'hentai', 'graphic sex',
  ];
  static const _nudityModerate = [
    'nudity', 'female nudity', 'male nudity', 'topless', 'sex', 'sexual content', 'sexuality',
    'erotic', 'strip club', 'stripper', 'prostitution', 'prostitute', 'brothel', 'sex scene',
    'ecchi', 'steamy', 'brief nudity', 'sexual violence',
  ];
  static const _nudityMild = [
    'mild sex', 'sensual', 'seduction', 'affair', 'infidelity', 'romance', 'kissing', 'passion',
    'love triangle', 'bikini', 'sexual humor', 'innuendo', 'suggestive',
  ];

  static const _substanceSevere = [
    'drug cartel', 'drug trafficking', 'drug lord', 'meth', 'methamphetamine', 'heroin', 'cocaine',
    'crack cocaine', 'overdose', 'drug abuse', 'drug addiction', 'hard drugs', 'opioid',
    'fentanyl', 'narcotics', 'pervasive drug use',
  ];
  static const _substanceModerate = [
    'drugs', 'drug', 'drug use', 'drug dealing', 'drug dealer', 'marijuana', 'weed', 'cannabis',
    'stoner', 'lsd', 'ecstasy', 'psychedelic', 'alcoholism', 'alcoholic', 'binge drinking',
    'rehab', 'substance abuse', 'addiction', 'moonshine', 'bootlegging', 'alcohol abuse',
  ];
  static const _substanceMild = [
    'alcohol', 'drinking', 'drunk', 'bar', 'pub', 'tavern', 'wine', 'beer', 'whiskey', 'cocktail',
    'party', 'hangover', 'smoking', 'cigarette', 'cigar', 'tobacco', 'vaping', 'nightclub',
  ];

  static bool _matchesAny(String text, List<String> terms) {
    for (final term in terms) {
      if (text == term || RegExp('(?:^|\\b)${RegExp.escape(term)}(?:\\b|\$)').hasMatch(text)) {
        return true;
      }
    }
    return false;
  }

  static void _applySignals(
    Map<AdvisoryCategory, AdvisorySeverity> levels,
    Iterable<String> phrases, {
    required bool allowSevere,
  }) {
    for (final raw in phrases) {
      final t = raw.toLowerCase().trim();
      if (t.isEmpty) continue;

      void bump(AdvisoryCategory c, AdvisorySeverity s) {
        final effective = !allowSevere && s == AdvisorySeverity.severe ? AdvisorySeverity.moderate : s;
        levels[c] = _max(levels[c] ?? AdvisorySeverity.none, effective);
      }

      if (_matchesAny(t, _violenceSevere)) {
        bump(AdvisoryCategory.violence, AdvisorySeverity.severe);
      } else if (_matchesAny(t, _violenceModerate)) {
        bump(AdvisoryCategory.violence, AdvisorySeverity.moderate);
      } else if (_matchesAny(t, _violenceMild)) {
        bump(AdvisoryCategory.violence, AdvisorySeverity.mild);
      }

      if (_matchesAny(t, _profanitySevere)) {
        bump(AdvisoryCategory.profanity, AdvisorySeverity.severe);
      } else if (_matchesAny(t, _profanityModerate)) {
        bump(AdvisoryCategory.profanity, AdvisorySeverity.moderate);
      } else if (_matchesAny(t, _profanityMild)) {
        bump(AdvisoryCategory.profanity, AdvisorySeverity.mild);
      }

      if (_matchesAny(t, _nuditySevere)) {
        bump(AdvisoryCategory.nudity, AdvisorySeverity.severe);
      } else if (_matchesAny(t, _nudityModerate)) {
        bump(AdvisoryCategory.nudity, AdvisorySeverity.moderate);
      } else if (_matchesAny(t, _nudityMild)) {
        bump(AdvisoryCategory.nudity, AdvisorySeverity.mild);
      }

      if (_matchesAny(t, _substanceSevere)) {
        bump(AdvisoryCategory.alcoholDrugs, AdvisorySeverity.severe);
      } else if (_matchesAny(t, _substanceModerate)) {
        bump(AdvisoryCategory.alcoholDrugs, AdvisorySeverity.moderate);
      } else if (_matchesAny(t, _substanceMild)) {
        bump(AdvisoryCategory.alcoholDrugs, AdvisorySeverity.mild);
      }
    }
  }

  static ContentWarning fromTmdb(MediaDetails d) {
    final levels = <AdvisoryCategory, AdvisorySeverity>{
      for (final c in AdvisoryCategory.values) c: AdvisorySeverity.none,
    };

    final tier = _ratingTier(d.certification);
    final genres = {for (final g in d.genres) g.toLowerCase()};
    final hasDescriptor = <AdvisoryCategory>{};

    // 1. Official TMDB rating descriptors (MPAA / TV / Kijkwijzer / BBFC / AU).
    if (d.ratingDescriptors.isNotEmpty) {
      final before = Map<AdvisoryCategory, AdvisorySeverity>.from(levels);
      _applySignals(levels, d.ratingDescriptors, allowSevere: true);
      for (final c in AdvisoryCategory.values) {
        if (levels[c] != before[c]) hasDescriptor.add(c);
      }
    }

    // 2. Crowdsourced TMDB keywords (movies and TV).
    final kwStrings = [for (final k in d.keywords) k.name];
    _applySignals(levels, kwStrings, allowSevere: tier == null || tier >= 3);

    // 3. Overview check for strong explicit terms when keywords are sparse.
    if (d.media.overview.isNotEmpty) {
      final overview = d.media.overview.toLowerCase();
      if (_matchesAny(overview, const ['serial killer', 'massacre', 'bloody', 'gore', 'torture', 'murder', 'assassin', 'cartel', 'war'])) {
        levels[AdvisoryCategory.violence] = _max(levels[AdvisoryCategory.violence]!, AdvisorySeverity.moderate);
      }
      if (_matchesAny(overview, const ['drug lord', 'meth', 'cocaine', 'heroin', 'cartel', 'drug dealer', 'overdose', 'addiction', 'alcoholic'])) {
        levels[AdvisoryCategory.alcoholDrugs] = _max(levels[AdvisoryCategory.alcoholDrugs]!, AdvisorySeverity.moderate);
      }
      if (_matchesAny(overview, const ['strip club', 'prostitute', 'brothel', 'erotic', 'nudity'])) {
        levels[AdvisoryCategory.nudity] = _max(levels[AdvisoryCategory.nudity]!, AdvisorySeverity.moderate);
      }
    }

    // 4. Genre & official age-rating baseline calibration.
    final violentGenre = genres.any((g) => const {'horror', 'war', 'crime', 'action', 'action & adventure', 'thriller', 'western'}.contains(g));
    final horrorOrWar = genres.any((g) => const {'horror', 'war'}.contains(g));
    final dramaOrComedy = genres.any((g) => const {'drama', 'comedy', 'crime', 'thriller', 'mystery'}.contains(g));
    final romanceGenre = genres.contains('romance');

    if (tier != null) {
      if (tier >= 3) {
        if (violentGenre) {
          levels[AdvisoryCategory.violence] = _max(
            levels[AdvisoryCategory.violence]!,
            horrorOrWar ? AdvisorySeverity.severe : AdvisorySeverity.moderate,
          );
        }
        if (violentGenre || dramaOrComedy) {
          levels[AdvisoryCategory.profanity] = _max(levels[AdvisoryCategory.profanity]!, AdvisorySeverity.moderate);
        }
        if (romanceGenre || genres.contains('horror')) {
          levels[AdvisoryCategory.nudity] = _max(levels[AdvisoryCategory.nudity]!, AdvisorySeverity.mild);
        }
        if (genres.contains('crime') || genres.contains('drama') || genres.contains('comedy')) {
          levels[AdvisoryCategory.alcoholDrugs] = _max(levels[AdvisoryCategory.alcoholDrugs]!, AdvisorySeverity.mild);
        }
        if (tier == 4) {
          levels[AdvisoryCategory.nudity] = _max(levels[AdvisoryCategory.nudity]!, AdvisorySeverity.severe);
        }
      } else if (tier == 2) {
        if (violentGenre) {
          levels[AdvisoryCategory.violence] = _max(levels[AdvisoryCategory.violence]!, AdvisorySeverity.moderate);
        }
        if (violentGenre || dramaOrComedy) {
          levels[AdvisoryCategory.profanity] = _max(levels[AdvisoryCategory.profanity]!, AdvisorySeverity.mild);
        }
        if (genres.contains('crime') || genres.contains('drama')) {
          levels[AdvisoryCategory.alcoholDrugs] = _max(levels[AdvisoryCategory.alcoholDrugs]!, AdvisorySeverity.mild);
        }
      } else if (tier == 1) {
        if (violentGenre || genres.contains('adventure') || genres.contains('sci-fi') || genres.contains('fantasy')) {
          levels[AdvisoryCategory.violence] = _max(levels[AdvisoryCategory.violence]!, AdvisorySeverity.mild);
        }
      }
    } else if (violentGenre && levels[AdvisoryCategory.violence] == AdvisorySeverity.none) {
      levels[AdvisoryCategory.violence] = AdvisorySeverity.mild;
    }

    // 5. Enforce rating-tier ceiling so PG/G titles never over-report.
    for (final c in AdvisoryCategory.values) {
      final cap = _capForTier(tier, explicitDescriptor: hasDescriptor.contains(c));
      levels[c] = _min(levels[c]!, cap);
    }

    // Family / Kids titles with G/TV-Y/TV-G and no explicit descriptor stay clean.
    if (tier == 0 && hasDescriptor.isEmpty) {
      for (final c in AdvisoryCategory.values) {
        levels[c] = AdvisorySeverity.none;
      }
    }

    return ContentWarning(rating: d.certification, levels: levels);
  }

  static ContentWarning fromAnime(Anime a) {
    final levels = <AdvisoryCategory, AdvisorySeverity>{
      for (final c in AdvisoryCategory.values) c: AdvisorySeverity.none,
    };

    AdvisorySeverity byRank(int rank) => rank >= 75
        ? AdvisorySeverity.severe
        : (rank >= 45 ? AdvisorySeverity.moderate : AdvisorySeverity.mild);

    void bump(AdvisoryCategory c, AdvisorySeverity s) {
      levels[c] = _max(levels[c]!, s);
    }

    final genres = {for (final g in a.genres) g.toLowerCase()};
    if (a.isAdult || genres.contains('hentai')) {
      bump(AdvisoryCategory.nudity, AdvisorySeverity.severe);
    }
    if (genres.contains('ecchi')) {
      bump(AdvisoryCategory.nudity, AdvisorySeverity.moderate);
    }
    if (genres.contains('horror')) {
      bump(AdvisoryCategory.violence, AdvisorySeverity.moderate);
    } else if (genres.contains('action') || genres.contains('thriller')) {
      bump(AdvisoryCategory.violence, AdvisorySeverity.mild);
    }

    for (final tag in a.tags) {
      final name = tag.name.toLowerCase().trim();
      final sev = byRank(tag.rank);
      if (const {'gore', 'body horror', 'torture', 'cannibalism', 'guillotine', 'murder', 'assassins', 'war', 'terrorism', 'crime', 'mafia', 'yakuza', 'guns', 'swordplay', 'martial arts', 'battle royale', 'survival', 'revenge', 'death game'}.contains(name)) {
        final isHeavy = const {'gore', 'body horror', 'torture', 'cannibalism', 'guillotine'}.contains(name);
        bump(AdvisoryCategory.violence, isHeavy ? sev : _min(sev, AdvisorySeverity.moderate));
      }
      if (const {'nudity', 'ecchi', 'hentai', 'sex', 'prostitution', 'erotic', 'fanservice', 'netorare', 'bondage'}.contains(name)) {
        final isHeavy = const {'nudity', 'hentai', 'sex', 'bondage'}.contains(name);
        bump(AdvisoryCategory.nudity, isHeavy ? sev : _min(sev, AdvisorySeverity.moderate));
      }
      if (const {'drugs', 'alcohol', 'smoking', 'substance abuse'}.contains(name)) {
        bump(AdvisoryCategory.alcoholDrugs, name == 'smoking' ? AdvisorySeverity.mild : sev);
      }
      if (const {'language', 'profanity', 'delinquents', 'gangs', 'crime', 'mafia', 'yakuza'}.contains(name)) {
        bump(AdvisoryCategory.profanity, name == 'language' || name == 'profanity' ? sev : AdvisorySeverity.mild);
      }
    }

    String? rating;
    if (a.isAdult || genres.contains('hentai')) {
      rating = '18+';
    } else if (levels.values.any((s) => s == AdvisorySeverity.severe)) {
      rating = 'TV-MA';
    } else if (levels.values.any((s) => s == AdvisorySeverity.moderate)) {
      rating = 'TV-14';
    } else if (levels.values.any((s) => s == AdvisorySeverity.mild)) {
      rating = 'TV-PG';
    }

    return ContentWarning(rating: rating, levels: levels);
  }
}
