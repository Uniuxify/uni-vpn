# ADR 0011: Double-buffer credential snapshots

Date: 2026-11-25

Profiles and subscription URL form one versioned credential snapshot. The pinned Windows secure-storage plugin writes encrypted per-key files using truncation, so replacing the only active key is not sufficient protection against interruption. Write the inactive `credential-state-slot-a` or `credential-state-slot-b` key, verify it by reading back, then switch `credential-state.json` through a flushed temporary file and rename. The pointer contains only schema version and slot name, never credentials.

Application saved-state locking and the native instance lock provide one writer. Network imports commit both fields through one repository operation. Manual profile changes preserve the current subscription URL; changing the URL preserves profiles. Failure before pointer replacement keeps the prior active slot selected, even if the inactive slot is incomplete. Malformed pointers or selected snapshots fail visibly without echoing their content or silently selecting another slot.

When no pointer exists, read the legacy `profiles` and `subscription_url` secure keys. The first successful mutation writes the new snapshot and pointer. Legacy keys and the previous encrypted slot are retained as secure recovery data; they are not copied into plaintext. Downgrading to a build using the old keys can show stale data and is unsupported. Do not delete the pointer to force a downgrade.

Callback-backed fault tests and a real pointer file cover partial secure writes, verification mismatch, pointer replacement failure, restart reads, legacy loading, and whole-subscription failure. A native Flutter integration test passed a real Windows secure-storage round trip using isolated keys, complete VLESS fixtures, and a larger profile list. The [native interruption check](../WINDOWS_SMOKE.md#recover-an-interrupted-credential-save) verifies recovery in another process after an exit between readback and pointer replacement. Power-loss durability, an exit during the secure-storage write, and cross-volume behavior remain unverified. Readback confirms current visibility, not durable flush of the plugin's encrypted file.
