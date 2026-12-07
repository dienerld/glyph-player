/// A single release section parsed from `CHANGELOG.md`.
class ChangelogRelease {
  const ChangelogRelease({
    required this.version,
    this.date,
    required this.items,
  });

  final String version;
  final String? date;
  final List<String> items;
}

/// Strips a leading `v` and any `+build` suffix from [version].
String normalizeVersion(String version) => version
    .trim()
    .replaceFirst(RegExp(r'^[vV]'), '')
    .split('+')
    .first
    .trim();

/// Extracts the release notes for [version] from `CHANGELOG.md` text.
/// Returns `null` when the version is missing or has no entries.
ChangelogRelease? parseChangelogForVersion(String markdown, String version) {
  final target = normalizeVersion(version);
  if (target.isEmpty) return null;

  final lines = markdown.replaceAll('\r\n', '\n').split('\n');
  String? matchedDate;
  final sectionLines = <String>[];
  var inSection = false;

  for (final raw in lines) {
    final trimmed = raw.trim();
    if (trimmed.startsWith('## ')) {
      if (inSection) break;
      final header = trimmed.substring(3).trim();
      final match = RegExp(
        r'^v?([^\s-]+)(?:\s*-\s*(.+))?$',
        caseSensitive: false,
      ).firstMatch(header);
      if (match != null && normalizeVersion(match.group(1)!) == target) {
        inSection = true;
        final date = match.group(2)?.trim();
        matchedDate = (date != null && date.isNotEmpty) ? date : null;
      }
      continue;
    }
    if (inSection) sectionLines.add(raw);
  }

  if (!inSection) return null;

  final items = <String>[];
  for (final raw in sectionLines) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) continue;
    if (trimmed.startsWith('- ') || trimmed.startsWith('* ')) {
      final content = trimmed.substring(2).trim();
      if (content.isNotEmpty) items.add(content);
    } else if (items.isNotEmpty &&
        (raw.startsWith('  ') || raw.startsWith('\t'))) {
      items[items.length - 1] = '${items.last} $trimmed';
    } else {
      items.add(trimmed);
    }
  }

  if (items.isEmpty) return null;
  return ChangelogRelease(version: target, date: matchedDate, items: items);
}
