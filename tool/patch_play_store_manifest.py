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

# Google Play requires new Android apps and updates to target API 36 or newer
# from 31 August 2026. The normal APK workflow is not changed by this patch.
gradle_path = "android/app/build.gradle.kts"
with open(gradle_path, encoding="utf8") as f:
    gradle = f.read()
patterns = (
    r"(?m)^([ \\t]*targetSdk[ \\t]*=[ \\t]*).+$",
    r"(?m)^([ \\t]*targetSdkVersion[ \\t]*=[ \\t]*).+$",
    r"(?m)^([ \\t]*targetSdkVersion[ \\t]+).+$",
)
changed = 0
for pattern in patterns:
    gradle, changed = re.subn(pattern, r"\\g<1>36", gradle, count=1)
    if changed:
        break

# If the generated template has no explicit target SDK line, add it to
# defaultConfig rather than relying on a Flutter toolchain default.
if not changed:
    default_config = re.search(r"(?m)^([ \\t]*defaultConfig[ \\t]*\\{)[ \\t]*$", gradle)
    if default_config:
        insert_at = gradle.find("\\n", default_config.end())
        if insert_at >= 0:
            gradle = gradle[:insert_at + 1] + "        targetSdk = 36\\n" + gradle[insert_at + 1:]
            changed = 1

if not re.search(r"(?m)^([ \\t]*targetSdk(?:Version)?[ \\t]*(?:=|[ \\t]+)[ \\t]*36)[ \\t]*$", gradle):
    sdk_lines = [line for line in gradle.splitlines() if "targetSdk" in line]
    raise SystemExit("Could not set the Play app targetSdk to API 36. Found: " + repr(sdk_lines))

with open(gradle_path, "w", encoding="utf8") as f:
    f.write(gradle)

with open(path, "w", encoding="utf8") as f:
    f.write(source)

print("Play Store manifest restrictions applied:", path)
