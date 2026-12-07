import 'package:flutter_test/flutter_test.dart';
import 'package:glyph_player/data/changelog.dart';

const _sample = '''
# Changelog

## 0.7.0 - 2026-12-06

- **Episódios sincronizados nas telas:** marcações de assistido e progresso.
  Continuação da linha anterior.
- **Histórico na nuvem:** conta com código por e-mail.

## 0.6.0 - 2026-10-24

- **Indicador de carregamento no player:** círculo até o vídeo começar.

## 0.4.0 - 2026-10-13

Atualização automática.
''';

void main() {
  test('normalizeVersion strips leading v and build metadata', () {
    expect(normalizeVersion('0.7.0'), '0.7.0');
    expect(normalizeVersion('v0.7.0+9'), '0.7.0');
    expect(normalizeVersion(' V1.2.3+42 '), '1.2.3');
  });

  test('parseChangelogForVersion extracts bullets and date for target', () {
    final release = parseChangelogForVersion(_sample, 'v0.7.0+9');
    expect(release, isNotNull);
    expect(release!.version, '0.7.0');
    expect(release.date, '2026-12-06');
    expect(release.items, [
      '**Episódios sincronizados nas telas:** marcações de assistido e progresso. Continuação da linha anterior.',
      '**Histórico na nuvem:** conta com código por e-mail.',
    ]);
  });

  test('parseChangelogForVersion handles plain paragraph entries', () {
    final release = parseChangelogForVersion(_sample, '0.4.0');
    expect(release, isNotNull);
    expect(release!.items, ['Atualização automática.']);
  });

  test('parseChangelogForVersion returns null for unknown or empty version', () {
    expect(parseChangelogForVersion(_sample, '9.9.9'), isNull);
    expect(parseChangelogForVersion('## 1.0.0\n\n## 0.9.0\n- Ok\n', '1.0.0'), isNull);
  });
}
