import base64
import os
from pathlib import Path
import re
import secrets
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from android_delivery import DeliveryError, check_version, keytool, prepare, signing_inputs, verify_apk_signer


PIN = "ab" * 32


class DeliveryTests(unittest.TestCase):
    def test_requires_both_secrets(self):
        for env in ({}, {"TEST_SIGNING_PASSWORD": "unused"}, {"TEST_SIGNING_KEYSTORE_BASE64": "unused"}):
            with patch.dict(os.environ, env, clear=True):
                with self.assertRaisesRegex(DeliveryError, "Both persistent signing secrets"):
                    signing_inputs()

    def test_invalid_pins_and_keystore_format(self):
        env = {"TEST_SIGNING_PASSWORD": "unused", "TEST_SIGNING_KEYSTORE_BASE64": "?"}
        with patch.dict(os.environ, env | {"TEST_SIGNING_CERT_SHA256": ""}, clear=True):
            with self.assertRaisesRegex(DeliveryError, "Set TEST_SIGNING_CERT_SHA256"):
                signing_inputs()
        with patch.dict(os.environ, env | {"TEST_SIGNING_CERT_SHA256": PIN}, clear=True):
            with self.assertRaisesRegex(DeliveryError, "base64-encoded"):
                signing_inputs()
            os.environ["TEST_SIGNING_KEYSTORE_BASE64"] = base64.b64encode(b"not a JKS").decode()
            with self.assertRaisesRegex(DeliveryError, "JKS keystore"):
                signing_inputs()

    def test_only_one_expected_apk_certificate(self):
        with patch.dict(os.environ, {"TEST_SIGNING_CERT_SHA256": ":".join(["AB"] * 32)}):
            report = f"Signer #1 certificate SHA-256 digest: {PIN}\n"
            self.assertEqual(verify_apk_signer(report), PIN)
            with self.assertRaisesRegex(DeliveryError, "does not match"):
                verify_apk_signer(report.replace(PIN, "cd" * 32))
            for bad in ("", report + report.replace("#1", "#2")):
                with self.assertRaisesRegex(DeliveryError, "exactly one signer"):
                    verify_apk_signer(bad)

    def test_version_must_exceed_all_prior_arm64_codes(self):
        prior = {"body": "ARM64 version code `2008`\nARM64 version code `2002`"}
        check_version(2009, prior)
        for code in (2007, 2008):
            with self.assertRaisesRegex(DeliveryError, "exceed"):
                check_version(code, prior)
        with self.assertRaisesRegex(DeliveryError, "No previous"):
            check_version(2009, {"body": ""})

    @unittest.skipUnless(shutil.which("keytool"), "requires JDK keytool")
    def test_real_throwaway_keystore_accepts_right_and_rejects_wrong_credentials(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            input_key = root / "fixture.jks"
            password = secrets.token_hex(24)
            env = os.environ | {"TEST_SIGNING_PASSWORD": password}
            subprocess.run(
                ["keytool", "-genkeypair", "-storetype", "JKS", "-keystore", str(input_key),
                 "-alias", "development-test", "-storepass:env", "TEST_SIGNING_PASSWORD",
                 "-keypass:env", "TEST_SIGNING_PASSWORD", "-keyalg", "RSA", "-keysize", "2048",
                 "-validity", "1", "-dname", "CN=CI throwaway signing fixture"],
                env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True,
            )
            with patch.dict(os.environ, {"TEST_SIGNING_PASSWORD": password}):
                public_info = keytool(
                    ["-list", "-v", "-keystore", str(input_key), "-alias", "development-test",
                     "-storepass:env", "TEST_SIGNING_PASSWORD"], capture=True,
                )
            pin = re.search(r"SHA256:\s*([\da-fA-F:]+)", public_info).group(1)
            env = {
                "TEST_SIGNING_KEYSTORE_BASE64": base64.b64encode(input_key.read_bytes()).decode(),
                "TEST_SIGNING_PASSWORD": password,
                "TEST_SIGNING_CERT_SHA256": pin,
            }
            properties = root / "key.properties"
            with patch.dict(os.environ, env):
                prepare(root / "output.jks", properties)
                self.assertIn("keyAlias=development-test", properties.read_text())
            with patch.dict(os.environ, env | {"TEST_SIGNING_PASSWORD": secrets.token_hex(24)}):
                with self.assertRaisesRegex(DeliveryError, "Could not open"):
                    prepare(root / "wrong.jks", root / "rejected.properties")
            with patch.dict(os.environ, env | {"TEST_SIGNING_CERT_SHA256": PIN}):
                with self.assertRaisesRegex(DeliveryError, "does not match"):
                    prepare(root / "unexpected.jks", root / "rejected.properties")
            self.assertFalse((root / "rejected.properties").exists())


if __name__ == "__main__":
    unittest.main()
