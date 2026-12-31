# NeuTTS

The on-device NeuTTS voice's library (Plan PP), made by Neuphonic. The framework is committed;
`SHA256SUMS` lists its files and `REVISION` pins the sources it was built from.

Rebuild it with `Scripts/build-neutts-framework.sh <empty work folder>`.

**Changed from upstream:** built without usage reporting (no address to send to, off by default) and
without Japanese; debug symbols removed; the privacy manifest no longer lists the usage data an
upstream build collects. No other source is changed.

**Licence:** NeuTTS Open License 1.1, Copyright 2025-2026 Neuphonic Limited, in each framework's
`LICENSE`. It is free below US$1 million of yearly revenue. The notices of what the library includes
are beside it, in `THIRD_PARTY_NOTICES.md` and `licenses/`.
