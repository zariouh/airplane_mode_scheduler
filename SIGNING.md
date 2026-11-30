# Permanent APK signing

Android matches updates to the installed package and signing key. The draft delivery workflow requires the repository owner's signing key, pins its public certificate, and checks the finished ARM64 APK before upload. The application ID is `com.airplane.scheduler`. The first permanently signed release is planned as 1.5.0, ARM64 version code 2009.

## Set up the key once

Use a trusted computer with JDK 17 and GitHub CLI. Create the keystore outside the source checkout. Choose a unique random password, save it in your password manager, and use the same password for the key and keystore. `keytool` asks for the password privately. Press Enter if it asks whether to reuse the keystore password for the key.

```bash
mkdir -m 700 "$HOME/airplane-scheduler-signing"
cd "$HOME/airplane-scheduler-signing"
umask 077
keytool -genkeypair -storetype JKS -keystore development-test.jks \
  -alias development-test -keyalg RSA -keysize 3072 -validity 10950 \
  -dname "CN=Airplane Mode Scheduler Release"
```

Back up the password-protected JKS to a separate encrypted backup you control. Keep its password in the password manager. Check that the backed-up file opens with `keytool -list` and keep it available for future builds.

## Configure GitHub Actions

Sign in to GitHub CLI as the repository owner using `gh auth login`. Run this from the private signing directory. It streams the encoded keystore directly into the approved repository secret. It does not print the contents.

```bash
base64 < development-test.jks | tr -d '\r\n' |
  gh secret set TEST_SIGNING_KEYSTORE_BASE64 --repo zariouh/airplane_mode_scheduler
```

In the repository settings, go to **Secrets and variables → Actions → Secrets**. Create **TEST_SIGNING_PASSWORD** using the same password from your password manager. Keep the keystore, its encoded contents and password out of source code, releases, artifacts, and messages.

Run the following locally and enter the password when prompted.

```bash
keytool -list -v -storetype JKS -keystore development-test.jks -alias development-test
```

Copy the public **SHA256** fingerprint from the certificate section. Under **Settings → Secrets and variables → Actions → Variables**, create **TEST_SIGNING_CERT_SHA256** with those 64 hexadecimal digits. Colon separators are accepted. Keep the SHA-256 fingerprint in your release records. It is public and may be shared. Keep the variable pinned to this certificate for future updates.

Rerun the latest failed **Android draft delivery** run from its GitHub Actions page. The workflow checks the JKS, alias, password, public certificate, signed APK and increasing ARM64 version code. It attaches the APK and checksum only after those checks succeed.

## Transition from 1.4.2

The 1.4.2 draft APK used a temporary key that was deleted from its workflow runner. Its public fingerprint is `981c39b76256932d0d5d1fca965ca67c3147364b3d278f6896ef28db41264ac0`. A public certificate cannot recover a private signing key. A permanent signer with a different fingerprint requires a one-time fresh install.

Before uninstalling, record each schedule's days, times, notes, and enabled state, plus notification and appearance preferences. Copy the diagnostic report if you want a record of recent scheduler activity. This version has no supported schedule export and restore across different signers. Uninstalling can erase schedules, history and settings. After that transition, future builds with this same certificate, package ID and increasing version code qualify for in-place updates.
