import 'updater.dart' show UpdateFile, UpdateInfo;

/// Current plugin build version. Automatically stamped from the release tag on CI
/// via `--dart-define=VYSE_PLUGIN_VERSION=...` and bumped for local builds.
const String kPluginBuildVersion = String.fromEnvironment(
  'VYSE_PLUGIN_VERSION',
  defaultValue: '2.9.0',
);

const String kPluginReleaseApiUrl =
    'https://api.github.com/repos/2wnontop/davids-vysetv-plugins/releases/latest';
const String kPluginReleasesPageUrl =
    'https://github.com/2wnontop/davids-vysetv-plugins/releases/latest';

const String kOfficialVysePubspecUrl =
    'https://raw.githubusercontent.com/ayman700-UX/VyseTV/main/pubspec.yaml';
const String kOfficialVyseRepoUrl =
    'https://github.com/ayman700-UX/VyseTV';

/// Extracts the base semver (e.g. `1.0.8` from `version: 1.0.8+9`) from a pubspec.yaml body.
String? parseOfficialPubspecVersion(String pubspecYaml) {
  final m = RegExp(r'^\s*version\s*:\s*([0-9]+(?:\.[0-9]+){1,3})', multiLine: true)
      .firstMatch(pubspecYaml);
  return m?.group(1);
}

/// Strips a leading `v` or `V` from a Git tag (e.g. `v2.8.0` -> `2.8.0`).
String normalizeReleaseTag(String tag) {
  final trimmed = tag.trim();
  if (trimmed.startsWith('v') || trimmed.startsWith('V')) {
    return trimmed.substring(1).trim();
  }
  return trimmed;
}

/// Maps a GitHub release asset filename to VyseTV's internal platform key.
String? pluginPlatformKeyForAsset(String assetName) {
  final name = assetName.trim().toLowerCase();
  if (name == 'vysetv-plugins-macos.dmg') return 'macos';
  if (name == 'vysetv-plugins-windows-x64.zip') return 'windows-x64';
  if (name == 'vysetv-plugins-linux-x86_64.appimage') return 'linux-x64';
  if (name == 'vysetv-plugins-linux-aarch64.appimage') return 'linux-arm64';
  if (name == 'vysetv-plugins-android-arm64.apk') return 'android-arm64-v8a';
  if (name == 'vysetv-plugins-android-armv7.apk') return 'android-armeabi-v7a';
  if (name == 'vysetv-plugins-android-x86_64.apk') return 'android-x86_64';
  if (name == 'vysetv-plugins-ios-unsigned.ipa') return 'ios';
  return null;
}

/// Extracts a 64-character lowercase SHA-256 hex digest from GitHub's `digest`
/// field (e.g. `sha256:<hex>`), returning null when absent or unrecognized.
String? parseAssetSha256(Object? digest) {
  if (digest is! String) return null;
  var raw = digest.trim().toLowerCase();
  if (raw.startsWith('sha256:')) raw = raw.substring(7);
  return RegExp(r'^[0-9a-f]{64}$').hasMatch(raw) ? raw : null;
}

/// Restricts update downloads to official GitHub release hosts over HTTPS.
bool isTrustedPluginDownloadUrl(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || uri.scheme != 'https') return false;
  final host = uri.host.toLowerCase();
  return host == 'github.com' ||
      host == 'objects.githubusercontent.com' ||
      host == 'release-assets.githubusercontent.com' ||
      host.endsWith('.githubusercontent.com');
}

/// Formats an ISO-8601 GitHub timestamp (`2026-12-02T14:23:54Z`) as `2026-12-02`.
String formatReleaseDate(String iso) {
  final t = iso.trim();
  if (t.length >= 10 && RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(t)) {
    return t.substring(0, 10);
  }
  return t;
}

/// Strips heavy Markdown formatting from GitHub release notes so they read
/// cleanly inside the update dialog.
String cleanReleaseNotes(String body) {
  final lines = <String>[];
  for (var line in body.replaceAll('\r\n', '\n').split('\n')) {
    var s = line.trimRight();
    // Drop markdown horizontal rules or image tags
    if (RegExp(r'^[-*_]{3,}\s*$').hasMatch(s)) continue;
    // Strip leading heading hashes
    s = s.replaceFirst(RegExp(r'^#{1,6}\s+'), '');
    // Convert markdown links [label](url) -> label
    s = s.replaceAllMapped(RegExp(r'\[([^\]]+)\]\((https?://[^)]+)\)'), (m) => m[1]!);
    // Strip bold/code markers
    s = s.replaceAll('**', '').replaceAll('`', '');
    lines.add(s);
  }
  return lines.join('\n').trim();
}

/// Parses a GitHub Releases API JSON payload from `2wnontop/davids-vysetv-plugins`
/// into an [UpdateInfo]. Returns null for drafts, prereleases, or malformed data.
UpdateInfo? parseGithubPluginRelease(Map<String, dynamic> j) {
  if (j['draft'] == true || j['prerelease'] == true) return null;
  final rawTag = '${j['tag_name'] ?? ''}';
  final version = normalizeReleaseTag(rawTag);
  if (!RegExp(r'^\d+(\.\d+){0,3}$').hasMatch(version)) return null;

  final htmlUrl = '${j['html_url'] ?? ''}'.trim();
  final page = isTrustedPluginDownloadUrl(htmlUrl) ? htmlUrl : kPluginReleasesPageUrl;
  final date = formatReleaseDate('${j['published_at'] ?? j['created_at'] ?? ''}');
  final rawNotes = '${j['body'] ?? ''}'.trim();
  final title = '${j['name'] ?? ''}'.trim();
  final notes = cleanReleaseNotes(rawNotes.isNotEmpty ? rawNotes : title);

  final files = <String, UpdateFile>{};
  final assets = j['assets'];
  if (assets is List) {
    for (final item in assets) {
      if (item is! Map) continue;
      final name = '${item['name'] ?? ''}';
      final key = pluginPlatformKeyForAsset(name);
      if (key == null) continue;
      final url = '${item['browser_download_url'] ?? ''}'.trim();
      if (!isTrustedPluginDownloadUrl(url)) continue;
      final size = (item['size'] as num?)?.toInt() ?? 0;
      if (size <= 0) continue;
      files[key] = UpdateFile(
        urls: [url],
        sha256: parseAssetSha256(item['digest']),
        size: size,
      );
    }
  }

  return UpdateInfo(
    version: version,
    notes: notes,
    date: date,
    files: files,
    page: page,
  );
}
