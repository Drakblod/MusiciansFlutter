'use strict';

// Use the same short-lived ADC as the pinned Firebase CLI. Do not log account
// credentials, headers, the HTTP target or the full Scheduler API response.
const { GoogleAuth } = require('./firebase_cli/node_modules/google-auth-library');
const project = 'musiciansapp-35f70';
const region = 'europe-west1';
const job = 'firebase-schedule-checkShortRsvpReminders-' + region;
const path = `projects/${project}/locations/${region}/jobs/${job}`;

async function inspect() {
  const auth = new GoogleAuth({ scopes: ['https://www.googleapis.com/auth/cloud-platform'] });
  const client = await auth.getClient();
  const response = await client.request({
    url: 'https://cloudscheduler.googleapis.com/v1/' + path,
    timeout: 20000,
    validateStatus: status => status === 200 || status === 404,
  });
  if (response.status === 404) return null;
  const { name, schedule, state, httpTarget } = response.data;
  if (name !== path || httpTarget?.httpMethod !== 'POST' ||
      httpTarget.oidcToken?.serviceAccountEmail !== '674065132924-compute@developer.gserviceaccount.com') {
    throw new Error('Unexpected scheduler target');
  }
  return { schedule, state, uri: httpTarget.uri };
}

inspect().then(result => console.log(JSON.stringify(result))).catch(error => {
  const status = error.response?.status;
  console.error(status === 403
    ? 'Cloud Scheduler denied jobs.get for the Musicians minute job. Check the release identity and API.'
    : 'Unable to verify the Musicians minute job. Check its target, OIDC identity and Scheduler access.');
  process.exitCode = 1;
});
