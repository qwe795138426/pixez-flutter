# PixEz Android — Personal 28 (2026-12-30)

This is a modified personal fork, not an upstream release. Based on PixEz
`869b185b0af98a782643e1fc3fed2ef87b33d9ad`. Changes include the Android
reading and gallery UI, reading shelf, search, image loading, session handling,
and optional online translation. The changes are provided under GPLv3
or later; see LICENSE and the original file notices. No warranty.

Translation is optional. Supply your own provider credentials on the device.
Translating sends selected text or page images to the configured service
(NiuTrans, DeepL or Microsoft Azure); automatic mode can submit additional
pages and incur charges. Only submit content you have permission to share.
Translations can be cached locally. Clearing a local cache or cancelling a
request does not retract work already received by a provider.

The Android build adds `flutter_secure_storage` (BSD 3-Clause; copyright
2017 German Saprykin). Keep dependency notices with binary distributions,
and provide corresponding source for the distributed build.
