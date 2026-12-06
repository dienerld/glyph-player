"""Deploy/verify Glyph history RPCs using disposable users, without sending mail.

Secrets are read only from --token-file and from the Management API in memory.
Only the public client configuration is saved outside the repository.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import secrets
import subprocess
import tempfile
import urllib.error
import urllib.request
import uuid

parser = argparse.ArgumentParser()
parser.add_argument('--token-file', required=True)
parser.add_argument('--project', required=True)
parser.add_argument('--deploy', action='store_true')
parser.add_argument('--build-config')
parser.add_argument('--smtp-token-file')
parser.add_argument('--sender')
parser.add_argument('--live-flutter')
args = parser.parse_args()
token = Path(args.token_file).read_text().strip()
base = f'https://{args.project}.supabase.co'
management = f'https://api.supabase.com/v1/projects/{args.project}'


def request(url, body=None, headers=None, method=None, allowed=(200, 201, 204)):
    req = urllib.request.Request(url, data=None if body is None else json.dumps(body).encode(),
        headers={'Content-Type': 'application/json', **(headers or {})}, method=method)
    try:
        with urllib.request.urlopen(req, timeout=45) as response:
            data = response.read()
            return json.loads(data) if data else None
    except urllib.error.HTTPError as error:
        if error.code in allowed:
            return None
        # Never print response bodies: authentication responses may contain secrets.
        raise RuntimeError(f'HTTP {error.code} during {req.get_method()} {req.selector.split("?")[0]}') from None


def manage(path, body=None, method=None):
    return request(management + path, body, {'Authorization': 'Bearer ' + token}, method)


if args.deploy:
    migration = Path(__file__).resolve().parents[1] / 'supabase/migrations/202612060001_history.sql'
    manage('/database/query', {'query': 'begin;\n' + migration.read_text() + '\ncommit;'})
    if args.smtp_token_file:
        if not args.sender:
            raise RuntimeError('--sender is required with SMTP configuration')
        smtp_key = Path(args.smtp_token_file).read_text().strip()
        manage('/config/auth', {'smtp_host': 'smtp.resend.com', 'smtp_port': '465',
            'smtp_user': 'resend', 'smtp_pass': smtp_key,
            'smtp_admin_email': args.sender, 'smtp_sender_name': 'Glyph Player'}, 'PATCH')
    # OTP is entered in the app, avoiding desktop callback/deep-link dependency.
    manage('/config/auth', {
        'mailer_templates_magic_link_content': '<h2>Glyph Player</h2><p>Seu código de acesso: <strong>{{ .Token }}</strong></p>',
        'mailer_templates_confirmation_content': '<h2>Glyph Player</h2><p>Seu código de acesso: <strong>{{ .Token }}</strong></p>',
    }, 'PATCH')
    print('Migration and OTP templates applied')

keys = manage('/api-keys')
public = next(k['api_key'] for k in keys if k['name'] == 'anon')
admin = next(k['api_key'] for k in keys if k['name'] == 'service_role')
admin_headers = {'apikey': admin, 'Authorization': 'Bearer ' + admin}
created = []
sessions = []


def login():
    email = f'glyph-sync-{uuid.uuid4().hex}@example.invalid'
    password = secrets.token_urlsafe(32)
    user = request(base + '/auth/v1/admin/users', {'email': email, 'password': password, 'email_confirm': True}, admin_headers)
    created.append(user['id'])
    generated = request(base + '/auth/v1/admin/generate_link', {'type': 'magiclink', 'email': email}, admin_headers)
    auth = request(base + '/auth/v1/verify', {'email': email, 'token': generated['email_otp'], 'type': 'email'}, {'apikey': public})
    sessions.append(auth)
    return {'apikey': public, 'Authorization': 'Bearer ' + auth['access_token']}


def rpc(headers, name, data):
    return request(base + '/rest/v1/rpc/' + name, data, headers)


def fingerprint(name, year=2020):
    raw = json.dumps(['movie', name.lower(), year, 0, 0], separators=(',', ':'), ensure_ascii=False)
    return 'title:' + hashlib.sha256(raw.encode()).hexdigest()


try:
    a, b = login(), login()
    key = fingerprint('Example')
    descriptor = {'kind': 'movie', 'title': 'Example', 'year': 2020, 'season': 0, 'episode': 0}
    state = {'position_ms': 50000, 'duration_ms': 100000, 'played_at': 1000, 'finished': False, 'hidden': False}
    event = {'p_event_id': str(uuid.uuid4()), 'p_content_key': key, 'p_expected_revision': 0,
        'p_descriptor': descriptor, 'p_state': state, 'p_fingerprint': key, 'p_can_match': True}
    first = rpc(a, 'glyph_push', event)
    assert first['outcome'] == 'applied' and first['row']['revision'] == 1
    duplicate = rpc(a, 'glyph_push', {**event, 'p_state': {**state, 'position_ms': 90000}})
    assert duplicate == first, 'retry is not idempotent'
    assert rpc(b, 'glyph_pull', {'p_after': 0})['items'] == [], 'cross-account disclosure'
    conflict = rpc(a, 'glyph_push', {**event, 'p_event_id': str(uuid.uuid4())})
    assert conflict['outcome'] == 'conflict' and conflict['row']['state']['position_ms'] == 50000
    replay = rpc(a, 'glyph_push', {**event, 'p_event_id': str(uuid.uuid4()), 'p_expected_revision': 1,
        'p_state': {**state, 'position_ms': 20000}})
    assert replay['row']['state']['position_ms'] == 20000, 'backward seek was discarded'
    alias = fingerprint('Renamed Example')
    renamed = {**descriptor, 'title': 'Renamed Example'}
    linked = rpc(a, 'glyph_link', {'p_fingerprint': alias, 'p_target': key, 'p_descriptor': renamed, 'p_expected': alias})
    matched = rpc(a, 'glyph_push', {**event, 'p_event_id': str(uuid.uuid4()), 'p_content_key': alias,
        'p_fingerprint': alias, 'p_descriptor': renamed, 'p_expected_revision': linked['revision']})
    assert matched['row']['content_key'] == key, 'alias not reused'
    assert len(rpc(a, 'glyph_pull', {'p_after': 0})['aliases']) == 2
    assert rpc(b, 'glyph_push', event)['row']['revision'] == 1, 'accounts share revision/state'
    unknown_key = 'unmatched:' + str(uuid.uuid4())
    unknown_alias = fingerprint('Unknown', 0)
    unknown_descriptor = {**descriptor, 'title': 'Unknown', 'year': 0}
    rpc(a, 'glyph_push', {**event, 'p_event_id': str(uuid.uuid4()), 'p_content_key': unknown_key,
        'p_descriptor': unknown_descriptor, 'p_fingerprint': unknown_alias, 'p_can_match': False})
    assert all(row['fingerprint'] != unknown_alias for row in rpc(a, 'glyph_pull', {'p_after': 0})['aliases'])
    canonical = rpc(a, 'glyph_link', {'p_fingerprint': unknown_alias, 'p_target': 'tmdb:movie:42',
        'p_descriptor': {**unknown_descriptor, 'tmdb_id': 42}, 'p_expected': unknown_alias, 'p_source_key': unknown_key})
    assert canonical['state']['position_ms'] == state['position_ms']
    retired = next(row for row in rpc(a, 'glyph_pull', {'p_after': 0})['items'] if row['content_key'] == unknown_key)
    assert retired['redirect_to'] == 'tmdb:movie:42', 'unconfirmed fallback was not retired'

    for headers, path, body in [
        ({'apikey': public}, '/rest/v1/rpc/glyph_pull', {'p_after': 0}),
        (a, '/rest/v1/glyph_history?select=*', None),
        (a, '/rest/v1/rpc/glyph_push', {**event, 'p_event_id': str(uuid.uuid4()), 'p_descriptor': {**descriptor, 'url': 'must-not-be-accepted'}}),
    ]:
        try:
            request(base + path, body, headers)
        except RuntimeError as error:
            assert str(error).startswith(('HTTP 400 ', 'HTTP 401 ', 'HTTP 403 ')), 'Unexpected server failure during permission check'
        else:
            raise AssertionError('An unauthorized request/payload was accepted')
    print('PASS: real Auth, RPCs, isolated users, idempotency, stale revisions, replay, learned aliases, secret-field rejection', flush=True)
    if args.live_flutter:
        with tempfile.TemporaryDirectory(prefix='glyph-live-session-') as temporary:
            session_file = Path(temporary) / 'session.json'
            descriptor = os.open(session_file, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
            with os.fdopen(descriptor, 'w') as file:
                json.dump({'SUPABASE_URL': base, 'SUPABASE_PUBLISHABLE_KEY': public, 'session': sessions[0]}, file)
            subprocess.run([args.live_flutter, 'test', '--no-pub',
                f'--dart-define=GLYPH_SYNC_LIVE_SESSION={session_file}',
                'test/integration/history_live_test.dart'], check=True)

finally:
    for user_id in created:
        request(base + '/auth/v1/admin/users/' + user_id, headers=admin_headers, method='DELETE')
    print(f'Disposable users removed: {len(created)}')

if args.build_config:
    destination = Path(args.build_config).expanduser().resolve()
    workspace = Path(__file__).resolve().parents[1]
    if destination.is_relative_to(workspace):
        raise RuntimeError('Client build configuration must stay outside the repository')
    destination.parent.mkdir(parents=True, exist_ok=True)
    descriptor = os.open(destination, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(descriptor, 'w') as file:
        json.dump({'SUPABASE_URL': base, 'SUPABASE_PUBLISHABLE_KEY': public}, file)
    print('Public client build configuration saved outside the repository')
config = manage('/config/auth')
print('Custom SMTP configured:', bool(config.get('smtp_host')))
