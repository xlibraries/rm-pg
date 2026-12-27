# rm-pg — remote machine playground

Code, git, Claude sessions and memory stay on your Mac. The remote machine (Vast or any SSH VM) is only compute.

- **Files**: Mutagen two-way sync, real-time. Mac wins conflicts.
- **Terminal**: VS Code terminal = `ssh -t … tmux new -A -s rmpg-<folder>`. Survives disconnects.
- **Claude**: runs locally; uses the GPU through `rmpg run …` / `rmpg bg …`.

## 1. Prerequisites (once)

| Need | Check |
|---|---|
| Go ≥ 1.25 | `go version` |
| Node ≥ 18 | `node -v` |
| VS Code | — |
| SSH key in your Vast account (Console → Keys) **before** renting | `ssh-add -l` lists it |

## 2. Install (once)

### From a release (Apple Silicon Mac)

Download `rm-pg-<version>.vsix` from the repo's Releases page (bundles the Mutagen fork; no Go or Node needed):

```sh
code --install-extension rm-pg-0.1.0.vsix
```

Reload VS Code, then `Cmd+Shift+P` → **rm-pg: Install CLI (rmpg)** (it also offers this once on first start). It links `~/.local/bin/rmpg` to the extension's script, asks before replacing anything that isn't its own, and re-links after extension updates. Skip the source install below. Don't use both: they share the extension id.

### From source

Run every line from the `rm-pg/` folder.

```sh
git clone --recurse-submodules https://github.com/xlibraries/rm-pg
cd rm-pg
(cd third-party/mutagen && go run scripts/build.go)   # parentheses = stay in rm-pg/
npm install && npm run compile
ln -s "$PWD" ~/.vscode/extensions/local.rm-pg-0.1.0
```

Then, after the reload below, run **rm-pg: Install CLI (rmpg)** from `Cmd+Shift+P` to link `~/.local/bin/rmpg`.

If `~/.local/bin` is not on PATH (`echo $PATH`):

```sh
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshrc && source ~/.zshrc
```

Reload VS Code: `Cmd+Shift+P` → **Developer: Reload Window**.

### Tab completion (optional)

Add to `~/.zshrc` after `compinit` (oh-my-zsh runs it for you), then open a new terminal:

```sh
eval "$(rmpg completion zsh)"
```

Bash: `eval "$(rmpg completion bash)"` in `~/.bashrc`. Completes subcommands, `@NAME` machines, and `rmpg log` names; after `rmpg run`/`bg` it completes like a normal command line.

`rmpg log` names come from a local cache (`.rmpg/<machine>.logs`): `rmpg bg` adds each job, and a background ssh refreshes it from the box when it is over a minute old, so TAB never waits on the network.

### Fixing a bad earlier install

If a link points to the wrong place (check with `ls -l` below), remove only the link and redo it from `rm-pg/`:

```sh
rm ~/.vscode/extensions/local.rm-pg-0.1.0    # a symlink: removes the link, not the folder
rm ~/.local/bin/rmpg
```

## 3. Verify

| Command | Expected |
|---|---|
| `ls -l ~/.vscode/extensions/local.rm-pg-0.1.0` | `-> …/rm-pg` (not `…/third-party/mutagen`) |
| `ls -l ~/.local/bin/rmpg` | `-> …/cli/rmpg` (run **rm-pg: Install CLI** if missing) |
| `third-party/mutagen/build/mutagen version` | a version like `0.19.0-dev` |
| `ls third-party/mutagen/build/mutagen-agents.tar.gz` | file exists |
| `ls out/extension.js` | file exists |
| `rmpg help` | usage text |
| VS Code `Cmd+Shift+P` → type `rm-pg` | rm-pg commands listed, incl. Install CLI |

## 4. Daily use

1. Rent a Vast instance. Copy its SSH command (e.g. `ssh -p 41234 root@1.2.3.4 -L 8080:localhost:8080`).
2. In VS Code (any window, any open folder): click the **rm-pg icon in the activity bar** (laptop ⇄ server) → **Connect**, or `Cmd+Shift+P` → **rm-pg: Connect** → **pick the folder to sync** (any folder, e.g. `~/Documents/vast-box/ContStream`) → paste the SSH command.
3. A confirm dialog shows the folder, ≈ file count and size, which secret-looking files stay local, and (⚠️) any that would upload. Cancel if the folder or size is unexpected.
4. It checks SSH + tmux, syncs the folder to `/workspace/<folder name>`, opens a tmux terminal. The notification shows live progress, e.g. `initial sync: uploading 120/450 files (26%) · 12.3 MB · src/model.py`.
   Status bar keeps showing it afterwards (`uploading …`, `downloading …`, `applying changes…`); `✓ rm-pg: in sync` = healthy. `rmpg run/bg/sync` show the same as one live line in your terminal.
5. Run things on the GPU from any local terminal (or Claude) inside the synced folder:

```sh
rmpg run nvidia-smi                  # foreground; exit code passes through
rmpg run python train.py --lr 1e-3
rmpg bg python train.py              # long job in a tmux window, survives disconnects
rmpg log                             # last 200 lines of newest bg job
rmpg log -f                          # follow it live until it ends; exits with the job's exit code
rmpg jobs                            # bg jobs: running / exit code, last output, command
```

6. Done → **rm-pg: Disconnect** or `rmpg disconnect` (final sync, stop; files on the remote are left alone). Then destroy the instance on Vast. Already destroyed it? `rmpg disconnect --force` skips the final sync that can no longer run.
7. New instance or different folder → **rm-pg: Connect** again: pick a folder, then a machine from the list (saved + last 4) or **New SSH command…**. One sync per VS Code window: connecting a different folder stops the previous sync.

Connect writes `.rmpg.env` (host/port) into the synced folder; `rmpg` finds it from that folder or any subfolder. Add it to that folder's `.gitignore`.

## 5. Reference

**Sidebar** (rm-pg icon in the activity bar): live status, file being transferred, local folder (click: reveal in Finder), remote (click: open tmux terminal), conflicts/errors. Title-bar buttons: Connect, Open Terminal, Show Sync Status, Disconnect.

Each window shows its own connections: the synced folder and a folder open in the window contain one another, or the connection was made from this window. Those get full sections, the status bar, GPU/CPU stats and the title-bar buttons. Connections of other folders sit collapsed under **Other folders** (their row buttons still work; no stats polling); `rmpg.sidebar.otherFolders: false` hides them.

**Machines** (second sidebar section): the last 4 machines you connected to, plus any you saved with a name (kept until you forget them). Row buttons: ⏻ connect (asks for the folder, defaults to the one last synced with it), ✎ save with a name / rename (empty name = unsave), 🗑 forget. Stored per user in VS Code, shared by all windows; keyed by `user@host:port`, so a new Vast instance (new host/port) is a new machine.

**Compute** (in the sidebar, refreshed every 5 s while it is open, over one reused ssh connection):
per GPU utilization, VRAM, power, temperature, SM clock (`nvidia-smi`); CPU % of the container's quota and RAM vs its limit (cgroups — the box's `/proc` shows the whole shared host); **Jobs** = processes holding GPU memory, labelled training / inference from their command line (a guess; the command is shown). TFLOPS is shown as not measurable: achieved FLOPs need DCGM profiling counters, which Vast boxes don't expose, and GPU utilization is time-busy, not throughput.

**VS Code commands**

| Command | Does |
|---|---|
| rm-pg: Connect | Pick folder → paste SSH command → confirm → check SSH/tmux → start sync → open terminal |
| rm-pg: Open Terminal | Another terminal attached to the same tmux session |
| rm-pg: Show Sync Status | Full Mutagen status in the Output panel (also: click status bar) |
| rm-pg: Disconnect | Final sync, stop sync, forget the host |
| rm-pg: Install CLI (rmpg) | Link `~/.local/bin/rmpg` to the extension's script. Asks before replacing a file or link that isn't rm-pg's (a real file is kept as `.bak-<time>`). On startup, a link left by an older rm-pg version is re-pointed automatically |

**CLI** (`rmpg`, run inside a connected project)

| Command | Does |
|---|---|
| `rmpg run CMD…` | Sync, run CMD in the matching dir on the remote, stream output |
| `rmpg bg CMD…` | Sync, run CMD in a new tmux window; log in `/tmp/rmpg/` on the remote |
| `rmpg log [NAME]` | Last 200 lines of a bg log (default: newest) |
| `rmpg log -f [NAME]` | Follow it live (raw bytes: progress bars work) until the job ends, then exit with its exit code. A dropped ssh reconnects and resumes at the exact byte. Own errors: 3 no such log, 4 log deleted, 5 job ended without an exit code |
| `rmpg jobs` | Newest 20 bg jobs: running / exit code / gone, age of last output, command |
| `rmpg sh` | Attach the project's tmux session |
| `rmpg sync` | Wait until both sides are identical |
| `rmpg status` | Mutagen status |
| `rmpg ls` | Machines connected to this folder: host, mode, live sync state (watching / paused / waiting / N conflicts / error / no sync session) |
| `rmpg disconnect` | Like the sidebar's Disconnect: final sync (code, then outputs), stop the syncs, delete the connection file; files on the box stay. Refuses (exit 3) when the final sync can't run (box unreachable, timed out after `RMPG_DISCONNECT_TIMEOUT` s, default 300; waiting on a checkout) |
| `rmpg disconnect --force` | Disconnect even so; box-side changes since the last sync don't reach the Mac |
| `rmpg disconnect --all` | Every machine connected to this folder; carries on past refusals, exit 3 if any |
| `rmpg completion zsh\|bash` | Print the tab-completion script (see Install) |

**Settings** (VS Code)

| Setting | Default | |
|---|---|---|
| `rmpg.remoteRoot` | `/workspace` | Project syncs to `<remoteRoot>/<folder>` |
| `rmpg.extraIgnores` | `[]` | Extra never-sync patterns (gitignore-like), per machine. Prefer the project's `.rmpgignore` (travels with the repo) |
| `rmpg.outputs` | `[]` | Output folders, relative to the synced folder (e.g. `["exp/outputs"]`): box → Mac only, see below |
| `rmpg.mutagenPath` | empty | Empty = `third-party/mutagen/build/mutagen`. CLI equivalent: `RMPG_MUTAGEN` env var |
| `rmpg.sidebar.otherFolders` | `true` | Show other folders' connections, collapsed under "Other folders"; `false` hides them |

**Outputs**: write run results (videos, renders) into a folder listed in `rmpg.outputs`. Each gets its own one-way-safe Mutagen session from the box to the Mac, and the main two-way sync skips it. Files show up on the Mac as they are written, everything in them syncs (the sync rules are not applied, so `*.mp4` comes too), and nothing on the Mac is ever sent back. Why: the main sync lets the Mac win conflicts, so a copy taken while the box was still writing (half an mp4) could overwrite the finished file on the box. Deleting a file on the box deletes the Mac's copy too, unless it was changed on the Mac: a file edited on the Mac stays as edited (shown as a conflict), and files only on the Mac are never touched. The folders are created on both sides on Connect; `rmpg sync` and `rmpg status` include them.

**Sync rules (`.rmpgignore`)**: put a `.rmpgignore` at the synced folder's root, in Mutagen ignore syntax (gitignore-like; `!pattern` re-includes), and commit it. When it exists it replaces `.gitignore` for syncing: what goes into git and what goes to the box are separate questions (a tracked file that `.gitignore` matches, or a code folder named like an ignored one, still reaches the box). Without it, the root `.gitignore` is used as before. Connect's confirm dialog names the file and its pattern count. Example:

```
*.ckpt
/runs/
/data/**/cache
!/data/small/
```

**Never synced**: `.git`, `.venv`, `venv`, `node_modules`, `__pycache__`, `.claude`, `.rmpg`, `.rmpg.env`, secrets (`.env*`, `*.pem`, `*.key`, `*env.sh`, `id_rsa*`, `id_ed25519*`, `rclone*.conf`), everything in the project's `.rmpgignore` (or, without one, its root `.gitignore`), `rmpg.extraIgnores`. A `!` line can re-include a secret-looking file; Connect then warns that it will upload. `rmpg.outputs` folders sync one way only (box → Mac).

## 6. Know before using

- **Deletes propagate both ways.** `rm -rf` on the remote deletes on your Mac. Commit often.
- **No `.git` on the remote**: run git locally.
- **Outputs come back**: anything written inside the project syncs to your Mac unless ignored. Add `checkpoints/`, `wandb/`, `data/` etc. to `.rmpgignore`.
- **Sync-rule changes need a reconnect** (Mutagen fixes ignores when the session is created). The sidebar shows **sync rules changed: reconnect to apply** (hover: what would be added / dropped) until you Disconnect and Connect again. Only the root `.rmpgignore` / `.gitignore` is read.
- **Python envs are per machine.** Build the venv on the remote, outside the project or in an ignored dir.
- Killing a local `rmpg run` may leave the remote process running; use `rmpg bg` for anything long.
- Mutagen state lives in `~/.mutagen-dev`. Don't run a Homebrew `mutagen` alongside it.

## 7. Troubleshooting

Logs: VS Code → View → Output → **rm-pg**.

| Symptom | Fix |
|---|---|
| `rm-pg` commands or sidebar icon missing in VS Code | Extension link wrong or not compiled: see §3, then Reload Window |
| `rmpg: command not found` | `~/.local/bin` not on PATH (§2) or link missing |
| `…/build/mutagen not found` / `rmpg: no mutagen at …` | `(cd third-party/mutagen && go run scripts/build.go)` |
| `Permission denied (publickey)` | Key not in Vast account or not loaded: `ssh-add ~/.ssh/id_ed25519` |
| `REMOTE HOST IDENTIFICATION HAS CHANGED` | Vast reused IP:port. `ssh-keygen -R '[HOST]:PORT'`, then Connect |
| `-i is not supported` | Put the key in ssh-agent or `~/.ssh/config` instead of `-i` |
| `tmux missing on remote` | On the remote: `apt-get install -y tmux` |
| Terminal says `sessions should be nested with care` | Vast's auto-tmux. On the remote: `touch ~/.no_auto_tmux` |
| Status bar red `sync down` | Instance stopped or network dropped. Click it for details; Connect again if host/port changed |
| Status bar shows `conflicts` | `rm-pg: Show Sync Status` lists them; your Mac's version wins |
| `rmpg run` can't find python/conda | Non-interactive shell. On the remote, put exports in `~/.profile` |
| `rmpg: no .rmpg.env …` | You're outside the synced folder, or not connected (run **rm-pg: Connect**) |
| Can't scroll the tmux terminal | On the remote: `echo 'set -g mouse on' >> ~/.tmux.conf` |

## 8. Update / uninstall

```sh
# update (from rm-pg/)
git pull --recurse-submodules
(cd third-party/mutagen && go run scripts/build.go)
npm install && npm run compile
# then Reload Window

# uninstall
rm ~/.vscode/extensions/local.rm-pg-0.1.0 ~/.local/bin/rmpg
third-party/mutagen/build/mutagen daemon stop
```

## 9. Development

```sh
bash tests/completion.sh   # tab completion (bash, zsh logic, real zsh TAB, log-name cache); offline, ~15 s
bash tests/log.sh          # log, log -f (streaming, ssh drop + resume, kill), jobs; fake ssh/tmux, ~25 s
bash tests/disconnect.sh   # ls states, disconnect (refusals, --force, timeout, outputs, --all); fake mutagen, ~5 s
```

CI (`.github/workflows/test.yml`) runs both on macOS (system bash 3.2) and Ubuntu for every pull request.
