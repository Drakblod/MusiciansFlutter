import json
import os
import unittest
from unittest.mock import patch
import firebase_release as release
import setup_firebase_identity as identity


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        self.sha = 'a' * 40
        self.dbs = [dict(name=release.INSTANCE, location='europe-west1', type='DEFAULT_DATABASE', state='ACTIVE')]
        self.functions = []
        for name in (*release.READERS, *release.PUBLISHERS):
            v1 = name in ('checkEventReminders', 'onBandEventCreated')
            region = 'us-central1' if name == 'checkEventReminders' else 'europe-west1'
            self.functions.append(dict(id=name, project='musiciansapp-35f70', region=region,
                                       runtime='nodejs22', platform='gcfv1' if v1 else 'gcfv2',
                                       serviceAccount=release.APPENGINE if v1 else release.COMPUTE))

            if name == release.AUDIO_ALERT:
                self.functions[-1]['eventTrigger'] = {'eventType': 'google.firebase.database.ref.v1.created'}
            if name in ('checkEventReminders', 'checkShortRsvpReminders'):
                self.functions[-1].update(scheduleTrigger={}, uri='https://example.invalid/' + name)

    def test_only_the_new_audio_trigger_can_be_missing_before_deploy(self):
        before = [row for row in self.functions if row['id'] != release.AUDIO_ALERT]
        release.check_targets(before, self.dbs, allow_new_audio_trigger=True)
        with self.assertRaises(SystemExit):
            release.check_targets(before, self.dbs)
        with self.assertRaises(SystemExit):
            release.check_targets([r for r in before if r['id'] != 'userSafety'], self.dbs,
                                  allow_new_audio_trigger=True)
        for row in self.functions:
            if row['id'] == release.AUDIO_ALERT:
                row['eventTrigger'] = {'eventType': 'other'}
        with self.assertRaises(SystemExit):
            release.check_targets(self.functions, self.dbs, allow_new_audio_trigger=True)

    def test_existing_schedulers_required(self):
        self.assertEqual(release.check_targets(self.functions, self.dbs), self.functions[-1])
        for rows in [self.functions[:-1], self.functions + [self.functions[-1]],
                     [*self.functions[:-1], dict(self.functions[-1], region='us-central1')]]:
            with self.assertRaises(SystemExit):
                release.check_targets(rows, self.dbs)
        with self.assertRaises(SystemExit):
            release.check_targets(self.functions[1:], self.dbs)

    @patch('builtins.print')
    @patch('firebase_release.subprocess.run')
    def test_job_verification(self, run, _output):
        short = self.functions[-1]
        job = dict(state='ENABLED', schedule='* * * * *', uri=short['uri'])
        run.return_value.stdout = 'null'
        with self.assertRaises(SystemExit):
            release.check_scheduler(short)
        run.return_value.stdout = json.dumps(job)
        release.check_scheduler(short)
        for key in ['uri', 'schedule', 'state']:
            run.return_value.stdout = json.dumps({**job, key:'other'})
            with self.assertRaises(SystemExit):
                release.check_scheduler(short)

    def test_explicit_deployment(self):
        self.assertEqual(release.commands('check', self.sha, self.sha), [])
        for mode, value in [('apply', self.sha), ('deploy', ''), ('deploy', 'b' * 40)]:
            with self.assertRaises(SystemExit):
                release.commands(mode, self.sha, value)
        stages = release.commands('deploy', self.sha, self.sha)
        self.assertEqual(stages, [
            'functions:listNotificationFeed,functions:resolveNotification,'
            'functions:markFeatureNotificationsRead,functions:resolveMapAddress,functions:onAudioReportCreated',
            'functions:publishSubRequestGroup,functions:storageMedia,functions:userSafety,'
            'functions:onBandEventCreated,functions:triggerEventReminder,'
            'functions:checkEventReminders,functions:checkShortRsvpReminders',
        ])

    def test_wrong_targets_fail_closed(self):
        release.check_targets(self.functions, self.dbs)
        for rows, dbs in [(self.functions, []), (self.functions[1:], self.dbs),
                          (self.functions * 2, self.dbs)]:
            with self.assertRaises(SystemExit):
                release.check_targets(rows, dbs)
        for key in ['serviceAccount', 'platform', 'region', 'runtime', 'project']:
            with self.subTest(key=key), self.assertRaises(SystemExit):
                release.check_targets([{**self.functions[0], key: 'other'}, *self.functions[1:]], self.dbs)

    @patch('builtins.print')
    @patch('firebase_release.check_scheduler')
    def test_check_never_deploys_and_failure_stops_release(self, scheduler, _output):
        env = dict(GITHUB_ACTIONS='true', GITHUB_REF='refs/heads/main',
                   GITHUB_REPOSITORY_ID='1255502374', GITHUB_ACTOR_ID='150568911',
                   GOOGLE_APPLICATION_CREDENTIALS='fixture', GITHUB_SHA=self.sha,
                   RELEASE_MODE='check', CONFIRM_SHA=self.sha)
        with patch.dict(os.environ, env, clear=True), patch.object(release, 'current_main') as tip, \
                patch.object(release, 'inventory', side_effect=[self.dbs, self.functions] * 2), \
                patch.object(release.subprocess, 'run') as run:
            release.main()
            run.assert_not_called()
            scheduler.assert_called_once_with(self.functions[-1])
            os.environ['RELEASE_MODE'] = 'deploy'
            tip.side_effect = [None, None, SystemExit('main moved')]
            with self.assertRaises(SystemExit):
                release.main()
            run.assert_called_once()
            self.assertNotIn('--force', run.call_args.args[0])

    def test_identity_matches_workflows(self):
        workflow = (release.ROOT / '.github/workflows/firebase.yml').read_text()
        self.assertIn(identity.EMAIL, workflow)
        self.assertIn(f'projects/{identity.NUMBER}/locations/global/workloadIdentityPools/'
                      f'{identity.POOL}/providers/{identity.PROVIDER}', workflow)
        self.assertIn(identity.WORKFLOW, identity.CONDITION)
        self.assertIn(identity.PARENT, identity.CONDITION)
        self.assertIn("assertion.actor_id == '150568911'", identity.CONDITION)
        self.assertIn("assertion.ref == 'refs/heads/main'", identity.CONDITION)
        self.assertNotIn('secretmanager.versions.access', identity.PERMISSIONS)

    def test_setup_refuses_unrelated_project_or_pool(self):
        with patch.object(identity, 'gcloud', return_value={'projectNumber': 'wrong'}) as call:
            with self.assertRaises(SystemExit):
                identity.setup()
            call.assert_called_once_with('projects', 'describe', release.PROJECT)
        with patch.object(identity, 'gcloud', side_effect=[
                {'projectNumber':identity.NUMBER}, {}, {}, {}, {}, {'description':'other'}
        ]) as call, patch('builtins.print'):
            with self.assertRaises(SystemExit):
                identity.setup()
            self.assertNotIn('add-iam-policy-binding', str(call.call_args_list))

    def test_setup_only_grants_federation_after_checking_provider(self):
        provider = dict(attributeCondition=identity.CONDITION,
                        attributeMapping={'google.subject': 'assertion.repository_id'},
                        oidc={'issuerUri': identity.ISSUER}, state='ACTIVE')
        def fake(*args, **kwargs):
            if args[:2] == ('projects', 'describe'):
                return {'projectNumber': identity.NUMBER}
            if 'list' in args:
                return []
            if 'providers' in args and 'describe' in args and not kwargs.get('optional'):
                return provider
            return None if kwargs.get('optional') else {}
        with patch.object(identity, 'gcloud', side_effect=fake) as call, \
                patch('time.sleep'), patch('builtins.print'):
            identity.setup()
            self.assertIn('--member=' + identity.SUBJECT, call.call_args.args)
            self.assertIn('--role=roles/iam.workloadIdentityUser', call.call_args.args)
            self.assertNotIn('roles/owner', str(call.call_args_list))
            self.assertNotIn('roles/editor', str(call.call_args_list))
            call.reset_mock()
            provider['attributeCondition'] = 'true'
            with self.assertRaises(SystemExit):
                identity.setup()
            self.assertNotIn('add-iam-policy-binding', str(call.call_args_list))


if __name__ == '__main__':
    unittest.main()
