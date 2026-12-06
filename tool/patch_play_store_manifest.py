#!/usr/bin/env python3
"""Remove APK-installer-only visibility from the Google Play Android manifest.

Run after tool/patch_android_manifest.py. The normal APK workflow does not call
this script and remains unchanged.
"""
import re
import sys

path = sys.argv[1] if len(sys.argv) > 1 else "android/app/src/main/AndroidManifest.xml"
with open(path, encoding="utf8") as f:
    source = f.read()

source = re.sub(
    r'^[ \t]*<uses-permission\b(?=[^>]*android:name=["\']android\.permission\.REQUEST_INSTALL_PACKAGES["\'])[^>]*/>[ \t]*\n?',
    "",
    source,
    flags=re.MULTILINE,
)
source = re.sub(
    r'^[ \t]*<package\b(?=[^>]*android:name=["\']com\.deeprows\.browser["\'])[^>]*/>[ \t]*\n?',
    "",
    source,
    flags=re.MULTILINE,
)
source = re.sub(r"<queries>\s*</queries>", "", source)

if "android.permission.REQUEST_INSTALL_PACKAGES" in source:
    raise SystemExit("Play manifest still contains REQUEST_INSTALL_PACKAGES.")
if 'android:name="com.deeprows.browser"' in source:
    raise SystemExit("Play manifest still declares the Deeprows Browser package query.")

with open(path, "w", encoding="utf8") as f:
    f.write(source)

print("Play Store manifest restrictions applied:", path)
