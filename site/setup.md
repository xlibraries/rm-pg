# Set up rmpg (Remote Machine Playground)

You are setting up rmpg on the user's Mac. rmpg is a VS Code extension and CLI: the user's code, git and tools stay on the Mac, and the folder syncs live to a rented GPU box over SSH.

## Requirements

- An Apple Silicon Mac.
- VS Code, with the `code` command on PATH (`code --version` works).

If either is missing, stop and tell the user. Don't install VS Code yourself.

## Steps

Show each command to the user before you run it.

1. Download the extension:

   ```sh
   curl -fsSL -o /tmp/rmpg-darwin-arm64.vsix https://github.com/xlibraries/rm-pg/releases/latest/download/rmpg-darwin-arm64.vsix
   ```

2. Install it:

   ```sh
   code --install-extension /tmp/rmpg-darwin-arm64.vsix
   ```

3. Link the `rmpg` command:

   ```sh
   mkdir -p ~/.local/bin
   ln -sf "$(ls -d ~/.vscode/extensions/*.rm-pg-*/ | sort -V | tail -1)cli/rmpg" ~/.local/bin/rmpg
   ```

   (Inside VS Code, the command **rm-pg: Install CLI (rmpg)** does the same thing.)

4. If `~/.local/bin` is not on PATH, tell the user to add this line to `~/.zshrc`. Don't edit their shell files without asking.

   ```sh
   export PATH="$HOME/.local/bin:$PATH"
   ```

5. Check that it worked: `rmpg help` prints the usage text.

## Then tell the user

1. Reload VS Code: `Cmd+Shift+P` → **Developer: Reload Window**.
2. Rent a GPU box that has SSH and tmux (Vast.ai, or any SSH VM), and copy its SSH command.
3. In VS Code, run **rm-pg: Connect**, pick the project folder, and paste the SSH command.

## Using rmpg afterwards

Run these from inside the connected folder:

- `rmpg run CMD`: runs CMD on the box in the matching folder. Output streams back and the exit code passes through.
- `rmpg bg CMD`: starts a long job in its own tmux window on the box. It survives dropped connections.
- `rmpg log -f`: follows the newest job until it ends, then exits with the job's exit code. If your tool has a command timeout, run it as a background command.
- `rmpg jobs`: lists background jobs and how they ended.
- Run git on the Mac only; there is no `.git` on the box.

Full docs: https://github.com/xlibraries/rm-pg#readme
