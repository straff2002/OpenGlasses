# NM — Ask Avenkin

**Implemented 2026-11-30**

Avenkin should explain ordinary use by voice or text. Someone who cannot start a conversation should be able to find the same help on the phone.

1. Bundle a searchable help library. Cover getting started, voice and AI, devices and accessibility, capture and translation, everyday actions and memory, My Manuals, Field Assist, clinical workflows, privacy, access and support.
2. Link Help from Settings and from the Settings lock screen. Use the current Settings index and access rules to name settings. Explain managed or unavailable actions in the user's terms.
3. Answer recognised help questions locally before job or tool routing in typed chat and direct voice. Offer the same library as a read-only tool in tool-capable Realtime sessions. Explicit requests to act continue through the existing controls and confirmation flow.
4. Check matching, actual navigation labels, access states, an open job's vault, and questions that must leave the existing action route untouched. Verify build and entry points with the available simulator or device.

Technical setup remains in the existing references. Spoken help gives short directions. The Help screen also works without a model or connection.

The first English library contains 56 topics, including distinct guidance for Refrigeration & HVAC, Electrical, and clinic stock. It uses the same sources for searchable Help and for typed and spoken instructions. Job guidance reflects the open job and report queue, and Settings directions reflect the controls visible on the device.

The implementation checkout’s iOS build for testing succeeded before the changes were isolated for the PR. Six focused tests passed on the host, and all 32 Settings references resolve in the current index. The simulator installed the app. XCTest stalled before any tests ran, including after a restart, and a direct app launch also stalled.
