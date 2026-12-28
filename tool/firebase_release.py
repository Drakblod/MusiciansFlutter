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
# The web client checks storageMedia for support, so release it last.
FUNCTIONS = (
    'resolveMapAddress', 'onCatalogueUserWritten', 'onCatalogueBandWritten',
    'publishSubRequestGroup', 'revokeSubstituteAssignment',
    'onPublicEventWritten', 'userSafety',
)
LAST = ('storageMedia',)
TARGETS = (FUNCTIONS, 'database', LAST)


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


def check_targets(functions, databases):
    require(any(db['name'] == INSTANCE and db['location'] == REGION
                and db['type'].lower() == 'default_database' and db['state'].lower() == 'active'
                for db in databases), 'Wrong or unavailable default database')
    for name in FUNCTIONS + LAST:
        rows = [f for f in functions if f['id'] == name]
        require(len(rows) == 1, 'Expected one existing function: ' + name)
        row = rows[0]
        v1 = name == 'onPublicEventWritten'
        require(row.get('region') == REGION and row.get('project') == PROJECT
                and row.get('platform') == ('gcfv1' if v1 else 'gcfv2')
                and row.get('serviceAccount') == (APPENGINE if v1 else COMPUTE)
                and row.get('runtime') == 'nodejs22',
                'Check region, project, generation, runtime and service account for ' + name)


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
    check_targets(inventory('functions:list'), inventory('database:instances:list'))
    print('Verified existing Musicians targets in', REGION, 'at', sha, flush=True)
    if not stages:
        print('Read-only checks complete. No deploy performed.')
        return
    for target in stages:
        current_main(sha)
        print('Deploying', target, flush=True)
        subprocess.run(['firebase', 'deploy', '--project', PROJECT, '--non-interactive',
                        '--only', target], check=True)
    check_targets(inventory('functions:list'), inventory('database:instances:list'))


if __name__ == '__main__':
    main()
