# Go Airplane • Phase 10.2

[Recommendation](REPORT.md) · [Decision matrix](MATRIX.md) · [Recovery code review](REVIEW.md) · [Pinned projects](PROJECTS.md) · [Test results and CI](RESULTS.md) · [Traces](evidence)

This branch adds only isolated research on top of [Phase 10.1](../nonroot/README.md). The app remains 1.17.0+41.

## Reproduce without a device

From this directory run `python3 verify.py` without Python optimization. Compare stdout with evidence/verified.txt. Checks cover both successes and failures. Assertions on the comparative samples check operating identity, provider replacement, lock state, OFF outcomes, downstream state, assistant readiness and retry counts. Initial failed setups are preserved separately. Whitespace at the ends of lines is normalized. Provider versions and byte hashes are in pins.json and evidence/packages.txt.

## Reproduce a single Android trial

Use only disposable GitHub-hosted runners with KVM and no secrets or attached devices. These fixtures change settings and roles, terminate processes, and may reboot their own AVD. Never install on a real phone. Use the **specific revision** listed in RESULTS.md because jobs evolved. Examine the workflow file at that revision, check it out in a fresh job with read-only contents and credentials persistence disabled, and run only the desired matrix entry. Workflows on this branch are path-filtered. Do not push other branches to trigger them.

- [Initial server loss](../../.github/workflows/alternative-lab.yml) at 051eb44. The workflow copies Phase 10.1 into RUNNER_TEMP. setup.py pins a release and optional stub and adapts the local build. The existing avd.sh times out the emulator and Python together at 225 seconds. API is 35 or 36 and MANAGER is night, next or shevery. LAB_OUT must be an empty directory under RUNNER_TEMP. Use a5a7a78 for the corrected Nightzuku permissions and Android 16 timing. Use 3a74557 for edge.py, which applies the late loss and one conditional retry in the throwaway copy only.
- [Assistant](../../.github/workflows/assistant-reboot.yml) at 2de0bde uses assistant/prepare.py to conditionally restore a single owed OFF at service readiness following reboot. At 0408e25 the lab drives the Settings chooser instead, then both edges under forced idle. Session timeouts 230 and 155 seconds respectively. No real user account, assistant data, microphone input, radio identifiers, production signing or root.
- Job caps including provisioning are eight or nine minutes. Check test traces rather than relying on a green job. The scripts finish normally on some negative results. Reproducing a fixed duration on another emulator does not guarantee matching timing, PID or PSS.
