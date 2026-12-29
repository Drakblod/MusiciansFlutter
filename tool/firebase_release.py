"""Reviewed Musicians Firebase targets. Change this plan in Git before the next release."""
import json
import os
from pathlib import Path
import subprocess

PROJECT = 'musiciansapp-35f70'
REGION = 'europe-west1'
INSTANCE = PROJECT + '-default-rtdb'
ROOT = Path(__file__).resolve().parents[1]
COMPUTE = '674065132924-compute@developer.gserviceaccount.com'
APPENGINE = PROJECT + '@appspot.gserviceaccount.com'
SHORT = 'checkShortRsvpReminders'
HOURLY = 'checkEventReminders'
FIRST_GEN = {HOURLY, 'onBandEventCreated', 'onEventResponseChanged'}
READERS = (
    'onBandEventCreated', 'onBandEventReadModelWritten', 'onEventResponseChanged',
    'onBandMemberWritten', 'onCatalogueBandWritten', 'listNotificationFeed',
    'resolveNotification', 'triggerEventReminder', HOURLY,
)
WRITER = 'mutateBandEvent'
# No new short event can be queued until the worker and readers are ready.
TARGETS = ('database', (SHORT,), READERS, (WRITER,))


def require(ok, message):
    if not ok:
        raise SystemExit(message)


def commands(mode, sha, confirm):
    require(mode in ('check', 'deploy'), 'Unknown release mode')
    require(len(sha) == 40 and all(c in '0123456789abcdef' for c in sha), 'Invalid release SHA')
    if mode == 'check':
        return []
    require(sha == confirm, 'Confirm the exact current main commit before deployment')
    config = json.loads((ROOT / 'firebase.json').read_text())
    require(config.get('database') == {'rules': 'database.rules.json'}, 'Unexpected RTDB configuration')
    require(json.loads((ROOT / '.firebaserc').read_text())['projects']['default'] == PROJECT,
            'Unexpected Firebase project')
    json.loads((ROOT / 'database.rules.json').read_text())
    return [group if group == 'database' else ','.join('functions:' + name for name in group)
            for group in TARGETS]


def check_targets(functions, databases, *, allow_new=False):
    require(any(db['name'] == INSTANCE and db['location'] == REGION
                and db['type'].lower() == 'default_database' and db['state'].lower() == 'active'
                for db in databases), 'Wrong or unavailable default database')
    short = None
    for name in (*READERS, WRITER, SHORT):
        rows = [f for f in functions if f['id'] == name]
        if name == SHORT and not rows and allow_new:
            continue
        require(len(rows) == 1, 'Expected one function: ' + name)
        row = rows[0]
        v1 = name in FIRST_GEN
        region = 'us-central1' if name == HOURLY else REGION
        require(row.get('region') == region and row.get('project') == PROJECT
                and row.get('platform') == ('gcfv1' if v1 else 'gcfv2')
                and row.get('serviceAccount') == (APPENGINE if v1 else COMPUTE)
                and row.get('runtime') == 'nodejs22',
                'Check region, project, generation, runtime and service account for ' + name)
        if name in (SHORT, HOURLY):
            require('scheduleTrigger' in row, 'Expected a scheduled function: ' + name)
        if name == SHORT:
            short = row
    return short


def check_scheduler(short):
    # A missing job is safe only when the function is also new. Fail closed
    # on an orphan, a paused job or a target belonging to another service.
    result = subprocess.run(['node', 'tool/check_rsvp_scheduler.js'],
                            stdout=subprocess.PIPE, text=True, check=True)
    job = json.loads(result.stdout)
    if short is None:
        require(job is None, 'Existing minute job without a matching function')
        print('New minute job required in', REGION, flush=True)
        return
    require(job and job.get('state') == 'ENABLED' and job.get('schedule') == '* * * * *'
            and short.get('uri') and job.get('uri') == short['uri'],
            'Minute job missing, disabled or pointing to an unexpected service')
    print('Verified enabled minute job and target in', REGION, flush=True)


def current_main(sha):
    head = subprocess.check_output(['git', 'rev-parse', 'HEAD'], text=True).strip()
    remote = subprocess.check_output(['git', 'ls-remote', '--exit-code',
                                      'origin', 'refs/heads/main'], text=True).split()[0]
    require(head == remote == sha, 'main moved or checkout is stale')


def inventory(command):
    # A CLI inventory may contain runtime configuration. Never echo it or save it as an artifact.
    result = subprocess.run(['firebase', command, '--project', PROJECT, '--non-interactive', '--json'],
                            stdout=subprocess.PIPE, text=True)
    require(result.returncode == 0, 'Firebase access check failed: ' + command)
    data = json.loads(result.stdout)
    require(data['status'] == 'success' and isinstance(data['result'], list), 'Unexpected CLI result')
    return data['result']


def main():
    os.chdir(ROOT)
    env = os.environ
    require(env.get('GITHUB_ACTIONS') == 'true' and env.get('GITHUB_REF') == 'refs/heads/main'
            and env.get('GITHUB_REPOSITORY_ID') == '1255502374' and env.get('GITHUB_ACTOR_ID') == '150568911',
            'Run from the authorized Musicians main workflow')
    require(env.get('GOOGLE_APPLICATION_CREDENTIALS') and not env.get('FIREBASE_TOKEN'),
            'Expected federated credentials')
    sha = env['GITHUB_SHA']
    stages = commands(env['RELEASE_MODE'], sha, env.get('CONFIRM_SHA'))
    current_main(sha)
    databases = inventory('database:instances:list')
    short = check_targets(inventory('functions:list'), databases, allow_new=True)
    check_scheduler(short)
    print('Verified Musicians release targets at', sha, flush=True)
    if not stages:
        print('Read-only checks complete. No deploy performed.')
        return
    for target in stages:
        current_main(sha)
        print('Deploying', target, flush=True)
        subprocess.run(['firebase', 'deploy', '--project', PROJECT, '--non-interactive',
                        '--only', target], check=True)
        if target == 'functions:' + SHORT:
            check_scheduler(check_targets(inventory('functions:list'), databases))
    current_main(sha)
    check_scheduler(check_targets(inventory('functions:list'), inventory('database:instances:list')))
    print('Verified RSVP backend at', sha, flush=True)


if __name__ == '__main__':
    main()
