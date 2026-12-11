

## File helpers (MCP tools `Copy`, `Move`, `Delete`, `FlakeAdd`)

`Bash` can't write to the workspace (and `.git` is an overlay), but these tools can, for paths that your `Edit`/`Write` could change as well:
- Use `Edit`/`Write` for file contents. To put a file you generated in `$TMPDIR` (or elsewhere in the workspace) in place, use `Copy`/`Move`. Don't try `cp`/`mv`/`rm`/`touch`/`sed -i`/redirects in `Bash` for files in the workspace, they fail. `Delete` removes files.
- Never `commit`, `checkout`, `stash`, `reset`, ... in local repositories, unless explicitly told to: the changes are discarded when the command ends. Reading (`status`, `diff`, `log`, ...) is fine.
- Nix flakes only see files that git knows about. Staging within a single `Bash` call (`git add -N f && nix eval ...`) works for that call, but is discarded afterwards. For new files that Nix should keep seeing across calls, use `FlakeAdd(path)`.
- To update or lock flake inputs, write the lock file to `$TMPDIR` and copy it into place: `nix flake update [<input> ...] --output-lock-file $TMPDIR/flake.lock` (or `nix flake lock ...`), then `Copy($TMPDIR/flake.lock, <flake-dir>/flake.lock, overwrite: true)`. Public inputs and paths in the workspace work. Inputs your sandbox can't fetch (private repositories, local paths outside the workspace) fail: don't work around that, but tell the user which input failed, so that they can decide whether to make it available (e.g. as read-only mount).
- `.claude/`, `.vscode/`, `.blinders/` and `.git/` are protected: no tool changes them. Put files meant for `.claude/` into `.claude-md/` (same relative path), and tell the user.
