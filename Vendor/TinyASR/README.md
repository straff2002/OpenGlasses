# TinyASR

The engine that transcribes saved recordings on the phone (Plan PX). The framework is committed;
`SHA256SUMS` lists its files and `REVISION` pins the source it was built from.

Rebuild it with `Scripts/build-tinyasr-framework.sh <empty work folder>`.

**Changed from upstream:** the engine's source is not changed. The C interface is this app's own, in
`shim/` and `include/`: one recording at a time in one language, one thread, no live mode. An internal
error ends that transcription; upstream's interface would close the app.

**Licence:** Apache License 2.0, in each framework's `LICENSE`. The models are downloaded, not included.
