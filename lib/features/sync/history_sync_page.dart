import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/database.dart';
import '../../data/history_identity.dart';
import '../../data/history_remote.dart';
import '../../state/providers.dart';

String _time(int ms) =>
    '${ms ~/ 60000}:${((ms ~/ 1000) % 60).toString().padLeft(2, '0')}';

class HistorySyncPage extends ConsumerStatefulWidget {
  const HistorySyncPage({super.key});
  @override
  ConsumerState<HistorySyncPage> createState() => _HistorySyncPageState();
}

class _HistorySyncPageState extends ConsumerState<HistorySyncPage> {
  final _email = TextEditingController(), _code = TextEditingController();
  bool _working = false, _sent = false;
  String? _message;
  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_working) return;
    setState(() {
      _working = true;
      _message = null;
    });
    try {
      await action();
    } on HistorySyncFailure catch (e) {
      if (mounted) _message = e.message;
    } on StateError catch (e) {
      if (mounted) _message = e.message.toString();
    } catch (_) {
      if (mounted) _message = 'Não foi possível concluir. Tente novamente.';
    }
    if (mounted) setState(() => _working = false);
  }

  Future<Channel?> _pick(HistoryIdentity identity) async {
    var query = identity.title;
    Channel? selected;
    final result = await showDialog<Channel>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialog) {
          final items = ref
              .read(dbProvider)
              .historyCandidates(identity, query)
              .where((i) => identity.compatible(HistoryIdentity.of(i)))
              .toList();
          return AlertDialog(
            constraints: const BoxConstraints(maxWidth: 600),
            title: const Text('Associar título da lista'),
            content: SizedBox(
              width: 500,
              height: 350,
              child: Column(
                children: [
                  Text('Histórico: ${identity.label}'),
                  const SizedBox(height: 12),
                  TextFormField(
                    initialValue: query,
                    autofocus: true,
                    decoration: const InputDecoration(
                      labelText: 'Buscar na sua lista',
                    ),
                    onChanged: (value) => setDialog(() {
                      query = value;
                      selected = null;
                    }),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: items.isEmpty
                        ? const Center(
                            child: Text(
                              'Nenhum título compatível. Tente outro nome.',
                            ),
                          )
                        : ListView(
                            children: [
                              for (final item in items)
                                ListTile(
                                  title: Text(item.name),
                                  selected: selected?.id == item.id,
                                  leading: Icon(
                                    selected?.id == item.id
                                        ? Icons.check_circle
                                        : Icons.circle_outlined,
                                  ),
                                  onTap: () => setDialog(() => selected = item),
                                ),
                            ],
                          ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: selected == null
                    ? null
                    : () => Navigator.pop(context, selected),
                child: const Text('Associar'),
              ),
            ],
          );
        },
      ),
    );
    return result;
  }

  Future<void> _associate(HistoryRecord record) async {
    final item = await _pick(record.identity);
    if (item == null || !mounted) return;
    final local = ref.read(dbProvider).progressOf(item.type, item.id);
    final cloud = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        constraints: const BoxConstraints(maxWidth: 560),
        title: const Text('Qual ponto de retomada manter?'),
        content: Text(
          '${item.name}\n\nNeste dispositivo: ${_time(local?.positionMs ?? 0)}\nNa nuvem: ${_time(record.positionMs)}\n\nA associação será reaproveitada nos seus outros dispositivos.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Manter local'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Usar nuvem'),
          ),
        ],
      ),
    );
    if (cloud == null || !mounted) return;
    await _run(
      () => ref
          .read(historySyncProvider)
          .associate(
            item,
            HistoryIdentity.of(item),
            record.key,
            useCloud: cloud,
          ),
    );
  }

  Future<void> _tmdb(HistoryRecord record) async {
    final db = ref.read(dbProvider);
    final bound = db.historyItems(record.key);
    final item = bound.isEmpty ? await _pick(record.identity) : bound.first;
    if (item == null || !mounted) return;
    var id = record.identity.tmdbId?.toString() ?? '';
    final result = await showDialog<int>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialog) => AlertDialog(
          constraints: const BoxConstraints(maxWidth: 560),
          title: const Text('Confirmar identidade no TMDB'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(item.name),
              const SizedBox(height: 12),
              Text(
                'Informe o ID ${item.type == 'movie' ? 'do filme' : 'da série'} no TMDB. Confirme que é a mesma obra; uma busca por nome pode encontrar outra versão.',
              ),
              const SizedBox(height: 12),
              TextFormField(
                initialValue: id,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'ID do TMDB'),
                onChanged: (value) => setDialog(() {
                  id = value;
                }),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: (int.tryParse(id) ?? 0) <= 0
                  ? null
                  : () => Navigator.pop(context, int.parse(id)),
              child: const Text('Confirmar identidade'),
            ),
          ],
        ),
      ),
    );
    if (result == null || !mounted) return;
    final identity = HistoryIdentity.of(item).withTmdb(result);
    await _run(
      () => ref
          .read(historySyncProvider)
          .associate(item, identity, identity.key, useCloud: false),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sync = ref.watch(historySyncProvider), db = ref.watch(dbProvider);
    final busy = _working || sync.busy;
    final records = db.historyRecords
      ..sort((a, b) => b.revision.compareTo(a.revision));
    return Scaffold(
      appBar: AppBar(title: const Text('Histórico na nuvem')),
      body: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              const Text(
                'Continue de onde parou em outro dispositivo. O histórico é salvo primeiro aqui e enviado quando houver conexão. Sua lista e os vídeos ficam neste dispositivo.',
              ),
              const SizedBox(height: 24),
              if (!sync.configured)
                const Text(
                  'A sincronização não está disponível nesta versão. Seu histórico continua salvo neste dispositivo.',
                )
              else if (!sync.ready)
                const LinearProgressIndicator()
              else if (sync.session == null) ...[
                TextField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(
                    labelText: 'E-mail da sua conta',
                  ),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: busy
                      ? null
                      : () => _run(() async {
                          await sync.requestCode(_email.text);
                          if (mounted) setState(() => _sent = true);
                        }),
                  child: Text(_sent ? 'Enviar outro código' : 'Enviar código'),
                ),
                if (_sent) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: _code,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Código recebido por e-mail',
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Ao entrar, os títulos, o progresso e as ocultações deste histórico serão enviados à sua conta.',
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: busy
                        ? null
                        : () =>
                              _run(() => sync.signIn(_email.text, _code.text)),
                    child: const Text('Entrar e sincronizar'),
                  ),
                ],
              ] else ...[
                Text(
                  sync.session!.email,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                if (!db.historyEnabled) ...[
                  const Text(
                    'A sincronização está desativada neste dispositivo.',
                  ),
                  FilledButton(
                    onPressed: busy ? null : () => _run(sync.activate),
                    child: const Text('Ativar sincronização'),
                  ),
                  const SizedBox(height: 12),
                ],
                Text(
                  '${db.historyOutbox.length} alterações pendentes · ${db.historyConflicts.length} conflitos',
                ),
                if (sync.lastSync != null)
                  Text(
                    'Última sincronização: ${TimeOfDay.fromDateTime(sync.lastSync!).format(context)}',
                  ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: busy || !db.historyEnabled
                          ? null
                          : () => _run(sync.sync),
                      icon: const Icon(Icons.sync),
                      label: Text(
                        sync.busy ? 'Sincronizando…' : 'Sincronizar agora',
                      ),
                    ),
                    TextButton(
                      onPressed: busy
                          ? null
                          : () => _run(() async {
                              await sync.signOut();
                              _sent = false;
                              _code.clear();
                            }),
                      child: const Text('Sair neste dispositivo'),
                    ),
                  ],
                ),
                if (db.historyConflicts.isNotEmpty) ...[
                  const SizedBox(height: 28),
                  Text(
                    'Escolha onde continuar',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const Text(
                    'As duas posições foram preservadas. Escolher a nuvem substitui o ponto local; manter local envia sua posição novamente.',
                  ),
                  for (final record in db.historyConflicts)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            record.identity.label,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          Text(
                            'Na nuvem: ${_time(record.positionMs)} · ${record.state['finished'] == true ? 'Concluído' : 'Em andamento'}',
                          ),
                          Text(
                            'Local: ${_time(((db.historyOutbox.where((e) => e['content_key'] == record.key).firstOrNull?['state'] as Map?)?['position_ms'] as num?)?.toInt() ?? 0)}',
                          ),
                          Wrap(
                            spacing: 12,
                            children: [
                              TextButton(
                                onPressed: busy
                                    ? null
                                    : () => _run(
                                        () => sync.resolve(
                                          record.key,
                                          useCloud: false,
                                        ),
                                      ),
                                child: const Text('Manter local'),
                              ),
                              OutlinedButton(
                                onPressed: busy
                                    ? null
                                    : () => _run(
                                        () => sync.resolve(
                                          record.key,
                                          useCloud: true,
                                        ),
                                      ),
                                child: const Text('Usar nuvem'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                ],
                const SizedBox(height: 28),
                Text(
                  'Títulos sincronizados',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const Text(
                  'Se o nome mudou entre listas, associe o título correspondente. Só confirme um ID do TMDB após verificar a obra.',
                ),
                if (records.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      'Seu histórico aparecerá aqui depois de assistir a um filme ou episódio.',
                    ),
                  ),
                for (final record in records)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(record.identity.label),
                    subtitle: Text(
                      '${record.state['finished'] == true ? 'Concluído' : _time(record.positionMs)} · ${db.historyBindingCount(record.key) > 0 ? 'Disponível nesta lista' : 'Associar a um título desta lista'}',
                    ),
                    trailing: PopupMenuButton<String>(
                      enabled: !busy,
                      tooltip: 'Associar identidade',
                      onSelected: (action) =>
                          action == 'link' ? _associate(record) : _tmdb(record),
                      itemBuilder: (_) => [
                        const PopupMenuItem(
                          value: 'link',
                          child: Text('Associar título da lista'),
                        ),
                        const PopupMenuItem(
                          value: 'tmdb',
                          child: Text('Confirmar ID do TMDB'),
                        ),
                      ],
                    ),
                  ),
              ],
              if (_message ?? sync.message case final String message) ...[
                const SizedBox(height: 16),
                Text(
                  message,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
              if (_working)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: LinearProgressIndicator(),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class HistorySyncBootstrap extends ConsumerStatefulWidget {
  const HistorySyncBootstrap({super.key, required this.child});
  final Widget child;
  @override
  ConsumerState<HistorySyncBootstrap> createState() =>
      _HistorySyncBootstrapState();
}

class _HistorySyncBootstrapState extends ConsumerState<HistorySyncBootstrap>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(historySyncProvider).sync();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(historySyncProvider);
    return widget.child;
  }
}
