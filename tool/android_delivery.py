"""Fail closed on missing signing inputs, identity changes, and reused versions."""

import argparse
import base64
import json
import os
from pathlib import Path
import re
import subprocess
import struct


class DeliveryError(ValueError):
    pass


def fingerprint(value):
    normalized = value.replace(":", "").strip().lower()
    if not re.fullmatch(r"[0-9a-f]{64}", normalized):
        raise DeliveryError("Set TEST_SIGNING_CERT_SHA256 to the permanent certificate SHA-256.")
    return normalized


def signing_inputs():
    encoded = os.environ.get("TEST_SIGNING_KEYSTORE_BASE64", "")
    password = os.environ.get("TEST_SIGNING_PASSWORD", "")
    if not encoded or not password:
        raise DeliveryError("Both persistent signing secrets are required. See SIGNING.md.")
    expected = fingerprint(os.environ.get("TEST_SIGNING_CERT_SHA256", ""))
    try:
        key = base64.b64decode("".join(encoded.split()), validate=True)
    except ValueError:
        raise DeliveryError("The signing secret must contain a base64-encoded JKS keystore.") from None
    if not key.startswith(bytes.fromhex("feedfeed")):
        raise DeliveryError("The signing secret must contain a JKS keystore.")
    return key, password, expected


def check_certificate(actual, expected):
    if fingerprint(actual) != fingerprint(expected):
        raise DeliveryError("The signing certificate does not match TEST_SIGNING_CERT_SHA256.")
    return fingerprint(actual)


def check_version(version, release):
    previous = re.findall(r"ARM64 version code `(\d+)`", release.get("body") or "")
    if not previous:
        raise DeliveryError("No previous ARM64 version code found in the draft release.")
    if version <= max(map(int, previous)):
        raise DeliveryError("ARM64 version code must exceed the highest code in the draft release.")


def keytool(args, *, capture=False):
    result = subprocess.run(
        ["keytool", "-J-Duser.language=en", *args],
        stdout=subprocess.PIPE if capture else subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        text=True,
        check=False,
    )
    if result.returncode:
        raise DeliveryError("Could not open the signing key. Check alias development-test and the shared password.")
    return result.stdout


def properties_value(value):
    # Java Properties.load(InputStream) reads ISO-8859-1 and interprets escapes.
    return "".join(
        chr(code) if 0x21 <= code <= 0x7E and code != 0x5C else f"\\u{code:04x}"
        for (code,) in struct.iter_unpack(">H", value.encode("utf-16-be"))
    )


def prepare(keystore, properties):
    key, password, expected = signing_inputs()
    with keystore.open("xb") as stream:
        stream.write(key)
    options = [
        "-storetype", "JKS", "-keystore", str(keystore),
        "-alias", "development-test", "-storepass:env", "TEST_SIGNING_PASSWORD",
    ]
    entry = keytool(["-list", "-v", *options], capture=True)
    matches = re.findall(r"^\s*SHA256:\s*([\da-fA-F:]+)\s*$", entry, re.MULTILINE)
    if "Entry type: PrivateKeyEntry" not in entry or not matches:
        raise DeliveryError("Alias development-test must contain a private signing key and certificate.")
    check_certificate(matches[0], expected)
    keytool(["-certreq", *options, "-keypass:env", "TEST_SIGNING_PASSWORD"])
    with properties.open("x", encoding="ascii") as stream:
        for name, value in {
            "storeFile": str(keystore),
            "storePassword": password,
            "keyAlias": "development-test",
            "keyPassword": password,
        }.items():
            stream.write(f"{name}={properties_value(value)}\n")


def verify_apk_signer(report):
    expected = os.environ.get("TEST_SIGNING_CERT_SHA256", "")
    signers = re.findall(
        r"^Signer #\d+ certificate SHA-256 digest: (\S+)$", report, re.MULTILINE
    )
    if len(signers) != 1:
        raise DeliveryError("A deliverable APK must have exactly one signer.")
    return check_certificate(signers[0], expected)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("preflight")
    prep = commands.add_parser("prepare")
    prep.add_argument("keystore", type=Path)
    prep.add_argument("properties", type=Path)
    apk = commands.add_parser("verify-apk")
    apk.add_argument("report", type=Path)
    version = commands.add_parser("check-version")
    version.add_argument("code", type=int)
    version.add_argument("release", type=Path)
    args = parser.parse_args()
    os.umask(0o077)
    try:
        if args.command == "preflight":
            signing_inputs()
        elif args.command == "prepare":
            prepare(args.keystore, args.properties)
        elif args.command == "verify-apk":
            print(verify_apk_signer(args.report.read_text()))
        else:
            check_version(args.code, json.loads(args.release.read_text()))
    except DeliveryError as error:
        parser.exit(1, f"Android delivery: {error}\n")


if __name__ == "__main__":
    main()
