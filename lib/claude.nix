dirname: inputs: let
    lib = inputs.self.lib.__internal__;
in {

    ## Same as `blinders.lib.mkBlindersInitApp` (see there for all arguments), but additionally:
    #  * installs `blinders-claude` as `./.blinders/bin/claude` (bound to the project's blinders state and arguments),
    #  * enables »profiles.blinders.claude« in the blinders profile (`config`),
    #  * and, if Claude Code is used (»--claude«), configures the project's agent memory and plans to be kept in `./.claude-md/` (for in-workspace use, see »programs.claude«).
    #  Note that the flake's `inputs` must include both `blinders` and this flake, such that their packages are available in `pkgs` and their modules in the profile.
    #  Example usage:
    #    flake.nix: outputs = inputs@{ }: (inputs.claude.lib.mkBlindersClaudeInitApp { inherit inputs; })
    #    CLI $ nix run .#init # creates a ./.blinders/ state directory, by default in the repo root
    #    CLI $ ./.blinders/bin/claude $branch # launch a Claude Code session in branch mode
    mkBlindersClaudeInitApp = {
        inputs,
        args ? [ ],
        extraArgs ? { },
        extraBins ? { ... }: { },
        extraSetup ? pkgs: ":",
        description ? "Initialize blinders (with Claude Code integration) for this project.",
    ... }@extra: inputs.blinders.lib.mkBlindersInitApp (extra // { # (not »lib.blinders«, which would (when used in this flake's outputs) evaluate »inputs.self« too early)
        inherit description;
        config = { _file = "${dirname}/claude.nix#mkBlindersClaudeInitApp"; imports = [ (extra.config or { }) ]; profiles.blinders.claude.enable = true; };
        extraArgs = {
            "--claude" = "Whether to assume that Claude Code is used (in the workspace, with »programs.claude«). Defaults to detecting whether »claude« is available as command.";
        } // extraArgs;
        extraBins = ctx@{ pkgs, baseArgs, userArgs, ... }: {
            claude = pkgs.blinders-claude.override (old: {
                context.args = (old.context.args or { }) // {
                    binaryName = "./.blinders/bin/claude";
                    forceLocalState = true; # (insist on using the ».blinders/« dir it is installed in for the --profile, --env and --state)
                    blindersArgs = (old.context.args.blindersArgs or [ ]) ++ baseArgs ++ [ "--no-shared-tmp" ] ++ userArgs; # (not »readonlyArgs«: branch mode works on its own repo clone, which must be writable)
                };
            });
        } // (extraBins ctx);
        extraSetup = pkgs: ''
            ( ${if lib.isFunction extraSetup then extraSetup pkgs else extraSetup} ) || exit
            # bash

            cd .. || exit # (to the root of the workspace)
            claude= ; if [[ ''${args[claude]:-} ]] || { [[ ! -v args[claude] ]] && command -v claude &>/dev/null ; } ; then claude=1 ; fi
            if [[ $claude ]] ; then
                # "claudeCode.environmentVariables": can only be set globally, so see ../modules/programs/claude.nix to set the CLAUDE_CODE_SHELL_PREFIX env var for the spawned shells
                printf '\nLooks like you are using `claude` (Code). To use it in this workspace with blinders, enable »programs.claude.enable« in your NixOS configuration. To use it in branch mode, see `./.blinders/bin/claude --help`.\n' >&2
                # Claude's auto memory defaults to »~/.claude/projects/*/memory/« (and plans to »~/.claude/plans/«), but all ».claude/« dirs should not be writable by the agent (they contain settings). So keep the memory (and plans and other agent-written markdown, see ../modules/programs/blinders-for-claude.md) in the project instead:
                memoryDir=$( ${pkgs.jq}/bin/jq -r .autoMemoryDirectory .claude/settings.local.json 2>/dev/null ) || true
                plansDir=$( ${pkgs.jq}/bin/jq -r .plansDirectory .claude/settings.local.json 2>/dev/null ) || true
                if [[ -v args[create-settings] && ''${args[create-settings]} == "" ]] ; then
                    : # --no-create-settings: skip silently
                elif [[ ! ''${args[create-settings]:-} && (
                    ($memoryDir && $memoryDir != null && $memoryDir != "$PWD/.claude-md/memory")
                    || ($plansDir && $plansDir != null && $plansDir != "$PWD/.claude-md/plans")
                ) ]] ; then
                    printf 'Note: Not changing the existing »autoMemoryDirectory« (%s) or »plansDirectory« (%s) in %s/.claude/settings.local.json.\n' "$memoryDir" "$plansDir" "$PWD" >&2
                else
                    if [[ ! -e .claude-md ]] ; then
                        mkdir -p .claude-md || exit
                        #printf '*\n' > ./.claude-md/.gitignore || exit
                        ( cd .claude-md && git init ) || exit
                    fi
                    mkdir -p .claude-md/memory .claude-md/plans || exit
                    mkdir -p .claude || exit
                    [[ -e .claude/.gitignore ]] || printf '.gitignore\n' >.claude/.gitignore || exit
                    grep -qsxF 'settings.local.json' .claude/.gitignore || printf 'settings.local.json\n' >>.claude/.gitignore || exit
                    if [[ -e .claude/settings.local.json ]] ; then
                        ${pkgs.jq}/bin/jq --arg cwd "$PWD" '.autoMemoryDirectory //= $cwd+"/.claude-md/memory" | .plansDirectory //= $cwd+"/.claude-md/plans"' .claude/settings.local.json >.claude/settings.local.json.tmp && mv .claude/settings.local.json{.tmp,} || exit
                    else
                        ${pkgs.jq}/bin/jq -n --arg cwd "$PWD" '{ autoMemoryDirectory: $cwd+"/.claude-md/memory", plansDirectory: $cwd+"/.claude-md/plans" }' >.claude/settings.local.json || exit
                    fi
                fi
            fi
        '';
    });

}
