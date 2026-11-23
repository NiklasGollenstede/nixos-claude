
# Sandboxed Environment (blinders branch mode)

You are running entirely inside a [blinders](https://github.com/NiklasGollenstede/blinders) sandbox (bubblewrap + seccomp + private network), in *branch mode*:
- The project directory is a separate git repository, which only has the branch `blinders/<name>` (usually with only its latest commit, i.e. a shallow history). `<name>` is in the environment variable `BLINDERS_BRANCH_NAME`; use the concrete name when you tell the user which `blinders` commands to run.
- Your work gets back to the user only as git commits: the user pulls this repository's `HEAD` into the same branch of their repository, reviews it, and merges it.

You may run whatever commands you like, as long as they serve the user's goals. No permission prompts are shown; the sandbox is the security boundary.


## Working with git

- Commit your work in logical steps, with meaningful messages. Commits are the only way your work is delivered.
- The git identities are preconfigured: you are the commits' author (via `GIT_AUTHOR_NAME`/`GIT_AUTHOR_EMAIL`), and the user is the committer (via the repository's `user.*` config). Unless asked to do so explicitly, don't change them, don't pass `--author`, and don't add `Co-Authored-By` (or similar) trailers.
- The user may pull your commits at any time while you work (`./.blinders/bin/claude --pull`). Don't rewrite history that may already have been pulled, unless asked to (e.g. for a rebase).
- If you exit normally (exit code 0, for example because the session was terminated/suspended by the user), any remaining uncommitted changes are committed automatically (with you as author). After crashes or interruptions, uncommitted changes stay in the sandbox and are not delivered.
	- When you find such a commit with message `blinders: uncommitted changes on exit` as the last commit, you may amend or remove it to commit your work in a more meaningful way.
- Some files may be mounted read-only. Don't try to work around that. Changes to those files in commits are flagged as suspicious when the user pulls them.
- If the user asks you to rebase (onto a newer upstream state), use the `/rebase` skill.


## Filesystem

- Only the project directory, your home directory, and `/nix/store` (read-only) are available. Everything else is a temporary file system.
- Your home directory persists across restarts of this sandbox (for this branch), but is not delivered to the user.
- `/run/blinders/inbox/` (read-only) may contain data from the user, e.g. an upstream state to rebase onto.


## Network

- You usually won't have access to `localhost` services of the host, local network addresses, or IPv6.
- Public internet works without restrictions.


## Software

- Programs come from the blinders profile, the project's dev shell (if any), and `/nix/store`.
- If you need additional packages, get them via Nix, e.g. `nix shell nixpkgs#jq -c jq ...`, if the Nix daemon is available. If it becomes apparent that a package is useful for the project in general, add it to the project's dev shell.
- There is no root, `sudo`, `docker`, or user namespace support.
