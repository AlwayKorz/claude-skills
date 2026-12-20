# Audit: ProfileStore, ByteNet, ZonePlus

Audited 2026-12-20 by reading the full source of each library. Each fix is a
small, targeted change marked `[AUDIT XX-n]` in the code. Anything not listed
here is unchanged upstream code.

**How the fixes were checked:** every file parses as Luau (StyLua 2.6.0), and
Selene 0.32.0 reports no new warnings compared with upstream. The fixes have
**not** been run in a live Roblox server yet. Playtest before relying on
them.

Severity: **High** = data loss, security, or a feature that silently does
the wrong thing. **Medium** = errors, leaks or wrong results in realistic
cases. **Low** = edge cases, deprecations, hygiene.

## ProfileStore (base `45c9847`)

The strongest of the three. Session locking, the per-key update queue and
shutdown handling are careful. No data-loss bugs found.

| ID | Sev | Problem | Fix |
|---|---|---|---|
| PS-1 | Low | `MoveVersionQueryQueue` was declared without `local`, leaking a global. | Made it `local`. |
| PS-2 | Medium | `MessagingService:SubscribeAsync` and `PublishAsync` ran unprotected in spawned threads. Throttling or an outage printed errors, and a failed subscribe gave no feedback. | Wrapped them in `pcall` with a warning. Session conflicts still resolve through auto-save, just more slowly. |
| PS-3 | Low | The update queue resumed waiting threads with `coroutine.resume`, which swallows errors. | Uses `task.spawn`. |
| PS-4 | Low | `RemoveAsync` didn't enforce the 50-character key limit that every other method checks. | Added the check. |
| PS-5 | Medium | An `OnSave` listener that calls `:EndSession()` shrinks the auto-save list while the auto-save loop is using a cached length. The next index can be `nil`, so `profile.load_timestamp` errors inside the Heartbeat handler and that pass's remaining auto-saves are skipped. | The loop re-reads the length and clamps the index on each pass. |

Noted, not changed: a message handler that yields before calling
`processed()` also receives the message in the next handler (documented
upstream behaviour).

## ByteNet (base `v0.4.3`)

Fast design, but rough edges, and the server side trusts client data.
Upstream `main` (2025-08) is a broken mid-refactor; don't use it.

| ID | Sev | Problem | Fix |
|---|---|---|---|
| BN-1 | High | The server parsed client buffers with no validation. An unknown packet ID or truncated value threw inside the reader on every send, so an exploiter could spam errors. | The reader stops at unknown IDs, server reads are wrapped in `pcall` (a bad batch is dropped), and a non-table `references` is rejected. |
| BN-2 | High | Per-player send channels were never removed on `PlayerRemoving`: two buffers plus the `Player` were kept per player for the life of the server. `sendTo` a departed player recreated a channel that was never freed, `sendTo` for unreliable packets errored, and the Heartbeat loop could index a missing channel. | Channels are cleaned up on leave, sends to players without a channel are skipped, and the flush loop iterates the channel tables. |
| BN-3 | Medium | A leftover debug `print(references)` ran on every `inst`/`unknown` write. | Removed. |
| BN-4 | Medium | The reference index is one byte: a 256th `inst`/`unknown` value in a frame wrapped to 0 and delivered the wrong value. `reference()` also wrote without allocating. | Errors clearly past 255, and allocates first. |
| BN-5 | Medium | `f64NoAlloc` advanced the cursor by 4 instead of 8 (latent: unused today, but anything that uses it would corrupt the stream). | Advances by 8. |
| BN-6 | Low | The `int16` writer used `writeu16`. | Uses `writei16`. |
| BN-7 | Medium | String, buffer, array and map lengths are u16. Anything over 65535 wrapped silently and desynced every packet after it in that frame. | A range-checked `len16` errors instead. |
| BN-8 | Medium | `packet.wait()` removed its listener by the index it had at connect time, deleting the wrong listener once others changed. Removing mid-iteration also skipped the next listener. | Removes by identity, deferred, with a fire-once guard. |
| BN-9 | High | The client did `reliable = load(reliable)`, but `load` returns nothing. If a writer errored (for example a wrong value type), the channel stayed `nil` and the Heartbeat sender errored every frame: all client-to-server networking was dead until rejoin. | Calls `load(...)` without assigning. |
| BN-10 | Low | Packet IDs are one byte; a 256th packet silently collided with another. | Errors past 255. |
| BN-11 | Medium | Client namespace setup raced replication: `FindFirstChild` could return `nil` before the server's value arrived, the value could be read while still empty (`JSONDecode("")`), and a client-only packet name failed with "table index is nil". | Waits for the value and its first write, and errors with a clear message for packets missing on the server. |

Noted, not changed: all unreliable packets in a frame go out in one
`UnreliableRemoteEvent` call, so a large total is dropped by Roblox as a
whole. Listeners receive `inst`/`unknown` values exactly as the client sent
them and must validate.

## ZonePlus (base `v3.2.0`)

Unmaintained since 2024-02. The core detection works, but multi-zone part
detection was broken.

| ID | Sev | Problem | Fix |
|---|---|---|---|
| ZP-1 | High | `touchedConnectionActions` lived on the shared `Zone` class table and every `Zone.new()` overwrote it. Each closure captured its own zone, so with two or more zones, `partEntered`/`partExited` for every zone ran against the most recently created zone. | Stored per zone. Also dropped an extra argument passed to `:Connect`, which ignores it. |
| ZP-2 | Medium | The container's `ChildAdded`/`ChildRemoved` loop connected `self.container` once per holder instead of each holder. Parts added to or removed from sub-folders never updated the zone. Selene flagged `holder` as unused. | Connects each holder. |
| ZP-3 | Medium | Part tracking toggled `CanTouch` with an inverted condition (it disabled it only on `HumanoidRootPart`, breaking other Touched mechanics for that character), and cleanup forced `CanTouch = true` on any part, re-enabling parts the developer had switched off. | Removed the toggling. Repeat touches are already ignored by `trackingDict`. |
| ZP-4 | Low | Used the deprecated `CollisionGroupId` and `Enum.RaycastFilterType.Whitelist`. | Uses `CollisionGroup == "Default"` and `Include`. |

Noted, not changed: each zone-part property change creates a short-lived
Heartbeat connection, so zones whose parts move every frame are expensive. A
new `OverlapParams` is created for each check of each item.
