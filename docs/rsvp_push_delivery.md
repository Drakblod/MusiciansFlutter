# RSVP push delivery

## Behavior on newly published events

All offsets use the server's original publication time. Editing an event or retrying the save with the same ID preserves its schedule.

| Response preset | First reminder | Final reminder | RSVP closes |
| --- | --- | --- | --- |
| 20 minutes | 10 minutes | 15 minutes | 20 minutes |
| 40 minutes | 20 minutes | 30 minutes | 40 minutes |
| 48 hours | 48 hours | 72 hours | 84 hours |

Only the named presets set a timeline. Existing events, custom hours and clients that only send a deadline keep their previous behavior. No backfill is required.

The server creates two private jobs under `shortRsvpJobs` in the same database update as each new short event. Every minute, `checkShortRsvpReminders` reads up to 250 due jobs by key. Delivery time varies with the scheduler, queue and phone. The existing hourly job continues to handle long windows. If the first window has already closed, only the final reminder can run. Both stop at the response deadline. Each recipient and stage uses a unique notification claim. A notification marked sent indicates provider acceptance. It does not confirm display on a phone.

## Release preparation

The reviewed plan in `tool/firebase_release.py` runs on the approved main commit before Pages. The preflight checks the live database, function identities, regions, generations and minute scheduler. Only the new minute worker may be absent. Its first deployment requires access to create the Scheduler job and configure the service invoker.

1. Apply `database.rules.json`. The transitional file is a separately tested compatibility variant. Neither clients nor band managers should have direct access to the queue.
2. Deploy `checkShortRsvpReminders` in `europe-west1`. Verify its enabled schedule, URL and OIDC identity. Keep the existing hourly `checkEventReminders` in `us-central1` when releasing readers and notification handlers.
3. Deploy `mutateBandEvent` last and recheck the backend before publishing clients.
4. Verify an event from the updated client with two dates. Use a second active member account and a manually invited guest. Confirm the creator receives no self-invitation. Have the member answer one date, wait for the first reminder, then answer the remaining date. Only the still-pending guest should receive the final reminder. After closing, verify that both new and changed answers are rejected.
5. On a physical iPhone test permission changes, recovery after network loss, locked-screen delivery, foreground preview, opening the exact event and switching accounts while a preview is resolving. Check that the neutral fallback reveals no names or event text. Test ordinary events with the sound profile configured on the phone.
