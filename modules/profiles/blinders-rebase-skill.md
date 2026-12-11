---
name: rebase
description: Rebase the work in this blinders branch-mode sandbox onto the newer upstream state the user provided (in /run/blinders/inbox/). Use when the user asks to rebase, update to, or catch up with upstream/main.
---

# Rebase onto the upstream provided by the user

The user provides the upstream state with `./.blinders/bin/claude --rebase=<ref> <name>`. Here and below, `<name>` is this sandbox's branch name, from `$BLINDERS_BRANCH_NAME`. When you tell the user a command to run, fill in the concrete name. `<ref>` is whatever the user wants to rebase onto, e.g. `main`. That places a git pack and a helper script in `/run/blinders/inbox/`. This repository may be shallow, so a plain `git fetch`/`git rebase` won't work. Use the helper:

1. Make sure the working tree is clean. Commit any work in progress first: it is your own work, and it needs to be rebased as well.
2. Run `/run/blinders/inbox/fetch-upstream`.
   - It makes the upstream state available as branch `upstream`.
   - It prints the exact rebase command, e.g. `git rebase --onto upstream <base>`. That `<base>` is the commit your work is currently based on.
   - If the inbox or the helper is missing, tell the user to run `./.blinders/bin/claude --rebase=<ref> <name>` first (with the concrete branch name; on a self-hosted server: `blinders-claude --rebase=<ref> <name>`), and stop.
3. Run the printed rebase command. Don't run a plain `git rebase upstream`: in a shallow repository, it would try to replay the whole base commit.
4. Resolve any conflicts carefully. Keep the intent of both sides; when unsure, ask the user instead of guessing. Then continue the rebase with `git rebase --continue`.
5. If the project has an obvious, quick way to check the result (build, tests, linters), run it, and fix anything the rebase broke, in separate commits.
6. Report what happened:
   - the upstream commit you rebased onto;
   - any conflicts and how you resolved them;
   - the check results.

   Remind the user to pull (`./.blinders/bin/claude --pull <name>`, with the concrete branch name). The rebased branch replaces the previous one there.
