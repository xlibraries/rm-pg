# rm-pg TODO

One at a time. Suggested order: quick wins first, then the pieces the rest build on.

| # | Issue | GitHub | Size | Depends on |
|---|---|---|---|---|
| 1 | Tab completion for `rmpg` (PR [#12](https://github.com/xlibraries/rm-pg/pull/12)) | [#2](https://github.com/xlibraries/rm-pg/issues/2) | S | — |
| 2 | `rmpg log -f`: live follow, `rmpg jobs` (PR [#13](https://github.com/xlibraries/rm-pg/pull/13)) | [#3](https://github.com/xlibraries/rm-pg/issues/3) | S | — |
| 3 | Sidebar shows only this folder's connections | [#4](https://github.com/xlibraries/rm-pg/issues/4) | S | — |
| 4 | Own ignore file (`.rmpgignore`), not `.gitignore`; CLI to manage VMs | [#1](https://github.com/xlibraries/rm-pg/issues/1), [#5](https://github.com/xlibraries/rm-pg/issues/5) | M | — |
| 5 | VS Code job logs view with a filter | [#6](https://github.com/xlibraries/rm-pg/issues/6) | M | 2 |
| 6 | Conflicts: list them, pick a winner per file | [#7](https://github.com/xlibraries/rm-pg/issues/7) | M | — |
| 7 | Secrets never on the box (presigned URLs or a signing proxy) | [#8](https://github.com/xlibraries/rm-pg/issues/8) | L | — |
| 8 | Box B ↔ box C sync without the data landing on the Mac | [#9](https://github.com/xlibraries/rm-pg/issues/9) | L | 7 or agent forwarding |
| 9 | Sign in to providers (Vast, RunPod, Lightning, AWS, GCP, Azure, …) + bring-your-own | [#10](https://github.com/xlibraries/rm-pg/issues/10) | XL | 4 |
| 10 | Storage per machine and purpose (e.g. R2 for training, GCS for inference/results) | [#14](https://github.com/xlibraries/rm-pg/issues/14) | L | 7, 8 |
| 11 | Bug: one folder's `rmpg.outputs` / `extraIgnores` apply to every connection | [#16](https://github.com/xlibraries/rm-pg/issues/16) | S | — |

---

## 1. Tab completion
`rmpg <TAB>` → subcommands; `rmpg @<TAB>` → machines from `.rmpg/*.env`; `rmpg log <TAB>` → bg log names.
- zsh `compdef` + bash `complete -F`; `rmpg completion zsh|bash` prints the script.
- Log names need an ssh round trip: cache them (written by `rmpg bg`) so TAB never waits on the network.

## 2. `rmpg log` live follow
Now: `tail -n 200` once ([cli/rmpg:181](cli/rmpg#L181)).
- `rmpg log -f [LOG]` = `tail -F` over ssh; reconnect when ssh drops; exit when the job prints `[rmpg exit N]`.
- `rmpg log -f --all`: every running job, lines prefixed with the job name.
- `rmpg jobs`: running/finished bg jobs with exit codes.

## 3. Sidebar scope
Now: polling lists every `rmpg-*` Mutagen session on the Mac ([src/extension.ts:947](src/extension.ts#L947)), so a window on folder A shows folder B's training box.
- Show connections whose local path is inside this window's workspace; others go under a collapsed "Other folders" group (or hide with a setting).

## 4. Own ignore file + VM management
Now: sync scope = defaults + root `.gitignore` + `rmpg.extraIgnores` ([src/extension.ts:436](src/extension.ts#L436), [:674](src/extension.ts#L674)). Git tracking and sync scope are different questions.
- `.rmpgignore` at the synced folder root, Mutagen ignore syntax; when present it replaces `.gitignore`, otherwise today's behaviour (#1).
- Mutagen fixes ignores at session creation: on `.rmpgignore` change, offer to recreate the session.
- CLI to manage VMs: `rmpg ls` with status, `rmpg disconnect @NAME`, `rmpg disconnect --all`.

## 5. VS Code job logs
- "Jobs" tree in the sidebar: every bg job on every connected machine; click = follow it in an Output channel/terminal.
- Default view follows all jobs; filter picker by machine/job.
- Reuses #2's follow mechanism.

## 6. Conflicts
Now: sidebar shows `N conflicts · your Mac wins`, click = raw status dump ([src/extension.ts:1051](src/extension.ts#L1051)). Main sync is `two-way-resolved` (Mac auto-wins); outputs and push machines are `one-way-safe`, which keeps conflicts until someone resolves them.
- Conflicts view: one row per path, which session, Mac vs box state; actions: keep Mac / keep box / diff / delete both.
- Resolve = remove the losing side's copy, then flush.
- Needs a repro of the "on box, not on Mac" case.

## 7. Secrets never on the box
Goal: `.env` and keys stay on the Mac; the box still reads/writes buckets (R2/S3/GCS).
- A: presigned URLs minted on the Mac per object. Fine for a few known files; awkward for "write anything under `outputs/`" (S3 presigned POST with a `starts-with` key prefix covers uploads). Max expiry 7 days.
- B: signing proxy on the Mac, reached from the box through `ssh -R`. The box sends unsigned S3 requests to `localhost:PORT`; the Mac signs them, checks bucket/prefix allow-list, forwards. Works with stock `boto3`/`rclone` by pointing `endpoint_url` at it. Dies with the ssh tunnel = no leftover credentials.
- C: short-lived scoped credentials (STS / R2 temp tokens) pushed to the box. Simplest; secrets do reach the box, but expire.

## 8. Box ↔ box sync
B and C both connected through this Mac; move data between them without it landing on the Mac.
- A: Mutagen session with both endpoints remote. Likely relays through the Mac daemon (Mac bandwidth, not disk); verify.
- B: `rsync` run on B straight to C with `ssh -A` (key stays on the Mac). Needs B → C reachable (public ip/port).
- C: through a bucket using #7.

## 9. Provider sign-in
Now: paste an SSH command (bring-your-own already works this way).
- Per-provider adapter: sign in (API key in macOS Keychain) → list my running instances → pick → Connect. Renting/destroying later.
- SSH-VM providers fit directly: Vast, RunPod, Lambda, Lightning, AWS/GCP/Azure VMs.
- Modal is serverless containers, not a VM you sync into: needs its own design or out of scope.

## 10. Storage per machine and purpose
Named stores in the project (no secrets), attached per machine: e.g. a training box reads R2, an inference box writes GCS.
- Keys stay on the Mac and reach the box only through #8 (signing proxy or short-lived scoped tokens), limited to bucket/prefix and read vs read-write.
- On the box: env vars / rclone remote / optional mount, so stock boto3, gcsfs, rclone code works.
- `rmpg store ls|cp|sync`: box ↔ bucket directly, never through the Mac (#9).

## 11. Settings leak across folders (bug)
`cfg()` reads settings without the folder ([src/extension.ts:243](src/extension.ts#L243)), so one project's `rmpg.outputs` / `rmpg.extraIgnores` in user settings apply to every connection.
- Read per folder (`getConfiguration('rmpg', folderUri)`, `"scope": "resource"`); long-term, project-owned config next to `.rmpgignore` (#1).
