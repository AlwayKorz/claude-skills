---
name: roblox-libraries
description: "Audited, patched copies of ProfileStore (player data), ByteNet (buffer networking) and ZonePlus (zone enter/exit detection) for Roblox games. Use when a Roblox project needs player data saving with session locking, typed/compact remotes, or area detection, before writing those systems from scratch or pulling the upstream versions."
---

# Roblox starter libraries (audited)

Three community libraries, copied from upstream and patched. Every change is
marked in the source with an `[AUDIT XX-n]` comment and explained in
[AUDIT.md](AUDIT.md). Each folder keeps its original LICENSE.

| Folder | What it does | Upstream base | License |
|---|---|---|---|
| `ProfileStore/` | DataStore profiles with session locking, auto-save, messages | MadStudioRoblox/ProfileStore `45c9847` (2025-07-31) | Apache 2.0 |
| `ByteNet/` | Packets serialized into buffers, batched once per frame | ffrostflame/ByteNet `v0.4.3` | MIT |
| `ZonePlus/` | Player/part/item enter and exit events for zones | 1ForeverHD/ZonePlus `v3.2.0` | MIT |

Use these copies, not upstream `main`: ByteNet `main` is a half-finished
refactor that does not run (it requires files that don't exist), and
ZonePlus has been unmaintained since 2024.

## Installing into a game

- **Rojo:** copy the folder into the project and map it. ProfileStore is a
  single ModuleScript (`ProfileStore.luau`). ByteNet's `src/` becomes a
  ModuleScript named `ByteNet` (its `init.luau` is the module). ZonePlus's
  `Zone/` becomes a ModuleScript named `Zone`.
- **Studio only:** recreate the same hierarchy: a ModuleScript per
  `init.luau`/`init.lua`, with the other files as child ModuleScripts.
- Where they go: ProfileStore in `ServerScriptService` (server only).
  ByteNet and ZonePlus in `ReplicatedStorage` (both sides require them).

## Rules that still apply after the audit

- **ProfileStore:** call `Profile:EndSession()` on `PlayerRemoving`, kick the
  player on `OnSessionEnd`, and call `Profile:Reconcile()` after load. Studio
  needs "Enable Studio Access to API Services" or it runs on a mock store
  that is not saved.
- **ByteNet:** client data is untrusted. The reader now drops malformed
  batches, but listeners must still validate values, especially `inst` and
  `unknown`, which take whatever the client puts in the references table. Add
  your own rate limits. Unreliable packets are batched into one
  `UnreliableRemoteEvent` call per frame, so keep the total unreliable
  payload per frame small (Roblox drops oversized unreliable events).
- **ZonePlus:** zone parts must be in the `Default` collision group. For
  client-only zones (`localPlayerEntered`), create the zone on the client.

## Keeping it current

Before pulling a newer upstream version, diff it against the base commit in
the table above, then re-apply or drop each `[AUDIT]` fix, and update
AUDIT.md.
