# Go Airplane 1.15.0 — interruption detection

## Normal operation

After a confirmed scheduled ON the scheduler registers one non-persisted JobScheduler job (710) watching the global airplane setting. Android owns delivery across ordinary process loss. The foreground receiver remains scoped to visible app use. The scheduler checks session and generation, reads the current setting and replaces the completed subscription under the same ID if still needed. A second bounded read after registration closes the read/register gap. A brief OFF followed by ON can be coalesced. Android's setting alone does not prove radio connectivity.

There is no detection service, cutoff, periodic alarm, observation wake lock or healthy-path repair timer. The separate Smart Resume service only watches locks on eligible pauses and keeps its own 90-minute cap. Foreground opportunities can still evaluate eligible Smart Resume requests after their scheduled checks. The scheduler alone decides whether a command is safe.

## Recovery contract

A rejected registration or rearm, a definitive verification mismatch, or confirmed loss on reconciliation opens a failure episode. A slow job, a job executing normally, a failed query and an inactive session do not start a new episode. The worker serializes state changes with other scheduler operations. An immutable explicit broadcast carries the effective session and a random episode generation. The window stores the boot count, failure, elapsed deadline and spent reservations. Overlap retains the budget.

Reserve before calling AlarmManager and clear the pending deadline durably before handling delivery. Count even failed alarm admission conservatively. One unresolved episode cannot reserve twice. Only verified restoration allows a later loss to open another episode. Three reservations exhaust the session budget. The counter is independent of automatic ON attempts, live evaluations and restoration. A reboot invalidates elapsed deadlines and rebuilds required observation without refunding reservations. Recovery stops when no longer needed or a session changes. A crash between durable reservation and platform scheduling can lose the opportunity. Later legitimate entries can still restore observation.

Use [AlarmManager.set](https://developer.android.com/reference/android/app/AlarmManager#set(int,long,android.app.PendingIntent)) with ELAPSED_REALTIME_WAKEUP targeting 60 seconds, separately from all schedule and resume tokens. This can wake a sleeping device without exact access or idle bypass. Doze and batching can defer delivery. Another job would depend on the same scheduler that rejected registration. An in-process timer could disappear with the app.

On valid delivery the scheduler samples through its observation-only path. OFF can establish one new interruption with its own minimum starting at discovery. ON allows a single registration attempt. An unknown reading never establishes OFF. The episode cannot reschedule itself after failure. Late, stale and duplicate broadcasts cannot switch airplane mode or move RESTORE. Existing activity openings, permission changes, package replacement and scheduler work can repair the subscription. Diagnostic reads and routine UI refreshes are not retry loops.

Android supplies no independent notification that a subscription silently vanished. If no code runs after loss, detection may remain unavailable until another legitimate entry. Force-stop can also prevent delivery. There is no evidence that a missing callback alone indicates loss. Problem alerts respect existing permissions and preferences and are reserved for relevant persistent failures. Diagnostics preserve a bounded local history.

## Upgrade

Decode the existing window and request before rewriting. Ignore cutoff, periodic, next, sampled and contentFailure. Remove the legacy detection choice, old matching OBSERVE alarm and bookkeeping, and notification 31. Ignore late OBSERVE deliveries. Keep user channel customizations on session_observer. Only prior Standard installations receive the change notice. Session, pause, ownership, OFF protection, suppression, attempts and pending follow-up retain their independent identities. The saved on-demand choice can take effect at a new interruption without creating a new allowance for the current pause. No database or follow-up wire value changes.

## Reproduction

Run the release unit tests and Android instrumentation through the draft workflow. The content fixture verifies subscription, generation replacement, migration, rejected registration and rearm, injected admission failure, consumed tickets, and process recreation. A separate host step removes an established job, exits the app process and toggles the emulator setting before the real inexact alarm. The evidence records pending work separately from delivery. The debug journey substitutes a controlled emulator setting transport and accelerates evaluation intervals. Neither emulator test proves physical battery savings, radio restoration or root behavior.
