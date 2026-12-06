part of 'database.dart';

const _historySchema = '''
CREATE TABLE IF NOT EXISTS history_bindings(owner TEXT, type TEXT, local_id TEXT,
 content_key TEXT NOT NULL, descriptor TEXT NOT NULL, PRIMARY KEY(owner,type,local_id));
CREATE INDEX IF NOT EXISTS history_binding_key ON history_bindings(owner,content_key);
CREATE TABLE IF NOT EXISTS history_shadow(owner TEXT, content_key TEXT, payload TEXT NOT NULL,
 PRIMARY KEY(owner,content_key));
CREATE TABLE IF NOT EXISTS history_aliases(owner TEXT, fingerprint TEXT, content_key TEXT NOT NULL,
 descriptor TEXT NOT NULL, PRIMARY KEY(owner,fingerprint));
CREATE TABLE IF NOT EXISTS history_outbox(owner TEXT, content_key TEXT, event_id TEXT NOT NULL,
 base_revision INTEGER NOT NULL, descriptor TEXT NOT NULL, state TEXT NOT NULL,
 PRIMARY KEY(owner,content_key));
CREATE TABLE IF NOT EXISTS history_observed(owner TEXT,type TEXT,local_id TEXT,state TEXT NOT NULL,PRIMARY KEY(owner,type,local_id));
CREATE TABLE IF NOT EXISTS history_detached(owner TEXT, content_key TEXT, payload TEXT NOT NULL, PRIMARY KEY(owner,content_key));
CREATE TABLE IF NOT EXISTS history_conflicts(owner TEXT, content_key TEXT, PRIMARY KEY(owner,content_key));
''';

extension HistoryStore on Db {
  String? get historyOwner => setting('history_owner');
  bool get historyEnabled => setting('history_enabled') == '1';
  int get historyCursor => int.tryParse(setting('history_cursor') ?? '') ?? 0;
  void enableHistory(String owner) {
    if (historyOwner != null && historyOwner != owner) {
      throw StateError(
        'Este histórico está vinculado a outra conta. Entre com a conta original.',
      );
    }
    _db.execute('SAVEPOINT history_enable');
    try {
      setSetting('history_owner', owner);
      setSetting('history_enabled', '1');
      _reconcileHistoryBindings();
      for (final row in _db.select(
        "SELECT type,id FROM progress WHERE type IN ('movie','series')",
      )) {
        _captureHistory(row['type'] as String, row['id'] as String);
      }
      _db.execute('RELEASE history_enable');
    } catch (_) {
      _db.execute('ROLLBACK TO history_enable');
      _db.execute('RELEASE history_enable');
      rethrow;
    }
  }

  void disableHistory() => setSetting('history_enabled', '0');

  void _historyWrite(void Function() write, List<(String, String)> items) {
    _db.execute('SAVEPOINT history_write');
    try {
      write();
      for (final item in items) {
        _captureHistory(item.$1, item.$2);
      }
      _db.execute('RELEASE history_write');
    } catch (_) {
      _db.execute('ROLLBACK TO history_write');
      _db.execute('RELEASE history_write');
      rethrow;
    }
  }

  Map<String, dynamic>? _binding(String type, String id) {
    final owner = historyOwner;
    if (owner == null) return null;
    final rows = _db.select(
      'SELECT * FROM history_bindings WHERE owner=? AND type=? AND local_id=?',
      [owner, type, id],
    );
    if (rows.isNotEmpty) return Map<String, dynamic>.from(rows.first);
    final streams = _db.select('SELECT * FROM streams WHERE type=? AND id=?', [
      type,
      id,
    ]);
    if (streams.isEmpty || !['movie', 'series'].contains(type)) return null;
    final identity = HistoryIdentity.of(_channel(streams.first));
    final alias = _db.select(
      'SELECT content_key FROM history_aliases WHERE owner=? AND fingerprint=?',
      [owner, identity.fingerprint],
    );
    final key = alias.isEmpty
        ? (identity.metadataComplete
              ? identity.key
              : 'unmatched:${historyEventId()}')
        : alias.first['content_key'] as String;
    _db.execute('INSERT INTO history_bindings VALUES(?,?,?,?,?)', [
      owner,
      type,
      id,
      key,
      jsonEncode(identity.toJson()),
    ]);
    return {
      'owner': owner,
      'type': type,
      'local_id': id,
      'content_key': key,
      'descriptor': jsonEncode(identity.toJson()),
    };
  }

  Map<String, dynamic>? _checkpoint(String type, String id) {
    final rows = _db.select(
      'SELECT p.*,s.grp,s.series_name FROM progress p JOIN streams s ON s.type=p.type AND s.id=p.id WHERE p.type=? AND p.id=?',
      [type, id],
    );
    if (rows.isEmpty) return null;
    final r = rows.first;
    final at = r['updated_at'] as int;
    final duration = r['duration_ms'] as int;
    final position = r['position_ms'] as int;
    final hidden = type == 'movie'
        ? _db.select(
            'SELECT 1 FROM continue_hidden WHERE type=? AND id=? AND hidden_at>=?',
            [type, id, at],
          ).isNotEmpty
        : _db.select(
            'SELECT 1 FROM series_hidden WHERE grp=? AND series_name=? AND hidden_at>=?',
            [r['grp'], r['series_name'], at],
          ).isNotEmpty;
    return {
      'position_ms': position,
      'duration_ms': duration,
      'finished': duration > 0 && position / duration > 0.95,
      'hidden': hidden,
      'played_at': at,
    };
  }

  HistoryRecord? historyRecord(String key) {
    final rows = _db.select(
      'SELECT payload FROM history_shadow WHERE owner=? AND content_key=?',
      [historyOwner, key],
    );
    return rows.isEmpty
        ? null
        : HistoryRecord.fromJson(jsonDecode(rows.first['payload'] as String));
  }

  List<HistoryRecord> get historyRecords => _db
      .select('SELECT payload FROM history_shadow WHERE owner=?', [
        historyOwner,
      ])
      .map((r) => HistoryRecord.fromJson(jsonDecode(r['payload'] as String)))
      .where((r) => r.redirect == null)
      .toList();
  List<Map<String, dynamic>> get historyOutbox => _db
      .select('SELECT * FROM history_outbox WHERE owner=?', [historyOwner])
      .map(
        (r) => {
          'event_id': r['event_id'],
          'content_key': r['content_key'],
          'expected_revision': r['base_revision'],
          'descriptor': jsonDecode(r['descriptor'] as String),
          'state': jsonDecode(r['state'] as String),
        },
      )
      .toList();
  List<HistoryRecord> get historyConflicts => _db
      .select('SELECT content_key FROM history_conflicts WHERE owner=?', [
        historyOwner,
      ])
      .map((r) => historyRecord(r['content_key'] as String))
      .whereType<HistoryRecord>()
      .toList();
  String? historyItemKey(Channel item) =>
      _binding(item.type, item.id)?['content_key'] as String?;

  List<Channel> historyItems(String key) => _channels(
    "SELECT $_cols FROM history_bindings b JOIN streams s ON s.type=b.type AND s.id=b.local_id WHERE b.owner=? AND b.content_key=?",
    [historyOwner, key],
  );

  int historyBindingCount(String key) =>
      _db.select(
            'SELECT COUNT(*) AS n FROM history_bindings WHERE owner=? AND content_key=?',
            [historyOwner, key],
          ).first['n']
          as int;

  void beginHistoryPlayback(String type, String id) {
    _reconcileHistoryBindings();
    final binding = _binding(type, id);
    var base = 0;
    if (binding != null) {
      final key = binding['content_key'] as String;
      final shadow = historyRecord(key);
      final pending = _db.select(
        'SELECT * FROM history_outbox WHERE owner=? AND content_key=?',
        [historyOwner, key],
      );
      base = pending.isEmpty
          ? shadow?.revision ?? 0
          : pending.first['base_revision'] as int;
      if (historyEnabled && !_isPlaying(key)) {
        if (pending.isNotEmpty) {
          _applyRecord(
            HistoryRecord(
              key: key,
              identity: HistoryIdentity.fromJson(
                jsonDecode(pending.first['descriptor'] as String),
              ),
              state: Map<String, dynamic>.from(
                jsonDecode(pending.first['state'] as String),
              ),
              revision: base,
            ),
          );
        } else if (shadow != null) {
          _applyRecord(shadow);
        }
      }
    }
    // A new local playback explicitly unhides the title, independently of
    // another device's wall clock. A failed opening restores cached state on exit.
    if (historyOwner != null) {
      if (type == 'movie') {
        _db.execute('DELETE FROM continue_hidden WHERE type=? AND id=?', [
          type,
          id,
        ]);
      }
      if (type == 'series') {
        final rows = _db.select(
          'SELECT grp,series_name FROM streams WHERE type=? AND id=?',
          [type, id],
        );
        if (rows.isNotEmpty) {
          _db.execute(
            'DELETE FROM series_hidden WHERE grp=? AND series_name=?',
            [rows.first['grp'], rows.first['series_name']],
          );
        }
      }
    }
    _historySessions[(type, id)] = base;
  }

  void endHistoryPlayback(String type, String id) {
    _historySessions.remove((type, id));
    if (!historyEnabled) return;
    final binding = _binding(type, id);
    if (binding == null) return;
    final key = binding['content_key'] as String;
    if (_db.select(
      'SELECT 1 FROM history_outbox WHERE owner=? AND content_key=?',
      [historyOwner, key],
    ).isEmpty) {
      final record = historyRecord(key);
      if (record != null) _applyRecord(record);
    }
  }

  bool _isPlaying(String key) => _db
      .select(
        'SELECT type,local_id FROM history_bindings WHERE owner=? AND content_key=?',
        [historyOwner, key],
      )
      .any(
        (r) => _historySessions.containsKey((
          r['type'] as String,
          r['local_id'] as String,
        )),
      );

  void _captureHistory(String type, String id) {
    if (_historyApplying || !historyEnabled) return;
    final binding = _binding(type, id);
    final state = _checkpoint(type, id);
    if (binding == null || state == null) return;
    final observed = _db.select(
      'SELECT state FROM history_observed WHERE owner=? AND type=? AND local_id=?',
      [historyOwner, type, id],
    );
    if (observed.isNotEmpty &&
        _sameHistoryCheckpoint(
          jsonDecode(observed.first['state'] as String),
          state,
        )) {
      return;
    }
    _db.execute(
      'INSERT INTO history_observed VALUES(?,?,?,?) ON CONFLICT(owner,type,local_id) DO UPDATE SET state=excluded.state',
      [historyOwner, type, id, jsonEncode(state)],
    );
    final key = binding['content_key'] as String;
    final pending = _db.select(
      'SELECT base_revision,state FROM history_outbox WHERE owner=? AND content_key=?',
      [historyOwner, key],
    );
    final shadow = historyRecord(key);
    if (pending.isNotEmpty &&
        _sameHistoryCheckpoint(
          jsonDecode(pending.first['state'] as String),
          state,
        )) {
      return;
    }
    if (pending.isEmpty &&
        shadow != null &&
        _sameHistoryCheckpoint(shadow.state, state)) {
      return;
    }
    final base = pending.isNotEmpty
        ? pending.first['base_revision'] as int
        : _historySessions[(type, id)] ?? shadow?.revision ?? 0;
    _db.execute(
      'INSERT INTO history_outbox VALUES(?,?,?,?,?,?) ON CONFLICT(owner,content_key) DO UPDATE SET event_id=excluded.event_id,descriptor=excluded.descriptor,state=excluded.state',
      [
        historyOwner,
        key,
        historyEventId(),
        base,
        binding['descriptor'],
        jsonEncode(state),
      ],
    );
  }

  void _storeRecord(HistoryRecord record) {
    final old = historyRecord(record.key);
    if (old != null && old.revision > record.revision) return;
    _db.execute(
      'INSERT INTO history_shadow VALUES(?,?,?) ON CONFLICT(owner,content_key) DO UPDATE SET payload=excluded.payload',
      [historyOwner, record.key, jsonEncode(record.toJson())],
    );
  }

  List<Channel> historyCandidates(HistoryIdentity identity, String query) {
    if (query.trim().isEmpty) return [];
    if (identity.kind == 'movie') return search('movie', query, limit: 40);
    // Filter episode numbers before limiting, so later seasons are reachable.
    return _channels(
      "SELECT $_cols FROM streams s WHERE s.type='series' AND s.season=? AND s.episode=? AND fold_title(s.series_name) LIKE ? ORDER BY s.rowid LIMIT 40",
      [identity.season, identity.episode, '%${foldTitle(query)}%'],
    );
  }

  void _matchIdentity(HistoryIdentity identity, String key) {
    final learned = historyAliasTarget(identity.fingerprint);
    if (learned != null && learned != key) return;
    if (learned == null && !identity.metadataComplete) return;
    for (final item in historyCandidates(identity, identity.title)) {
      final local = HistoryIdentity.of(item);
      if (local.fingerprint != identity.fingerprint) continue;
      final old = _binding(item.type, item.id);
      if (old == null) continue;
      final oldKey = old['content_key'] as String;
      if (oldKey != key) {
        final pending = _db.select(
          'SELECT * FROM history_outbox WHERE owner=? AND content_key=?',
          [historyOwner, oldKey],
        );
        if (pending.isNotEmpty) {
          final p = pending.first;
          _db.execute(
            'INSERT OR IGNORE INTO history_outbox VALUES(?,?,?,?,?,?)',
            [
              historyOwner,
              key,
              historyEventId(),
              0,
              p['descriptor'],
              p['state'],
            ],
          );
          _db.execute(
            'DELETE FROM history_outbox WHERE owner=? AND content_key=?',
            [historyOwner, oldKey],
          );
        }
        _db.execute(
          'UPDATE history_bindings SET content_key=? WHERE owner=? AND type=? AND local_id=?',
          [key, historyOwner, item.type, item.id],
        );
      }
    }
  }

  bool receiveHistory(
    List<HistoryRecord> records,
    List<Map<String, dynamic>> aliases,
    int cursor,
  ) {
    if (historyOwner == null) return false;
    _db.execute('SAVEPOINT history_pull');
    try {
      _reconcileHistoryBindings();
      final changed = <String>{};
      for (final r in records) {
        if (historyRecord(r.key)?.revision != r.revision) changed.add(r.key);
        _storeRecord(r);
      }
      for (final alias in aliases) {
        final identity = HistoryIdentity.fromJson(
          Map<String, dynamic>.from(alias['descriptor']),
        );
        final encoded = jsonEncode(identity.toJson());
        final existing = _db.select(
          'SELECT content_key,descriptor FROM history_aliases WHERE owner=? AND fingerprint=?',
          [historyOwner, alias['fingerprint']],
        );
        if (existing.isNotEmpty &&
            existing.first['content_key'] == alias['content_key'] &&
            existing.first['descriptor'] == encoded) {
          continue;
        }
        _db.execute(
          'INSERT INTO history_aliases VALUES(?,?,?,?) ON CONFLICT(owner,fingerprint) DO UPDATE SET content_key=excluded.content_key,descriptor=excluded.descriptor',
          [historyOwner, alias['fingerprint'], alias['content_key'], encoded],
        );
        _matchIdentity(identity, alias['content_key']);
        changed.add(alias['content_key']);
      }
      for (final key in changed) {
        final record = historyRecord(key);
        if (record == null || record.redirect != null) continue;
        _matchIdentity(record.identity, record.key);
        if (_db.select(
              'SELECT 1 FROM history_outbox WHERE owner=? AND content_key=?',
              [historyOwner, key],
            ).isEmpty &&
            !_isPlaying(key)) {
          _applyRecord(record);
        }
      }
      if (cursor > historyCursor) setSetting('history_cursor', '$cursor');
      _db.execute('RELEASE history_pull');
      return changed.isNotEmpty;
    } catch (_) {
      _db.execute('ROLLBACK TO history_pull');
      _db.execute('RELEASE history_pull');
      rethrow;
    }
  }

  List<HistoryRecord> get detachedHistory => _db
      .select('SELECT payload FROM history_detached WHERE owner=?', [
        historyOwner,
      ])
      .map((r) => HistoryRecord.fromJson(jsonDecode(r['payload'] as String)))
      .toList();

  void _reconcileHistoryBindings() {
    if (historyOwner == null || _historyApplying) return;
    final bindings = _db.select(
      'SELECT b.type,b.local_id,b.content_key,b.descriptor,s.id,s.name,s.grp,s.logo,s.url FROM history_bindings b JOIN streams s ON s.type=b.type AND s.id=b.local_id WHERE b.owner=?',
      [historyOwner],
    );
    for (final binding in bindings) {
      final identity = HistoryIdentity.of(_channel(binding));
      final old = HistoryIdentity.fromJson(
        jsonDecode(binding['descriptor'] as String),
      );
      if (old.fingerprint == identity.fingerprint) continue;
      final oldKey = binding['content_key'] as String;
      final learned = historyAliasTarget(identity.fingerprint);
      if (learned != oldKey) {
        _db.execute('SAVEPOINT history_detach');
        try {
          final progress = _db.select(
            'SELECT * FROM progress WHERE type=? AND id=?',
            [binding['type'], binding['local_id']],
          );
          if (progress.isNotEmpty) {
            final pending = _db.select(
              'SELECT * FROM history_outbox WHERE owner=? AND content_key=?',
              [historyOwner, oldKey],
            );
            final shadow = historyRecord(oldKey);
            final previous = pending.isEmpty
                ? shadow?.state
                : jsonDecode(pending.first['state'] as String)
                      as Map<String, dynamic>;
            final row = progress.first;
            final position = row['position_ms'] as int,
                duration = row['duration_ms'] as int;
            final checkpoint = {
              'position_ms': position,
              'duration_ms': duration,
              'played_at': row['updated_at'],
              'finished': duration > 0 && position / duration > 0.95,
              'hidden': previous?['hidden'] ?? false,
            };
            final snapshot = HistoryRecord(
              key: oldKey,
              identity: old,
              state: checkpoint,
              revision: shadow?.revision ?? 0,
            );
            _db.execute(
              'INSERT OR REPLACE INTO history_detached VALUES(?,?,?)',
              [historyOwner, oldKey, jsonEncode(snapshot.toJson())],
            );
            _db.execute(
              'INSERT INTO history_outbox VALUES(?,?,?,?,?,?) ON CONFLICT(owner,content_key) DO UPDATE SET event_id=excluded.event_id,state=excluded.state',
              [
                historyOwner,
                oldKey,
                historyEventId(),
                pending.isEmpty
                    ? shadow?.revision ?? 0
                    : pending.first['base_revision'],
                binding['descriptor'],
                jsonEncode(checkpoint),
              ],
            );
            _db.execute('DELETE FROM progress WHERE type=? AND id=?', [
              binding['type'],
              binding['local_id'],
            ]);
            _db.execute('DELETE FROM continue_hidden WHERE type=? AND id=?', [
              binding['type'],
              binding['local_id'],
            ]);
          }
          _db.execute(
            'DELETE FROM history_observed WHERE owner=? AND type=? AND local_id=?',
            [historyOwner, binding['type'], binding['local_id']],
          );
          final key =
              learned ??
              (identity.metadataComplete
                  ? identity.key
                  : 'unmatched:${historyEventId()}');
          _db.execute(
            'UPDATE history_bindings SET content_key=?,descriptor=? WHERE owner=? AND type=? AND local_id=?',
            [
              key,
              jsonEncode(identity.toJson()),
              historyOwner,
              binding['type'],
              binding['local_id'],
            ],
          );
          _db.execute('RELEASE history_detach');
        } catch (_) {
          _db.execute('ROLLBACK TO history_detach');
          _db.execute('RELEASE history_detach');
          rethrow;
        }
      } else {
        _db.execute(
          'UPDATE history_bindings SET descriptor=? WHERE owner=? AND type=? AND local_id=?',
          [
            jsonEncode(identity.toJson()),
            historyOwner,
            binding['type'],
            binding['local_id'],
          ],
        );
      }
    }
  }

  void reapplyHistory() {
    _reconcileHistoryBindings();
    if (!historyEnabled) return;
    for (final alias in _db.select(
      'SELECT * FROM history_aliases WHERE owner=?',
      [historyOwner],
    )) {
      _matchIdentity(
        HistoryIdentity.fromJson(jsonDecode(alias['descriptor'] as String)),
        alias['content_key'] as String,
      );
    }
    for (final record in historyRecords) {
      _matchIdentity(record.identity, record.key);
      if (_db.select(
            'SELECT 1 FROM history_outbox WHERE owner=? AND content_key=?',
            [historyOwner, record.key],
          ).isEmpty &&
          !_isPlaying(record.key)) {
        _applyRecord(record);
      }
    }
  }

  void _applyRecord(HistoryRecord record) {
    if (record.redirect != null) return;
    _historyApplying = true;
    try {
      for (final binding in _db.select(
        'SELECT type,local_id FROM history_bindings WHERE owner=? AND content_key=?',
        [historyOwner, record.key],
      )) {
        final type = binding['type'] as String,
            id = binding['local_id'] as String;
        final at = DateTime.fromMillisecondsSinceEpoch(
          (record.state['played_at'] as num).toInt(),
        );
        saveProgress(type, id, record.positionMs, record.durationMs, at);
        if (type == 'movie') {
          if (record.state['hidden'] == true) {
            hideContinue(type, id, at);
          } else {
            _db.execute('DELETE FROM continue_hidden WHERE type=? AND id=?', [
              type,
              id,
            ]);
          }
        } else {
          final rows = _db.select(
            'SELECT grp,series_name FROM streams WHERE type=? AND id=?',
            [type, id],
          );
          if (rows.isNotEmpty) {
            final r = rows.first;
            // Visibility belongs to the series. Older episode checkpoints
            // must not re-hide a series after a newer episode was resumed.
            final pending = _db.select(
              "SELECT 1 FROM history_outbox o JOIN history_bindings b ON b.owner=o.owner AND b.content_key=o.content_key JOIN streams s ON s.type=b.type AND s.id=b.local_id WHERE o.owner=? AND s.grp=? AND s.series_name=? LIMIT 1",
              [historyOwner, r['grp'], r['series_name']],
            );
            if (pending.isNotEmpty) continue;
            final snapshots =
                _db
                    .select(
                      "SELECT h.payload FROM history_shadow h JOIN history_bindings b ON b.owner=h.owner AND b.content_key=h.content_key JOIN streams s ON s.type=b.type AND s.id=b.local_id WHERE h.owner=? AND s.type='series' AND s.grp=? AND s.series_name=?",
                      [historyOwner, r['grp'], r['series_name']],
                    )
                    .map(
                      (row) => HistoryRecord.fromJson(
                        jsonDecode(row['payload'] as String),
                      ),
                    )
                    .where((row) => row.redirect == null)
                    .toList()
                  ..sort((a, b) => b.revision.compareTo(a.revision));
            if (snapshots.isNotEmpty &&
                snapshots.first.state['hidden'] == true) {
              final last = snapshots
                  .map((row) => (row.state['played_at'] as num).toInt())
                  .reduce((a, b) => a > b ? a : b);
              hideSeries(
                r['grp'] as String,
                r['series_name'] as String,
                DateTime.fromMillisecondsSinceEpoch(last),
              );
            } else {
              _db.execute(
                'DELETE FROM series_hidden WHERE grp=? AND series_name=?',
                [r['grp'], r['series_name']],
              );
            }
          }
        }
      }
    } finally {
      _historyApplying = false;
    }
  }

  void ackHistory(Map<String, dynamic> event, Map<String, dynamic> response) {
    final record = HistoryRecord.fromJson(
      Map<String, dynamic>.from(response['row']),
    );
    _db.execute('SAVEPOINT history_ack');
    try {
      _storeRecord(record);
      final oldKey = event['content_key'] as String;
      if (record.key != oldKey) {
        _db.execute(
          'UPDATE history_bindings SET content_key=? WHERE owner=? AND content_key=?',
          [record.key, historyOwner, oldKey],
        );
        final canonicalPending = _db.select(
          'SELECT 1 FROM history_outbox WHERE owner=? AND content_key=?',
          [historyOwner, record.key],
        );
        if (canonicalPending.isEmpty) {
          _db.execute(
            'UPDATE history_outbox SET content_key=? WHERE owner=? AND content_key=?',
            [record.key, historyOwner, oldKey],
          );
        } else {
          // Both names have been explicitly linked to the same content. Keep
          // the canonical local checkpoint for the conflict decision, without
          // leaving an orphan event that would be resent forever.
          _db.execute(
            'DELETE FROM history_outbox WHERE owner=? AND content_key=?',
            [historyOwner, oldKey],
          );
        }
      }
      if (response['outcome'] == 'conflict') {
        _db.execute('INSERT OR IGNORE INTO history_conflicts VALUES(?,?)', [
          historyOwner,
          record.key,
        ]);
      } else {
        _db.execute(
          'DELETE FROM history_outbox WHERE owner=? AND content_key=? AND event_id=?',
          [historyOwner, record.key, event['event_id']],
        );
        _db.execute(
          'UPDATE history_outbox SET base_revision=? WHERE owner=? AND content_key=? AND base_revision=?',
          [
            record.revision,
            historyOwner,
            record.key,
            event['expected_revision'],
          ],
        );
        for (final binding in _db.select(
          'SELECT type,local_id FROM history_bindings WHERE owner=? AND content_key=?',
          [historyOwner, record.key],
        )) {
          final item = (
            binding['type'] as String,
            binding['local_id'] as String,
          );
          if (_historySessions[item] == event['expected_revision']) {
            _historySessions[item] = record.revision;
          }
        }
      }
      if (response['outcome'] != 'conflict' &&
          _db.select(
            'SELECT 1 FROM history_outbox WHERE owner=? AND content_key=?',
            [historyOwner, record.key],
          ).isEmpty &&
          !_isPlaying(record.key)) {
        _applyRecord(historyRecord(record.key) ?? record);
      }
      _db.execute('RELEASE history_ack');
    } catch (_) {
      _db.execute('ROLLBACK TO history_ack');
      _db.execute('RELEASE history_ack');
      rethrow;
    }
  }

  void resolveHistoryConflict(String key, {required bool useCloud}) {
    if (_isPlaying(key)) {
      throw StateError(
        'Feche a reprodução deste título antes de resolver o conflito.',
      );
    }
    final record = historyRecord(key);
    if (record == null) return;
    _db.execute('SAVEPOINT history_resolve');
    try {
      if (useCloud) {
        _db.execute(
          'DELETE FROM history_outbox WHERE owner=? AND content_key=?',
          [historyOwner, key],
        );
        _applyRecord(record);
      } else {
        _db.execute(
          'UPDATE history_outbox SET event_id=?,base_revision=? WHERE owner=? AND content_key=?',
          [historyEventId(), record.revision, historyOwner, key],
        );
      }
      _db.execute(
        'DELETE FROM history_conflicts WHERE owner=? AND content_key=?',
        [historyOwner, key],
      );
      _db.execute('RELEASE history_resolve');
    } catch (_) {
      _db.execute('ROLLBACK TO history_resolve');
      _db.execute('RELEASE history_resolve');
      rethrow;
    }
  }

  String? historyAliasTarget(String fingerprint) {
    final rows = _db.select(
      'SELECT content_key FROM history_aliases WHERE owner=? AND fingerprint=?',
      [historyOwner, fingerprint],
    );
    return rows.isEmpty ? null : rows.first['content_key'] as String;
  }

  void linkHistoryItem(
    Channel item,
    HistoryRecord record, {
    required bool useCloud,
  }) {
    final old = _binding(item.type, item.id);
    final local = _checkpoint(item.type, item.id);
    final identity = HistoryIdentity.of(item);
    _db.execute('SAVEPOINT history_link');
    try {
      _storeRecord(record);
      _db.execute(
        'INSERT INTO history_aliases VALUES(?,?,?,?) ON CONFLICT(owner,fingerprint) DO UPDATE SET content_key=excluded.content_key,descriptor=excluded.descriptor',
        [
          historyOwner,
          identity.fingerprint,
          record.key,
          jsonEncode(identity.toJson()),
        ],
      );
      if (old != null) {
        _db.execute(
          'DELETE FROM history_outbox WHERE owner=? AND content_key=?',
          [historyOwner, old['content_key']],
        );
      }
      _db.execute(
        'DELETE FROM history_conflicts WHERE owner=? AND content_key IN (?,?)',
        [historyOwner, record.key, old?['content_key'] ?? record.key],
      );
      _matchIdentity(identity, record.key);
      if (useCloud || local == null) {
        _applyRecord(record);
      } else {
        _db.execute(
          'INSERT OR REPLACE INTO history_outbox VALUES(?,?,?,?,?,?)',
          [
            historyOwner,
            record.key,
            historyEventId(),
            record.revision,
            jsonEncode(record.identity.toJson()),
            jsonEncode(local),
          ],
        );
      }
      _db.execute('RELEASE history_link');
    } catch (_) {
      _db.execute('ROLLBACK TO history_link');
      _db.execute('RELEASE history_link');
      rethrow;
    }
  }
}

bool _sameHistoryCheckpoint(Map<String, dynamic> a, Map<String, dynamic> b) => [
  'position_ms',
  'duration_ms',
  'finished',
  'hidden',
].every((field) => a[field] == b[field]);
