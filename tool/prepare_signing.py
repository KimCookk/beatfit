"""Validate CI inputs and decode the signing key without printing secrets."""
import base64
import os
from pathlib import Path

REQUIRED = (
    "ANDROID_KEYSTORE_BASE64", "ANDROID_STORE_PASSWORD", "ANDROID_KEY_PASSWORD",
    "ANDROID_KEY_ALIAS", "FIREBASE_APP_ID", "FIREBASE_TESTER_GROUPS",
    "FIREBASE_SERVICE_ACCOUNT_JSON",
)


def main():
    missing = [key for key in REQUIRED if not os.environ.get(key)]
    if missing:
        raise SystemExit("Configure GitHub Actions repository secrets/variables: " + ", ".join(missing))
    path = Path(os.environ["RUNNER_TEMP"]) / "rep-breath-upload.jks"
    raw = base64.b64decode(os.environ["ANDROID_KEYSTORE_BASE64"], validate=True)
    if not raw:
        raise SystemExit("The signing key is empty")
    path.touch(mode=0o600)
    path.chmod(0o600)
    path.write_bytes(raw)
    with open(os.environ["GITHUB_ENV"], "a", encoding="utf-8") as output:
        output.write(f"ANDROID_KEYSTORE_PATH={path}\n")


if __name__ == "__main__":
    main()
