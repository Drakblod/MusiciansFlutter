# Firebase releases for Musicians

Only the Drakblod account (150568911) can trigger the federated release from main in Drakblod/MusiciansFlutter (1255502374). The target is musiciansapp-35f70 (674065132924). No GitHub secret, Firebase login token or service-account key is needed for this connection.

## Connect once

Use an authorized administrator's Google Cloud Shell for musiciansapp-35f70. Review the exact release commit before granting access. In a checkout of that commit, run `python3 tool/setup_firebase_identity.py --configure musiciansapp-35f70`.

The script enables IAM, IAM Credentials and STS, then creates the dedicated musicians-github pool, musicians-main provider and musicians-release service account. It checks the workflow, owner, actor, repo and ref. It grants the deployer Cloud Functions Developer and a project role for RTDB updates and inventory. The deployer gets Service Account User on the two existing runtime identities and Secret Manager Viewer on GOOGLE_PLACES_API_KEY. Treat permission to deploy code as privileged access to the resources those runtimes can use. Protect main and review changes to both workflows, the release tooling and Functions dependencies.

Allow time for IAM propagation. Use **Actions → Firebase → Run workflow → main → check**. This verifies short-lived authentication and reads existing resources. It cannot certify every write permission. Investigate permission or configuration errors before proceeding. No app content or media is needed to run the check.

## Release

Review the explicit target list in tool/firebase_release.py for each change. The initial plan updates seven existing functions in europe-west1, deploys database.rules.json and updates storageMedia last. It excludes Storage rules, migrations and blanket function deployments. All stages stop on failure. Earlier successful stages stay live. Inspect the result before any retry.

- For a Firebase-only release, choose **Actions → Firebase → Run workflow → main → deploy** and enter the full current main SHA.
- For a combined release, start the main commit subject with `[firebase-deploy] ` only when authorized to deploy. Pages waits for the build and the Firebase release. Use `[firebase-check] ` for a read-only Firebase check alongside a web release.
- An ordinary main push still publishes Pages and skips Firebase. Re-running an old Firebase job against a newer main is rejected.
- Use the manual test mode or the `[firebase-test] ` push prefix to run isolated tests without a Google identity or a Firebase deployment.

Verify the web version, the deployed function configuration, and the intended flows with eligible and ineligible accounts. If access must be revoked, disable the dedicated provider in Google Cloud IAM and remove its Workload Identity User binding on the release service account. Allow already issued tokens to expire.
