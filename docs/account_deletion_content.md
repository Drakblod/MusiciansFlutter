# Account deletion and owned content

The existing Delete Account screens still use the self-service callable. The caller UID comes from Firebase Auth. Auth is removed after the owned-content cleanup succeeds. Band departure, leadership succession and the existing handling of an orphaned band are unchanged.

| Area | Behavior at account deletion |
| --- | --- |
| Marketplace | Delete listings with the caller as the stored owner. The legacy UserId field is supported when the ownership fields agree or the current field is absent. Delete generated legacy images under those listing IDs and UID-scoped Marketplace uploads. |
| Public Event Calendar | Delete global events with createdBy equal to the caller, their personal copies under the removed user, the public map markers and the corresponding projection index. Delete generated covers under those event IDs and UID-scoped event uploads. The calendar projection trigger reads the current canonical event even when execution is delayed. |
| Browse Musicians and personal feeds | Delete the canonical profile, its public catalogue projection and the caller's personal map feed. When existing deletion logic removes a personal Find Musician request or map pin, also remove its public and recipient feed copies. The existing logic keeps requests belonging to a surviving band. |
| Personal media and pending uploads | Delete files in the caller's UID-scoped public media directories and the recognized historical profile photo and audio paths. Use server-owned upload and media records for moderated media, including pending and rejected objects, incomplete chunks, session rows and pending technical media-review entries. An approved shared band file or band map track keeps its existing access. |
| Unknown files or ownership | Keep unclassified legacy objects, external URLs and records with conflicting owner fields for a separate ownership review. A saved URL alone never authorizes deletion. |

The covered profile save and media mutations register in a server-only account state before they write. Deletion reserves admission in the same transaction before any band departure or cleanup. If a registered write is active, the transaction aborts and the client can retry after it finishes. The failed admission leaves Auth, membership, notifications and content in place. Direct writes to the covered profile, Marketplace and public event data are also blocked by RTDB rules. An operation with unknown completion keeps the account closed to those edits and blocks deletion until an operator verifies its outcome. No timeout clears it. The private deletion marker keeps a UID and timestamp so cached Auth credentials cannot recreate those rows. This also means a deleted UID must not be reused without reconciling its marker.

After admission, the private reservation survives interruptions. A failure before Auth removal can be retried from the same signed-in account using the same membership operation IDs. The already-removed objects and rows are safe to remove again. Existing copies downloaded outside the app and cloud backup, retention or soft-delete copies have separate lifecycles.

New direct threads and writes to direct or agreement chats check both participants in Firebase Auth. Their writes and direct notifications use the same admission state for both accounts. The surviving participant keeps their own messages and access to the agreement. The Auth check also covers accounts removed before the private reservation existed.

## Shared content

- In direct, agreement, group, session, band and event chats, remove messages whose stored sender IDs identify the deleted account unambiguously. Remove linked quotes or unambiguous legacy text/name quotes and matching inbox previews. Retain the other participants' messages. Keep direct and agreement conversations closed to new contact. Leaving a section can transfer its last section admin seat to a remaining active participant without changing any band role.
- Remove the author's Band News posts, personal RSVP comments and uncertainty reasons, Collabs applications and session responses, personal notification and event indexes and outgoing blocks. Keep shared event status and attendance records pending a retention decision.
- Check canonical threads even for former members without an inbox entry. Reads are paged by container key, so individual large threads or bands can still be expensive. Exercise large historical datasets against the existing 60-second timeout before rollout. Verify concurrent group sends and delayed projection rewrites in an isolated cloud environment. A suspended cleanup is retried using the same account.

## Decisions before release

The current preservation choices are provisional. Review them against [Apple's account deletion guidance](https://developer.apple.com/support/offering-account-deletion-in-your-app/) before submission. Document any required retention, its purpose and duration in the privacy policy and the deletion notice.

- Identify ownership of approved shared band files, map tracks, band requests and shared event material. Decide what should be removed or anonymized for event creators, RSVP records, staffing, invitation IDs and direct or agreement participant references.
- Determine the minimum necessary agreement terms, moderation evidence, reviewer IDs, decisions, safety blocks, receipts and deletion markers. Keep evidence restricted.
- Decide how to handle legacy records with ambiguous ownership, old quotes, exports, backups and already deleted accounts. This change performs no retroactive cleanup and does not apply to direct Auth console deletions.

## Incremental release from 2.80.50+304

Test the runtime identity and bucket access in a separate environment. Apply the guarded RTDB rules from database.rules.json. The transitional rules are an alternate test configuration. Update sendDirectMessage, sendBandSectionMessage, markDirectConversationRead and markBandSectionConversationRead before enabling the updated deleteUserAccount. Verify earlier unregistered writes have finished. Storage rules are unchanged. Release the client with the updated deletion notice and iOS purpose strings.
