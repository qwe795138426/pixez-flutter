# PixEz Android — Personal 29 source candidate (2026-12-31)

Local candidate on Personal 28 `e8a3eb7ae921cee7a16ccecca8de50c0ebc07fe8`.
Release metadata and CI still target P28; this tree is not an installable release.
The in-place download retry design credits [686udjie, upstream PR #1493](https://github.com/Notsfsssf/pixez-flutter/pull/1493)
(`0c99fdb1bfcc6eea81ab4c8c7f303e0fd0ac60ca`, GPLv3 or later). This is an
independent adaptation for the personal queue, not a merge of that PR.
A retry reuses a valid original or requests it again; it does not resume a
partial byte stream. Android file replacement stages an existing target first;
SAF rejects detected name collisions rather than deleting the old document.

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
