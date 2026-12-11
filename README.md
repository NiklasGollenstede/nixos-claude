
# Sandboxed Claude Code for NixOS

This repository installs and configures [Claude Code](https://code.claude.com/) for safe work with local workspaces, using [blinders](https://github.com/NiklasGollenstede/blinders), a sandboxing tool for untrusted code/agents with Nix.

`nixos-claude` offers three advantages, compared to just running `claude` from `environment.systemPackages`:
1. (System-wide) declarative configuration, with settings (including permissions and hooks), MCP servers, and instructions, with sane defaults and many footguns taken care of.
2. (Optional, default on) sandboxing that actually does something and still allows agents to get work done (with practically no prompts). Claude's own "sandbox" is a joke, and shell code filtering is a pipe dream.
3. (Optional) "branch mode" agent sessions, either explicitly or as agent toolset, allowing the agent to work on a temporary local repo fork, and giving the user the tools to review and merge the changes back.


## System Configuration

This requires the default `overlays` and `nixosModules` of this flake and its dependencies to be imported into your NixOS configuration (the `mkSystemsFlake` used in `./flake.nix` is one way to do that automatically).

With that, the most basic setup that already produces a functional and safe setup to use claude is:
```nix
{   programs.claude.enable = true;
    programs.claude.package = pkgs.claude-code; # (claude-code is unfree)
```
And then `nix run github:NiklasGollenstede/nixos-claude#blinders-init` to create (or update) a local `./.blinders/` state directory before using `claude` in a workspace.

Or a more elaborate example:
```nix
{   programs.claude.enable = true;
    programs.claude.package = pkgs.callPackage "${inputs.nixpkgs-unstable or inputs.nixpkgs}/pkgs/by-name/cl/claude-code/package.nix" { };
    programs.claude.blinders.requireLocalState = false; # allow claude to run in workspaces without initialization (see above), but with some features disabled
    programs.claude.blinders.ssh.enable = true; # let the agent ask you to establish SSH connections in its sandbox, securely using your SSH config and authentication
    programs.claude.ponytail.enable = true; # enable the popular ponytail skillset (to be used explicitly, or ...)
    programs.claude.ponytail.asPlugin = true; # (default) ... enabled by default, plus its UI extensions
    programs.claude.settings.permissions.deny.Read."//**/.my-secrets" = true; # (example) deny (Read) tool access to files
    programs.claude.blinders.forShells.args = [ "--hide-glob=?**/.my-secrets" ]; # same also for the shell (Bash) tool (but the files/dirs have to exist when the call starts)
    programs.claude.instructions = "plz be smart"; # system-wide instructions, to describe your policies and preferences

    # Use Claude Code in the VSCode extension, with all settings applied:
    environment.systemPackages = lib.optionals (inputs?nix-vscode-extensions) [
        (pkgs.vscode-with-extensions.override { vscodeExtensions = [
            pkgs.nix-vscode-extensions.vscode-marketplace.anthropic.claude-code # patched if present
        ]; })
    ];

    programs.claude.allowInHome = true; # (NOT default) if you are feeling lucky
```
See [`./modules/programs/claude.nix`](./modules/programs/claude.nix) for all options.


## Default Sandboxing

With the module enabled, `claude` by default still runs on the host, in the current project workspace, but with every shell (`Bash` tool) wrapped in a blinders sandbox.
Its other tools (file reads/edits, web access, MCP servers, hooks, ...) are restricted with Claude Code's managed settings (`programs.claude.settings.permissions` and `.hooks`).

While the tool permissions are global (or amended by claude settings files, if you allow those), there are three possible sources for the sandbox settings: global, ad-hoc, or project flakes.

* If no local `.blinders/` state directory exists (and `programs.claude.blinders.requireLocalState` is explicitly false), claude will automatically use a global sandbox profile (`programs.blinders.system-profile`) and sane sandbox arguments.
* If you want to customize the sandbox outside a flake repo (what you are willing to add outputs to), use `nix run github:NiklasGollenstede/nixos-claude#blinders-init`.
You can specify the flake output path to any devShell (like `.#default` or `nixpkgs#that-package`) as the `--dev-shell=` argument to have that env inside the sandbox, and you can add sandbox arguments to `.blinders/blinders-args` (see `blinders --args-from-file`).
* If you are working in a Nix Flake repo that you can modify, use `mkBlindersClaudeInitApp` for much more customizability (and branch mode, below).
See [`./example/project/flake.nix`](./example/project/flake.nix) for a complete example (`nix flake init --template github:NiklasGollenstede/nixos-claude`).

Note that while the default sandbox is safer than running agents' shells without confinement (or claude's own "sandbox"), it is not bulletproof.
Especially write access tho the workspace via the `Bash` tool is unsafe (for example, agents can plant symlinks to bypass `Read` permissions).
Therefore, it is strongly recommended to keep the workspace read-only (as it is by default).
The `programs.claude.blinders.helpers` MCP server (unless explicitly disabled) provides agents with tools (`Copy`, `Move`, `Delete`, and `FlakeAdd`) to safely (/safer) work around the read-only `Bash`-cwd, according to your `programs.claude.settings.permissions.deny.{Edit,Read}` rules, and still get all legitimate work done.
[`./modules/programs/blinders-for-claude.md`](./modules/programs/blinders-for-claude.md) and [`./modules/programs/blinders-helpers-for-claude.md`](./modules/programs/blinders-helpers-for-claude.md) automatically tell agents how to deal with NixOS and this restricted environment.


## Branch Mode

Branch mode is meant to close that gap.
Here, `claude` runs in a temporary fork of the (Git) repository, entirely inside a blinders sandbox, in which it has complete control over its private workspace.
Completed work can be (optionally and manually) reviewed and merged back (with tooling assistance).
The recommended workflow is as follows:

0. Use [`lib.claude.mkBlindersClaudeInitApp`](./lib/claude.nix) in the project's `flake.nix`, then run it (`nix run .#init`) to create a `.blinders` state directory, with [`blinders-claude`](./pkgs/scripts/blinders-claude.sh) as `./.blinders/bin/claude`.
1. Run `./.blinders/bin/claude $feature` to start a new agent session for `feature`.
2. Prompt the agent, and ask it to commit when done (or in between):
	* Quitting the agent will auto-commit any left over changes and pull them to the `blinders/$feature` branch.
	* Alternatively, ask the agent to commit and `./.blinders/bin/claude --pull [$feature]` to pull explicitly.
	* Optionally run `./.blinders/bin/claude --rebase=main $feature` and ask the agent to `/rebase`.
3. (Manually) review the changes in the `blinders/$feature` branch, and either:
	* `./.blinders/bin/claude --accept --drop $feature` to merge and clean up, or
	* go back to step 1 (on existing branches, sessions are resumed) or step 2.

See [`./.blinders/bin/claude --help`](./pkgs/scripts/blinders-claude.sh) and [`./.blinders/bin/blinders --help`](https://github.com/NiklasGollenstede/blinders/blob/main/pkgs/scripts/blinders.sh) for more details.

With `programs.claude.blinders.branchAgents.enable` (the default), in-workspace agents can also start, wait for, and pull branch-mode agents as a kind of sub-agents, via the [`blinders-subagent-mcp`](./pkgs/scripts/blinders-subagent-mcp.sh) server.


## SSH MCP Server

With `programs.claude.blinders.ssh.enable`, in-workspace agents can (after confirmation) get SSH connections to hosts from your SSH config. The connections are established in a dedicated sandbox and then moved to the agent sandbox, so the agents never get your credentials.
This uses the [`blinders-ssh` MCP server](https://github.com/NiklasGollenstede/blinders/blob/main/pkgs/scripts/blinders-ssh-mcp.sh), see [here for details](https://github.com/NiklasGollenstede/blinders/blob/main/pkgs/scripts/blinders-ssh-mcp.md).
With `blinders-claude`/`./.blinders/bin/claude`, this can be used via `--ssh=host1 --ssh=host2 ...` arguments, see its `--help` for details.


## License

All files in this repository ([`nixos-claude`](https://github.com/NiklasGollenstede/nixos-claude)), except `./LICENSE`, are authored by the authors of this repository, and are copyright 2026 - present Niklas Gollenstede.
The software in this repository may be used under the terms of the MIT license, as detailed in [`./LICENSE`](./LICENSE).

This license applies to the files in this repository only.
Any external packages are built from sources that have their own licenses, which should be the ones indicated in the package's metadata.
