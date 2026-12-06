import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/database.dart';
import '../../state/providers.dart';

class DownloadButton extends ConsumerWidget {
  const DownloadButton({super.key, required this.item, this.compact = false});
  final Channel item;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final downloads = ref.watch(mediaDownloadsProvider);
    final job = downloads.jobs[downloads.key(item)];
    final path = downloads.localPath(item);
    final running = job?.running == true;
    final total = job?.total;
    final percent = total != null && total > 0
        ? '${(100 * job!.received / total).clamp(0, 100).toStringAsFixed(0)}%'
        : '${((job?.received ?? 0) / 1048576).toStringAsFixed(1)} MB';
    final label = path != null
        ? 'Baixado'
        : running
        ? 'Cancelar download · $percent'
        : job?.error != null
        ? 'Tentar download novamente'
        : 'Baixar';
    void Function()? action = path != null
        ? () {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Salvo em $path. Assistir usa o arquivo local.'),
              ),
            );
          }
        : running
        ? () => downloads.cancel(item)
        : () async {
            await downloads.start(item);
            if (!context.mounted) return;
            final error = downloads.jobs[downloads.key(item)]?.error;
            if (error != null) {
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(SnackBar(content: Text(error)));
            }
          };
    final icon = Icon(
      path != null
          ? Icons.download_done
          : running
          ? Icons.close
          : Icons.download,
    );
    if (compact) {
      return IconButton(
        tooltip: '$label${job?.error == null ? "" : ": ${job!.error}"}',
        onPressed: action,
        icon: running
            ? SizedBox(
                width: 24,
                height: 24,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    CircularProgressIndicator(
                      value: total != null && total > 0
                          ? (job!.received / total).clamp(0.0, 1.0)
                          : null,
                      strokeWidth: 2,
                    ),
                    const Icon(Icons.close, size: 16),
                  ],
                ),
              )
            : icon,
      );
    }
    return Tooltip(
      message: path ?? job?.error ?? 'Salvar em Downloads/Glyph Player',
      child: TextButton.icon(
        icon: Icon(
          path != null
              ? Icons.download_done
              : running
              ? Icons.close
              : Icons.download,
        ),
        label: Text(label),
        onPressed: action,
      ),
    );
  }
}
