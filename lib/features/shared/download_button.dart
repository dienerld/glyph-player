import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/database.dart';
import '../../data/media_downloads.dart';
import '../../state/providers.dart';

class DownloadButton extends ConsumerWidget {
  const DownloadButton({super.key, required this.item, this.compact = false});
  final Channel item;
  final bool compact;

  Future<void> _confirmRemoval(
    BuildContext context,
    MediaDownloads downloads,
    String path,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        constraints: const BoxConstraints(maxWidth: 560),
        title: const Text('Remover download?'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(item.name),
              const SizedBox(height: 12),
              const Text(
                'O arquivo será apagado deste computador. O título, o histórico e os favoritos continuam na biblioteca. Você poderá baixar novamente.',
              ),
              const SizedBox(height: 12),
              SelectableText(path),
            ],
          ),
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(context, true),
            icon: const Icon(Icons.delete_outline),
            label: const Text('Remover download'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    final error = await downloads.remove(item, expectedPath: path);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          error ?? 'Download removido. Você pode baixar novamente.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final downloads = ref.watch(mediaDownloadsProvider);
    final job = downloads.jobs[downloads.key(item)];
    final path = downloads.localPath(item);
    final removing = downloads.isRemoving(item);
    final running = job?.running == true;
    final total = job?.total;
    final percent = total != null && total > 0
        ? '${(100 * job!.received / total).clamp(0, 100).toStringAsFixed(0)}%'
        : '${((job?.received ?? 0) / 1048576).toStringAsFixed(1)} MB';
    final label = removing
        ? 'Removendo…'
        : path != null
        ? 'Baixado'
        : running
        ? 'Cancelar download · $percent'
        : job?.error != null
        ? 'Tentar download novamente'
        : 'Baixar';
    void Function()? action = removing
        ? null
        : path != null
        ? () => _confirmRemoval(context, downloads, path)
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
        tooltip:
            '${path != null && !removing ? "Baixado · remover download" : label}${job?.error == null ? "" : ": ${job!.error}"}',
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
      message: path != null
          ? 'Ver arquivo e remover download'
          : job?.error ?? 'Salvar em Downloads/Glyph Player',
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
