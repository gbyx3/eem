# Ephemeral Environment Manager

Interactively export environment variables for the current Bash shell without
storing them on disk. Variables are grouped by application/system for listing
and deletion. Values marked as secrets are hidden in listings.

## Usage

The script must be sourced so it can modify the current shell:

```bash
source ./env-manager.sh
```

In an interactive terminal, the manager uses the terminal's alternate screen
and centers each view. Menus redraw in place without adding to normal shell
scrollback, and the original terminal screen is restored when the menu exits.
Every view uses a fixed-width ASCII frame; long names and values wrap within
the frame instead of resizing it.

OpenCode or Grok can be launched directly from the main menu after configuring
the environment. The manager returns when the application exits. Alternatively,
choose **Exit menu** and start an application from the same shell:

```bash
opencode
```

Managed variables remain active until they are deleted through the menu or the
shell closes. Source the script again to reopen the menu.

When adding variables, choose whether to export the original variable name or
prefix it with the normalized application name. For example, application
`Open Code` and variable `TOKEN` produce either `TOKEN` or
`EM_OPEN_CODE_TOKEN`. Original names are recommended when an application
expects a specific environment variable such as `OPENAI_API_KEY`.

Shell-critical names such as `PATH`, `LD_PRELOAD`, and `PROMPT_COMMAND` cannot
be managed directly. A prefixed final name such as `EM_OPENCODE_PATH` remains
allowed because it does not alter Bash or child-process startup behavior.

Use **Add or update variables** with the same application name to append more
variables. Entering an existing variable name offers to replace its current
managed value while preserving the original shell value for later restoration.

Deleting a variable restores the value and export state it had before the
script first managed it. **Delete All** only restores variables managed by this
script; it does not affect unrelated environment variables.

Secret input is hidden from the terminal and masked when listed. Environment
variables are still visible to the current user and inherited child processes;
the secret option is not encryption.

## Manage an OpenCode server

This submenu is separate from **Launch OpenCode**, which still runs OpenCode in
the foreground. **Configure server** sets `OC_HOST`, `OC_PORT`, and a masked
`OPENCODE_PASSWORD` in the current shell. The address defaults to the IPv4
address on `tailscale0`, then to `tailscale ip -4` if available. If neither
returns an address, the default is `0.0.0.0`, which listens on all IPv4
interfaces. Use `127.0.0.1` for local-only access, or check your firewall before
binding a network interface.

**Start server** checks for TCP listeners with `ss` or `lsof`, then starts
`opencode serve` in the background. **Restart server** checks prerequisites
before stopping the child tracked by this shell. It starts with the current
exported variables. Changes in the menu do not update a running process.
Use a different port in each shell if you run multiple servers.

**Configure server context** sets two optional, session-local fields.
`REX_ENVIRONMENT` is a non-secret label (for example, `Development`) exported
to the server. **PATH (working directory)** is stored as `OPENCODE_PATH`.
It accepts `~` and `~/` for the current user's home. EEM changes directory
only in the server process; it does not change the pane directory or shell
`PATH`. A blank working directory keeps the current directory. Start and
Restart reject a working directory they cannot enter before stopping any child.

If you keep server settings in OpenBao, use the optional record fields
`rex_environment` and `opencode_path` alongside the existing settings. Enter
them through **Configure server context**. EEM does not read or write OpenBao.

**Stop server** sends SIGTERM only to the OpenCode child tracked by this shell.
If the child is still alive after five seconds, the menu reports that it is
sending SIGKILL. Restart uses the same stop procedure.

The submenu shows green for **Running**, yellow for **Not configured**, and red
for **Stopped**. It shows the running or configured address and port, but never
the password. Set `NO_COLOR` for plain labels. Non-terminal output also uses
plain labels. **Running** means the tracked child is alive, not that it is
ready to accept connections.

The menu reports the path of a mode-`600` launcher log. The log does not capture
OpenCode output, which can include its password. The launcher reports the
child PID, not readiness. Use the same shell to restart it. Do not rely on EEM
to supervise the server or stop it when the shell exits.

## Tests

```bash
bash tests/env-manager-test.sh
bash tests/opencode-server-test.sh
```
