import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/database.dart';
import '../../data/guide.dart';
import '../../state/providers.dart';
import '../../ui/theme.dart';
import 'channel_guide.dart';

Future<void> showSchedule(BuildContext context, Channel channel) =>
    showDialog<void>(
      context: context,
      builder: (_) => ScheduleDialog(channel: channel),
    );

/// Opens the schedule of [channel]. Nothing when the guide does not know it.
class ScheduleButton extends ConsumerWidget {
  const ScheduleButton({super.key, required this.channel});
  final Channel channel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final known = ref.watch(
      guideProvider.select((g) => g.containsKey(channel.guideId)),
    );
    if (!known) return const SizedBox.shrink();
    return IconButton.filledTonal(
      tooltip: 'Programação',
      iconSize: 18,
      visualDensity: VisualDensity.compact,
      icon: const Icon(Icons.calendar_today_outlined),
      onPressed: () => showSchedule(context, channel),
    );
  }
}

/// Everything the guide has for a channel, by day, from what is on now.
class ScheduleDialog extends ConsumerWidget {
  const ScheduleDialog({super.key, required this.channel});
  final Channel channel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(guideProvider); // follows the clock and guide updates
    final now = DateTime.now();
    final rows = <Widget>[];
    DateTime? day;
    for (final p in ref.watch(dbProvider).schedule(channel.guideId, now)) {
      final on = !p.start.isAfter(now);
      // What is on belongs to today, even if it started before midnight.
      final of = DateUtils.dateOnly(on ? now : p.start);
      if (of != day) {
        rows.add(_Day(label: dayLabel(of, now)));
        day = of;
      }
      rows.add(_Row(programme: p, progress: on ? p.progressAt(now) : null));
    }
    return Dialog(
      backgroundColor: Tokens.panel,
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 640),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      channel.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Fechar',
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: Tokens.line),
            Flexible(
              child: rows.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('Sem programação para este canal.'),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      padding: const EdgeInsets.only(bottom: 16),
                      itemCount: rows.length,
                      itemBuilder: (_, i) => rows[i],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

String dayLabel(DateTime day, DateTime now) {
  // Through UTC, so a day is 24 hours even when the clocks change.
  final days = DateTime.utc(
    day.year,
    day.month,
    day.day,
  ).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
  const week = [
    'Segunda',
    'Terça',
    'Quarta',
    'Quinta',
    'Sexta',
    'Sábado',
    'Domingo',
  ];
  return switch (days) {
    0 => 'Hoje',
    1 => 'Amanhã',
    _ =>
      '${week[day.weekday - 1]}, '
          '${'${day.day}'.padLeft(2, '0')}/${'${day.month}'.padLeft(2, '0')}',
  };
}

class _Day extends StatelessWidget {
  const _Day({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 20, 24, 4),
    child: Semantics(
      header: true,
      child: Text(
        label,
        style: const TextStyle(
          color: Tokens.textStrong,
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );
}

class _Row extends StatelessWidget {
  const _Row({required this.programme, this.progress});
  final Programme programme;

  /// Set for the programme that is on.
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final on = progress != null;
    return Container(
      color: on ? Tokens.accentDim : null,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 64,
            child: Text(
              hourOf(programme.start),
              style: const TextStyle(color: Tokens.textDim, fontSize: 14),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  programme.title,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: on ? FontWeight.w600 : null,
                  ),
                ),
                if (on) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Agora, até ${hourOf(programme.stop)}',
                    style: const TextStyle(color: Tokens.textDim, fontSize: 12),
                  ),
                  const SizedBox(height: 6),
                  ExcludeSemantics(
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 2,
                      color: Tokens.textDim,
                      backgroundColor: Tokens.line,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
