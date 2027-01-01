import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/database.dart';
import '../../data/guide.dart';
import '../../state/providers.dart';
import '../../ui/theme.dart';

/// Extra height the cards of [channels] need: none unless the guide knows at
/// least one of them, so lists without a guide keep their layout.
double guideHeight(WidgetRef ref, List<Channel> channels) {
  final guide = ref.watch(guideProvider);
  return channels.any((c) => guide.containsKey(c.guideId)) ? Tokens.guideH : 0;
}

/// The programme that is on, with its progress, under a card's name.
class CardProgramme extends ConsumerWidget {
  const CardProgramme({super.key, required this.channel});
  final Channel channel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(guideProvider.select((g) => g[channel.guideId]))?.now;
    if (now == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          now.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Tokens.textDim,
            fontSize: 12,
            height: 18 / 12,
          ),
        ),
        const SizedBox(height: 4),
        ExcludeSemantics(
          child: LinearProgressIndicator(
            value: now.progressAt(DateTime.now()),
            minHeight: 2,
            color: Tokens.textDim,
            backgroundColor: Tokens.line,
          ),
        ),
      ],
    );
  }
}

/// Channel name, current and next programme, over the live player. Resting the
/// mouse on it lists the next [_upcoming].
class PlayerProgrammes extends ConsumerWidget {
  const PlayerProgrammes({super.key, required this.channel});
  final Channel channel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final guide = ref.watch(guideProvider.select((g) => g[channel.guideId]));
    final now = guide?.now, next = guide?.next;
    Widget line(String text, TextStyle style) =>
        Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
    const small = TextStyle(fontSize: 13, height: 18 / 13);
    final at = DateTime.now();
    final later = guide == null
        ? const <Programme>[]
        : ref
              .watch(dbProvider)
              .schedule(channel.guideId, at)
              .where((p) => p.start.isAfter(at))
              .take(_upcoming)
              .toList();
    final lines = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        line(
          channel.name,
          const TextStyle(
            fontSize: 15,
            height: 20 / 15,
            fontWeight: FontWeight.w600,
          ),
        ),
        if (now != null)
          line(
            'Agora  ${hourOf(now.start)}–${hourOf(now.stop)}  ${now.title}',
            small,
          ),
        if (next != null)
          line(
            'A seguir  ${hourOf(next.start)}  ${next.title}',
            small.copyWith(color: Tokens.textDim),
          ),
      ],
    );
    return Align(
      alignment: Alignment.centerLeft,
      child: later.isEmpty
          ? lines
          : Tooltip(
              waitDuration: const Duration(milliseconds: 150),
              verticalOffset: 34, // clear of the three lines
              // Lets the mouse through, or the controls would hide under it.
              ignorePointer: true,
              padding: const EdgeInsets.all(16),
              margin: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: Tokens.panel,
                borderRadius: BorderRadius.circular(Tokens.radius),
                border: Border.all(color: Tokens.line),
              ),
              richMessage: WidgetSpan(child: _Upcoming(programmes: later)),
              child: lines,
            ),
    );
  }
}

const _upcoming = 4;

class _Upcoming extends StatelessWidget {
  const _Upcoming({required this.programmes});
  final List<Programme> programmes;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 340,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Próximos programas',
          style: TextStyle(color: Tokens.textDim, fontSize: 12),
        ),
        for (final p in programmes)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              children: [
                SizedBox(
                  width: 52,
                  child: Text(
                    hourOf(p.start),
                    style: const TextStyle(color: Tokens.textDim, fontSize: 14),
                  ),
                ),
                Expanded(
                  child: Text(
                    p.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Tokens.text, fontSize: 14),
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}

String hourOf(DateTime t) =>
    '${'${t.hour}'.padLeft(2, '0')}:${'${t.minute}'.padLeft(2, '0')}';
