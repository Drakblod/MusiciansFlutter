# Account deletion and owned content

The existing Delete Account screens still use the self-service callable. The caller UID comes from Firebase Auth. Auth is removed after the owned-content cleanup succeeds. Band departure, leadership succession and the existing handling of an orphaned band are unchanged.

| Area | Behavior at account deletion |
| --- | --- |
| Marketplace | Delete listings with the caller as the stored owner. The legacy UserId field is supported when the ownership fields agree or the current field is absent. Delete generated legacy images under those listing IDs and UID-scoped Marketplace uploads. |
| Public Event Calendar | Delete global events with createdBy equal to the caller, their personal copies under the removed user, the public map markers and the corresponding projection index. Delete generated covers under those event IDs and UID-scoped event uploads. The calendar projection trigger reads the current canonical event even when execution is delayed. |
| Browse Musicians and personal feeds | Delete the canonical profile, its public catalogue projection and the caller's personal map feed. When existing deletion logic removes a personal Find Musician request or map pin, also remove its public and recipient feed copies. The existing logic keeps requests belonging to a surviving band. |
| Personal media and pending uploads | Delete files in the caller's UID-scoped public media directories and the recognized historical profile photo and audio paths. Use server-owned upload and media records for moderated media, including pending and rejected objects, incomplete chunks, session rows and pending technical media-review entries. An approved shared band file or band map track keeps its existing access. |
| Unknown files or ownership | Keep unclassified legacy objects, external URLs and records with conflicting owner fields for a separate ownership review. A saved URL alone never authorizes deletion. |

The covered profile save and media mutations register in a server-only account state before they write. Deletion closes admission against the same state and returns a retryable failure if a registered write is still running. Direct writes to the covered profile, Marketplace and public event data are also blocked by RTDB rules. An operation with unknown completion keeps the account closed to those edits and blocks deletion until an operator verifies its outcome. No timeout clears it. The private deletion marker keeps a UID and timestamp so cached Auth credentials cannot recreate those rows. This also means a deleted UID must not be reused without reconciling its marker.

A failure before Auth removal can be retried from the same signed-in account. The already-removed objects and rows are safe to remove again. Existing copies downloaded outside the app and cloud backup, retention or soft-delete copies have separate lifecycles.

## Retention decisions

- **Messages, group and event chats:** Decide how long shared history, previews and participant identifiers should remain, and whether to anonymize the deleted sender while preserving the conversation for others.
- **Shared bands and events:** Decide retention and anonymization for creator identifiers, RSVP and comments, invitations, staffing records and shared files. The existing departure and succession policy remains authoritative.
- **Agreements:** Decide retention and participant access for contract and payment terms, and which former account identifiers can be anonymized without disconnecting the record from the event or assignment.
- **Moderation:** Decide retention and access for reports, evidence, reporter and reviewer identifiers, concluded media reviews, blocks and suspensions. Existing evidence and decisions remain restricted. The cleanup removes the pending technical review entries for media it deletes. Decide when the server-only deletion marker and any verified abandoned operation receipts can be retired.
- **Historical rows and buckets:** Decide retention for obsolete notification history and for copies in cloud backups, soft-delete, or exports. Inventory already deleted accounts and legacy objects without usable ownership separately before any backfill.

## Release scope

Rehearse the runtime identity and bucket access in a non-production environment. In addition to its Auth and RTDB access, deleteUserAccount needs list and delete access to objects in the existing app bucket. Apply the deployed RTDB rules variant with the new indexes and write guard. Deploy storageMedia, userSafety, commitUserCity and onPublicEventWritten, preserving their active regions, runtime and triggers. Verify the new revisions before enabling deleteUserAccount last. Any earlier in-flight revision that never registered writes needs separate verification at rollout. The Storage rules and Flutter client are unchanged by this patch. The cleanup only runs through the self-service callable. Admin-only Auth deletions and accounts already removed need a separate inventory.
