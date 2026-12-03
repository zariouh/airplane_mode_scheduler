# Go Airplane Observation Lab

Install **Go Airplane Observation Lab** as a separate app from the unpublished development draft. Keep your regular Go Airplane installation. The lab reads Android's airplane-mode setting and records when JobScheduler runs. It has no root, network, or foreground-service permission and cannot change airplane mode, notification settings, schedules, or restoration ownership.

## Compare three real interventions

1. For a content-only trial, choose a time outside any active Go Airplane session. Turn airplane mode on in Android Quick Settings. Open the lab and select **Arm a new two-hour trial**. Confirm that the baseline shows `state=1`.
2. Return to Home. Unplug the phone, lock it, and leave it motionless. For a deep-idle attempt, wait about an hour with the phone off the charger. Phones differ in when they enter Doze.
3. Use Android's Quick Settings to switch airplane mode off and note the time on a second clock. Keep it off. Run separate trials for **wake and keep using the phone**, **wake, switch OFF, and lock immediately**, and **switch OFF from the lock-screen shade without unlocking**, if the phone permits it. Record whether a PIN, swipe or fingerprint was needed. For a separate offline trial, keep mobile data and Wi-Fi disabled when switching airplane mode off. This distinguishes an idle maintenance opportunity created by network return from delivery while the phone remains offline.
4. After an immediate-lock test, leave the phone alone for at least ten minutes. Then wake it, reopen the lab, select **Refresh log**, and select **Copy log**. Note when you reopened the lab. A callback recorded before that wake is stronger evidence of background delivery. A callback recorded at or just after the wake is a delivery opportunity, and does not show that the job would have run while the phone stayed locked.
5. Share the log, phone model, Android version, approximate time of the Quick Settings change, reopen time, and whether Wi-Fi, charging or the system battery restrictions were enabled. `state=0` means airplane mode OFF. `entry_ms` and `read_ms` are elapsed-realtime timestamps, and each line begins with the phone's local wall time. Android does not expose the exact moment of the setting write to this lab when the content job is delayed. Treat the difference from your noted time as approximate.

Use **Stop trial** to cancel the remaining registration. The lab stops reading or rearming after its two-hour trial expires and needs a new arm after reboot. Android's own Force stop remains effective. The lab records only a small local log. Copying it is the only sharing action, and uninstalling the lab removes its data.

## Compare with a real scheduled session

Repeat a test while Go Airplane is actively running an ordinary protected session. Use the production **Copy diagnostic report** action afterward. The lab stays read-only. Production remains responsible for the scheduled OFF and any opted-in Resume decision. Capture the production report shortly after the test to preserve the event in its bounded trace. A paired test can differ from content-only conditions, so keep both samples.

A quick OFF → ON test is useful as a separate check for coalescing. If the job reports only ON, an intermediate OFF may have been unobservable. A missed short round trip does not imply that the lab missed a sustained OFF. These trials require neither a battery-optimization exemption nor a developer workstation.
