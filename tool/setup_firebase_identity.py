#!/usr/bin/env python3
"""One-time Google Cloud Shell setup for Musicians. No keys or Firebase deployments."""
import json
import subprocess
import sys
import time

PROJECT = 'musiciansapp-35f70'
NUMBER = '674065132924'
POOL = 'musicians-github'
PROVIDER = 'musicians-main'
ACCOUNT = 'musicians-release'
EMAIL = f'{ACCOUNT}@{PROJECT}.iam.gserviceaccount.com'
MEMBER = 'serviceAccount:' + EMAIL
ROLE = 'musiciansFirebaseRelease'
MARKER = 'MusiciansFlutter GitHub Actions 1255502374'
ISSUER = 'https://token.actions.githubusercontent.com'
SUBJECT = f'principal://iam.googleapis.com/projects/{NUMBER}/locations/global/workloadIdentityPools/{POOL}/subject/1255502374'
RUNTIME = [f'{NUMBER}-compute@developer.gserviceaccount.com', f'{PROJECT}@appspot.gserviceaccount.com']
PARENT = 'Drakblod/MusiciansFlutter/.github/workflows/deploy.yml@refs/heads/main'
WORKFLOW = 'Drakblod/MusiciansFlutter/.github/workflows/firebase.yml@refs/heads/main'
CONDITION = (
    "assertion.repository_id == '1255502374' && assertion.repository_owner_id == '150568911' && "
    "assertion.actor_id == '150568911' && assertion.ref == 'refs/heads/main' && "
    f"((assertion.event_name == 'workflow_dispatch' && assertion.workflow_ref == '{WORKFLOW}') || "
    f"(assertion.event_name == 'push' && assertion.workflow_ref == '{PARENT}' && "
    f"assertion.job_workflow_ref == '{WORKFLOW}'))"
)
PERMISSIONS = [
    'firebase.projects.get', 'firebasedatabase.instances.get', 'firebasedatabase.instances.list',
    'firebasedatabase.instances.update', 'resourcemanager.projects.get',
    'resourcemanager.projects.getIamPolicy', 'run.services.get', 'run.services.list',
    'serviceusage.services.get', 'serviceusage.services.list', 'serviceusage.services.use',
]
POOLS = ['iam', 'workload-identity-pools']
PROVIDERS = [*POOLS, 'providers']
POOL_ARGS = ['--location=global', '--workload-identity-pool=' + POOL]


def require(ok, message):
    if not ok:
        raise SystemExit(message)


def gcloud(*args, optional=False):
    result = subprocess.run(['gcloud', *args, '--project=' + PROJECT, '--quiet', '--format=json'],
                            text=True, capture_output=True)
    if result.returncode:
        if optional and ('NOT_FOUND' in result.stderr or 'does not exist' in result.stderr):
            return None
        raise SystemExit(result.stderr.strip())
    return json.loads(result.stdout) if result.stdout.strip() else {}


def setup():
    require(str(gcloud('projects', 'describe', PROJECT)['projectNumber']) == NUMBER,
            'Wrong project number. No changes made.')
    print('Setting up GitHub Actions for ' + PROJECT + ' only.')
    gcloud('services', 'enable', 'iam.googleapis.com', 'iamcredentials.googleapis.com', 'sts.googleapis.com')
    for account in RUNTIME:
        row = gcloud('iam', 'service-accounts', 'describe', account)
        require(not row.get('disabled'), 'Disabled runtime identity: ' + account)
    gcloud('secrets', 'describe', 'GOOGLE_PLACES_API_KEY')
    pool = gcloud(*POOLS, 'describe', POOL, '--location=global', optional=True)
    if pool is None:
        gcloud(*POOLS, 'create', POOL, '--location=global', '--description=' + MARKER)
    else:
        require(pool.get('description') == MARKER and pool.get('state') == 'ACTIVE'
                and not pool.get('disabled'), 'Unexpected existing pool. No access granted.')
    others = gcloud(*PROVIDERS, 'list', *POOL_ARGS)
    require(all(row['name'].endswith('/providers/' + PROVIDER) for row in others),
            'Pool must not be shared with another provider.')
    provider = gcloud(*PROVIDERS, 'describe', PROVIDER, *POOL_ARGS, optional=True)
    if provider is None:
        gcloud(*PROVIDERS, 'create-oidc', PROVIDER, *POOL_ARGS, '--issuer-uri=' + ISSUER,
               '--attribute-mapping=google.subject=assertion.repository_id',
               '--attribute-condition=' + CONDITION)
    provider = gcloud(*PROVIDERS, 'describe', PROVIDER, *POOL_ARGS)
    require(provider.get('attributeCondition') == CONDITION
            and provider.get('attributeMapping') == {'google.subject': 'assertion.repository_id'}
            and provider.get('oidc', {}).get('issuerUri') == ISSUER
            and not provider['oidc'].get('allowedAudiences') and not provider['oidc'].get('jwksJson')
            and provider.get('state') == 'ACTIVE' and not provider.get('disabled'),
            'Unexpected provider configuration. Inspect it before granting access.')
    existing = gcloud('iam', 'service-accounts', 'describe', EMAIL, optional=True)
    if existing is None:
        gcloud('iam', 'service-accounts', 'create', ACCOUNT, '--display-name=' + MARKER)
        time.sleep(8)
    else:
        require(existing.get('displayName') == MARKER and not existing.get('disabled'),
                'Refusing to reuse another service account.')
    role = gcloud('iam', 'roles', 'describe', ROLE, optional=True)
    if role is None:
        gcloud('iam', 'roles', 'create', ROLE, '--title=' + MARKER,
               '--permissions=' + ','.join(PERMISSIONS), '--stage=GA')
    else:
        require(role.get('title') == MARKER and not role.get('deleted')
                and set(role.get('includedPermissions', [])) == set(PERMISSIONS),
                'Unexpected permissions on existing custom role.')
    print('Granting function and RTDB rule release access.')
    for role_name in ['roles/cloudfunctions.developer', f'projects/{PROJECT}/roles/{ROLE}']:
        gcloud('projects', 'add-iam-policy-binding', PROJECT, '--member=' + MEMBER,
               '--role=' + role_name, '--condition=None')
    for account in RUNTIME:
        gcloud('iam', 'service-accounts', 'add-iam-policy-binding', account,
               '--member=' + MEMBER, '--role=roles/iam.serviceAccountUser', '--condition=None')
    # The deployer can inspect this secret's version metadata, not read its value.
    gcloud('secrets', 'add-iam-policy-binding', 'GOOGLE_PLACES_API_KEY', '--member=' + MEMBER,
           '--role=roles/secretmanager.viewer', '--condition=None')
    # This is the only external principal. Grant federation last.
    gcloud('iam', 'service-accounts', 'add-iam-policy-binding', EMAIL,
           '--member=' + SUBJECT, '--role=roles/iam.workloadIdentityUser', '--condition=None')
    print('Federation configured. Run Firebase / check on main. No app or rules were deployed.')


if __name__ == '__main__':
    require(sys.argv[1:] == ['--configure', PROJECT], 'Usage: python3 setup.py --configure ' + PROJECT)
    setup()
