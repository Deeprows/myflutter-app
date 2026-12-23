#!/usr/bin/env python3
"""Add Mozilla GeckoView to the generated Android project; safe to re-run."""
from pathlib import Path
import re
import sys

root_gradle = Path("android/build.gradle.kts")
app_gradle = Path("android/app/build.gradle.kts")
manifest = Path("android/app/src/main/AndroidManifest.xml")
main_files = list(Path("android/app/src/main/kotlin").rglob("MainActivity.kt"))
for path in (root_gradle, app_gradle, manifest):
    if not path.exists():
        sys.exit(f"Required generated Android file is missing: {path}")
if not main_files:
    sys.exit("MainActivity.kt not found; run patch_main_activity.py first")

repo_url = "https://maven.mozilla.org/maven2/"
s = root_gradle.read_text(encoding="utf-8")
if repo_url not in s:
    scope = s.find("allprojects")
    marker_at = s.find("repositories {", scope)
    if scope < 0 or marker_at < 0:
        sys.exit("Could not find allprojects repositories in android/build.gradle.kts")
    marker_end = marker_at + len("repositories {")
    s = s[:marker_end] + f'\n        maven {{ url = uri("{repo_url}") }}' + s[marker_end:]
root_gradle.write_text(s, encoding="utf-8")

g = app_gradle.read_text(encoding="utf-8")
dependency = 'implementation("org.mozilla.geckoview:geckoview:162.0.20261214154921")'
if dependency not in g:
    if "dependencies {" in g:
        g = g.replace("dependencies {", "dependencies {\n    " + dependency, 1)
    else:
        # Flutter 3.50+ templates may omit an explicit dependencies block.
        # Add one rather than aborting the entire Android APK build.
        g = g.rstrip() + "\n\ndependencies {\n    " + dependency + "\n}\n"
g = re.sub(r"JavaVersion\.VERSION_(?:1_8|11)", "JavaVersion.VERSION_17", g)
app_gradle.write_text(g, encoding="utf-8")

main = main_files[0]
source = main.read_text(encoding="utf-8")
match = re.search(r"^package\s+([\w.]+)", source, re.M)
if not match:
    sys.exit("Could not determine Android package from MainActivity.kt")
if 'footbolive/gecko' not in source:
    insert = r'''
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "footbolive/gecko")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "open" -> {
                        val url = call.argument<String>("url")?.trim().orEmpty()
                        if (!url.startsWith("https://") && !url.startsWith("http://")) {
                            result.error("INVALID_URL", "Only HTTP(S) URLs can be opened", null)
                        } else {
                            try {
                                startActivity(
                                    android.content.Intent(this, GeckoPlayerActivity::class.java)
                                        .putExtra(GeckoPlayerActivity.EXTRA_URL, url)
                                        .putExtra(GeckoPlayerActivity.EXTRA_TITLE, call.argument<String>("title") ?: "Deeprowss")
                                )
                                result.success(true)
                            } catch (e: Exception) {
                                result.error("GECKOVIEW_OPEN_FAILED", e.message, null)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
'''
    marker = "\n    }\n}"
    at = source.rfind(marker)
    if at < 0:
        sys.exit("Could not find end of configureFlutterEngine in MainActivity.kt")
    source = source[:at] + "\n" + insert + source[at:]
    main.write_text(source, encoding="utf-8")

package = match.group(1)
activity = f'''package {package}

import android.app.Activity
import android.graphics.Color
import android.os.Bundle
import android.view.Gravity
import android.view.ViewGroup
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import org.mozilla.geckoview.GeckoRuntime
import org.mozilla.geckoview.GeckoSession
import org.mozilla.geckoview.GeckoView

class GeckoPlayerActivity : Activity() {{
    companion object {{
        const val EXTRA_URL = "deeprowss.gecko.URL"
        const val EXTRA_TITLE = "deeprowss.gecko.TITLE"
        @Volatile private var sharedRuntime: GeckoRuntime? = null
    }}

    private var geckoSession: GeckoSession? = null

    override fun onCreate(savedInstanceState: Bundle?) {{
        super.onCreate(savedInstanceState)
        window.statusBarColor = Color.BLACK
        window.navigationBarColor = Color.BLACK
        val url = intent.getStringExtra(EXTRA_URL).orEmpty()
        if (!url.startsWith("https://") && !url.startsWith("http://")) {{
            finish()
            return
        }}

        val root = LinearLayout(this).apply {{
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.BLACK)
        }}
        val toolbar = LinearLayout(this).apply {{
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(8, 4, 8, 4)
            setBackgroundColor(Color.rgb(18, 21, 27))
        }}
        val back = Button(this).apply {{
            text = "‹"
            textSize = 24f
            setOnClickListener {{ finish() }}
        }}
        val title = TextView(this).apply {{
            text = intent.getStringExtra(EXTRA_TITLE) ?: "Deeprowss · GeckoView"
            setTextColor(Color.WHITE)
            textSize = 14f
            maxLines = 1
            gravity = Gravity.CENTER_VERTICAL
        }}
        val fallback = Button(this).apply {{
            text = "WebView"
            setOnClickListener {{ finish() }}
        }}
        val reload = Button(this).apply {{
            text = "↻"
            textSize = 20f
            setOnClickListener {{ geckoSession?.reload() }}
        }}
        toolbar.addView(back, LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        toolbar.addView(title, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        toolbar.addView(fallback, LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        toolbar.addView(reload, LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        root.addView(toolbar, LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))

        val view = GeckoView(this)
        root.addView(view, LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))
        setContentView(root)

        val runtime = sharedRuntime ?: synchronized(GeckoPlayerActivity::class.java) {{
            sharedRuntime ?: GeckoRuntime.create(this).also {{ sharedRuntime = it }}
        }}
        val session = GeckoSession()
        session.setContentDelegate(object : GeckoSession.ContentDelegate {{ }})
        // If GeckoView cannot load the page, return to Flutter's native WebView.
        session.setProgressDelegate(object : GeckoSession.ProgressDelegate {{
            override fun onPageStop(session: GeckoSession, success: Boolean) {{
                if (!success) runOnUiThread {{ if (!isFinishing) finish() }}
            }}
        }})
        session.open(runtime)
        view.setSession(session)
        geckoSession = session
        session.loadUri(url)
    }}

    override fun onDestroy() {{
        geckoSession?.close()
        geckoSession = null
        super.onDestroy()
    }}
}}
'''
activity_path = main.parent / "GeckoPlayerActivity.kt"
activity_path.write_text(activity, encoding="utf-8")

m = manifest.read_text(encoding="utf-8")
tag = '<activity android:name=".GeckoPlayerActivity" android:exported="false" android:configChanges="orientation|screenSize|keyboardHidden" android:theme="@android:style/Theme.Material.Light.NoActionBar" />'
if "GeckoPlayerActivity" not in m:
    m = re.sub(r"(<application\b[^>]*>)", r"\1\n        " + tag, m, count=1)
manifest.write_text(m, encoding="utf-8")
print("GeckoView Android activity and dependency configured.")
