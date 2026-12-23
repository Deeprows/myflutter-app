#!/usr/bin/env python3
"""GeckoView packaging is disabled because its AAR duplicates flutter_webrtc's org.webrtc classes.

Deeprowss uses Flutter's existing WebView engine on Android. Screen mirroring
continues to use flutter_webrtc and screen_share_plugin. Re-enable GeckoView
only after using an AAR that does not package duplicate org.webrtc classes.
"""
print("GeckoView native fallback is disabled; Flutter WebView remains the Android player.")
