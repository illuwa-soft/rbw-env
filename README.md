# rbw-env

Minimal Bash bridge from an exact Bitwarden folder to environment variables, using the official [`bw`](https://bitwarden.com/help/cli/) CLI. Works with Bitwarden and other servers `bw` is configured for. The name is historical: [rbw](https://github.com/doy/rbw) is no longer used, because its `edit` corrupts items that have their own encryption key ([doy/rbw#364](https://github.com/doy/rbw/issues/364)).

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/illuwa-soft/rbw-env/main/install.sh | bash
```

Installs the current published helper to `${RBW_ENV_INSTALL_DIR:-$HOME/.local/bin}` and its zsh completion to `${RBW_ENV_ZSH_COMPLETION_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/zsh/site-functions}`, verifies separate checked-in SHA-256 values, and never edits shell profiles. The same command updates an existing installation. The entry point follows `main`; each installer pins both downloads to an immutable commit and verifies their checksums. Requires Bash, `curl`, `bw` (logged in with `bw login`), `jq`, `mktemp`, and a SHA-256 command (`sha256sum` or `shasum`). Install `jq` separately with your system package manager (for example, `brew install jq` on macOS); the installer never installs packages.

## Bitwarden layout

Create one **Secure Note** per variable in one folder:

- item name: the environment key, matching `^[A-Z_][A-Z0-9_]*$`
- first Notes line: the value
- remaining Notes lines: optional memo, ignored

Only items whose folder name exactly matches the argument are used. Child folders are not traversed.

## Usage

List usable Secure Note names and paths without fetching or printing secret values:

```bash
rbw-env list
.
`-- hermes/
    `-- production/
        |-- API_TOKEN
        `-- DATABASE_URL
```

Read one value by selector:

```bash
rbw-env show hermes/production/API_TOKEN
API_TOKEN="$(rbw-env show hermes/production/API_TOKEN)"
```

`show` deliberately writes the secret value to stdout. Normally use command substitution as above; do not send its output to logs.

### Zsh completion

The normal installer command above installs both `rbw-env` and its zsh completion. You do not need to uninstall an older version first. Add the default completion directory to `fpath`, then initialize zsh completion:

```zsh
fpath=("${XDG_DATA_HOME:-$HOME/.local/share}/zsh/site-functions" $fpath)
autoload -Uz compinit && compinit
```

Start a new shell after the first installation. If zsh still uses a stale completion cache, rebuild it once:

```zsh
rm -f ~/.zcompdump*
exec zsh
```

If you use Oh My Zsh and do not want to add the default directory to `fpath`, install the completion directly into its existing custom completion directory instead:

```zsh
curl -fsSL https://raw.githubusercontent.com/illuwa-soft/rbw-env/main/install.sh |
RBW_ENV_ZSH_COMPLETION_DIR="${ZSH_CUSTOM:-$HOME/.oh-my-zsh/custom}/completions" bash
```

This alternate command is only for completion-path troubleshooting; it is not required when the normal installation already completes `rbw-env show <prefix><TAB>` successfully.

`rbw-env show env/<TAB>` then completes validated metadata paths incrementally. The vault must already be unlocked; completion never prompts or unlocks it.

`list`, `show`, `unlock` and `bw` are reserved subcommands. To use one of these words as an exact folder name, disambiguate it with `--folder`, for example `rbw-env --folder list`.

Emit lines for a Hermes command secret source:

```bash
rbw-env hermes/production
```

Stdout uses Hermes command-secret syntax: every raw first-line value is wrapped in one pair of single quotes because Hermes strips one matching outer quote layer without processing escapes. This preserves spaces, `#`, quotes, backslashes, dollars, and `=` for that parser. The output is deliberately **not** universal shell, `source`, or python-dotenv syntax.

Inject variables and replace the process without shell evaluation:

```bash
rbw-env hermes/production -- your-command 'argument with spaces'
```

### Unlock

Unlock once from an interactive terminal:

```bash
rbw-env unlock
```

On macOS this saves the `bw` session key in the login keychain (service `rbw-env`), so every later terminal and noninteractive process can read the vault. Anyone who can run programs as your user while the keychain is unlocked can do the same. Running `bw unlock` or `bw lock` directly invalidates the saved key; run `rbw-env unlock` again. To revoke access: `bw lock` and `security delete-generic-password -s rbw-env`.

On other systems, export `BW_SESSION` yourself. `BW_SESSION` always takes precedence, and is removed from the environment of injected commands.

If the vault is locked, a lookup asks for the master password only when standard input is a terminal; otherwise it fails closed. `rbw-env` never accepts a master password in arguments or environment variables, creates a secret temp file, enables shell tracing, or includes secret values in its own errors or command arguments.

### Sync and edit

`rbw-env` does not sync automatically. `rbw-env bw` runs `bw` with the saved session key:

```bash
rbw-env bw sync
rbw-env bw get item <id> | jq '.notes = "new value"' | bw encode | rbw-env bw edit item <id>
```

Do not put real values in a command line. Read them from a file descriptor or a prompt instead.

### Upgrading from the rbw version

Run `bw login` and `rbw-env unlock`. Existing folders, notes, `show`, `list` and command injection work unchanged. Replace `rbw unlock` with `rbw-env unlock`, and `rbw sync` with `rbw-env bw sync`.

## Test

```bash
./test.sh
```

The test uses fake `bw`, `security`, and `curl` commands, a thin wrapper around the host `jq`, and standard-library-only `python3` for exact output bytes and PTY checks. Hermes is not required; this tests rbw-env's output contract, not a consumer's parser. Installer fixtures come from its pinned Git commit and must match the working-tree helper and completion. It never contacts a vault or the network.

When publishing helper or completion changes, update the installer's immutable commit URLs and checksums to the merged source before considering deployment complete. The tests reject stale installer artifacts. Explicit old tag URLs remain historical versions; use the default `main/install.sh` command for updates.
