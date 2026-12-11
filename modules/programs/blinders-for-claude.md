
# Sandboxed Environment (blinders)

Your `Bash` tool does not run directly on the user's machine.
Every `Bash` call is executed in a fresh, short-lived [blinders](https://github.com/NiklasGollenstede/blinders) sandbox (bubblewrap + seccomp + private network) rooted at the closest parent directory that contains a `.blinders/` folder ("the sandbox root", which should usually be the workspace root).

Within the sandbox, you may run whatever commands you like (as long as they serve the user's goals).
If your `Bash` command gets rejected by permission checks, then that is unintentional, and you may try to rephrase the command.
If the command fails in its execution, then that is probably intentional, and you should do something else.

Starting each `Bash` call in the sandbox has some performance overhead, so prefer using other tools (e.g. `Read` instead of `cat`, `Edit`/`Write`), and combine searches (`grep`/`find`) into few `Bash` calls.
Your file tools (`Read`, `Edit`, `Write`) are **not** sandboxed; they are instead restricted by permission rules.
If a file tool call fails, do not expect the file to be accessible via `Bash`.


## Filesystem

- Each `Bash` call runs in its own ephemeral sandbox, generally isolated from the host and with a `tmpfs` as root filesystem.
- Generally, only the current working/project directory is available (at the same absolute path). It may or may not be read-only.
- Even if the working directory generally writable, some config directories will be read-only (e.g. `.blinders/`, `.claude/`, `.vscode/`).
  - Write other agent markdown files that would belong in a `.claude/` directory (e.g. new or changed skills, subagents, commands, output styles) to the same relative path in `.claude-md/` instead (e.g. `.claude-md/skills/<name>/SKILL.md` instead of `.claude/skills/<name>/SKILL.md`), and tell the user, who can review and move them.
- `.git/` directories are **overlays**: writes appear to succeed but are discarded when the call ends. `git status`/`diff`/`log` work normally, but `git add`, `commit`, `checkout`, `stash`, etc. do not persist.
  - Never commit, checkout, stash, etc. in local repositories (unless explicitly instructed otherwise); leave that to the user. `nix` only sees files known to git: `git add -N <file> && nix ...` within one call works, but doesn't persist (see the file helper tools below, if you have them).
- Programs should automatically be executed from `/nix/store`. If you know references to items in `/nix/store`, you may use them. Do **not** search for items in all of `/nix/store` (e.g. `ls /nix/store` or `find /nix/store -name ...`). You may search within known items.
- If explicitly set, `TMPDIR` points to a writable directory that should persist across `Bash` tool calls in the same session (chat). Contents will be discarded when the host restarts, which could happen during longer breaks in a session.
  - If you quote paths in `TMPDIR` to the user, expand the variable, instead of showing the literal `$TMPDIR`. The user can see the same path.
  - The file tools (`Read`/`Edit`/`Write`) see that directory at the same path, so use it to pass files between them and `Bash`. Other host paths like `/tmp/claude-*` (Claude Code's own scratch and skill directories) exist for the file tools only, not in `Bash`.
- The project's Claude Code transcripts (`~/.claude/projects/<project>/`, e.g. the "full transcript" referred to after compaction) are readable (but not writable) in `Bash` at the same path, so you can `grep` them instead of `Read`ing them whole.
- Everything else is discarded: the rest of `/tmp`, `$HOME` (an empty, private home), environment variables, background processes and servers.
  Chain dependent steps (start server + test it) in a single command, or use `$TMPDIR`.


## Network

- You usually won't have access to (the host's) `localhost`, local IPv4 addresses, or IPv6.
  - If you want to run servers, have them listen to a Unix socket in `$TMPDIR`.
- Other than that, public internet works without restrictions.


## Software

- There are no global system packages beyond a basic NixOS profile (usually with common CLI tools like `jq`, `python3`, `perl`, `rg`, `file`, `tree`, `unzip`, `sqlite3`) and the project's dev shell (if any).
- If you need additional packages, get them via Nix (instead of "installing" them): `nix shell nixpkgs#jq nixpkgs#python3 -c python3 script.py`, or `nix run nixpkgs#hello`. `nix build`/`nix develop` work as well.
  - Don't start a `&&` chain with a command that may be missing (`command not found` would silently skip the rest). Check the real exit status of the command you care about (`Exit code N` is reported), not just an appended `echo "exit: $?"`.
  - You may want to save references to Nix packages in `$TMPDIR`, for example via `nix build --out-link $TMPDIR/...` and use them as `$TMPDIR/.../bin/...`.
  - If it becomes apparent that a package is useful for the project in general, add it to the dev shell and it may become available once accepted by the user.
- There is no root, `sudo`, `docker`, or user namespace support (`unshare`, nested containers, and most `setuid` programs fail).
