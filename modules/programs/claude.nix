dirname: inputs: moduleArgs@{ config, options, pkgs, lib, ... }: let lib = inputs.self.lib.__internal__; in let
    types = moduleArgs.lib.types;
    cfg = config.programs.claude;
in {

    options = { programs.claude = {

        enable = lib.mkEnableOption ''
            system-managed configuration for Claude Code.
            By default, claude will only be allowed to read the nix store and the workspace and be denied writes to some critical files in the latter; web search and fetch are allowed; and all shell commands are auto-approved but sandboxed using blinders, by default requiring its local state (see `mkBlindersClaudeInitApp` and `.blinders.requireLocalState`).
            Note that the system config takes exclusive control over many aspects of Claude Code's behavior (other configuration sources are ignored or fail)
            Note that these settings do not apply to `claude` run in sandboxes or containers.
        '';
        settings = lib.mkOption {
            description = ''
                Claude Code managed settings to write to `/etc/claude-code/managed-settings.json`.
                Defaults to auto-approving all (sandboxed) commands, scoping file tool access to the project plus `/nix/store`, and denying edits to blinders/agent/editor config. Attributes set to `null` are omitted (e.g. to remove a default).
                The permission rule lists `permissions.{allow,ask,deny}` are attribute sets here (to make them easier to modify): `<tool> = true;` becomes the rule `"<tool>"`, and `<tool>."<specifier>" = true;` becomes `"<tool>(<specifier>)"`. Set a rule to `false` to remove it (the defaults are set with `mkDefault`).
            '';
            type = types.submodule { freeformType = (pkgs.formats.json { }).type; options.permissions = lib.mkOption {
                description = "Claude Code's `permissions` settings.";
                type = types.submodule { freeformType = (pkgs.formats.json { }).type; options = lib.genAttrs [ "allow" "ask" "deny" ] (kind: lib.mkOption {
                    description = "Permission rules to `${kind}`, as `{ <tool> = true; }` or `{ <tool>.\"<specifier>\" = true; }`.";
                    type = types.attrsOf (types.either types.bool (types.attrsOf types.bool)); default = { };
                    example = { Bash = true; Read."//nix/store/**" = true; WebFetch = false; };
                }); };
                default = { };
            }; };
            default = { };
        };
        mcpServers = lib.mkOption {
            description = ''
                MCP servers (as in `.mcp.json`'s `mcpServers`) to write to `/etc/claude-code/managed-mcp.json`.
            '';
            type = types.attrsOf (pkgs.formats.json { }).type; default = { };
            example = { github = { type = "http"; url = "https://api.githubcopilot.com/mcp/"; }; };
        };
        instructions = lib.mkOption {
            description = "Instructions for Claude Code (all its agents in all projects) that explain the sandboxed environment, written to `/etc/claude-code/CLAUDE.md`.";
            type = types.lines; default = "";
        };
        skills = lib.mkOption {
            description = ''
                Skills to install as managed skills (available to all agents in all projects), as `<name> = <dir>;`, where `<dir>` contains a `SKILL.md` (and possibly other files), which gets copied to `/etc/claude-code/.claude/skills/<name>/`.
                Set a skill to `null` to remove it (e.g. one added by `.ponytail.enable`).
            '';
            type = types.attrsOf (types.nullOr types.path); default = { };
            example = lib.literalExpression ''{ my-skill = ./skills/my-skill; ponytail-gain = null; }'';
        };
        ponytail = {
            enable = lib.mkEnableOption "[ponytail](https://github.com/DietrichGebert/ponytail): skills (`/ponytail`, `/ponytail-{audit,debt,gain,help,review}`) that make Claude prefer minimal solutions";
            asPlugin = (lib.mkEnableOption ''
                installing ponytail fully, as Claude Code plugin (enabled by the managed settings, from a local marketplace in the nix store), instead of only its skills as managed skills (see `.skills`).
                Additionally to the skills, this enables its lifecycle hooks, which inject the ponytail rules (and a map of the project's code) into every session and sub-agent and track the level set with `/ponytail <level>` (in `~/.claude/` and `~/.config/ponytail/`), and its "band" (a row above the prompt, and a task board).
                The hooks (as rewritten to run with nixpkgs' `node`) and the band run unsandboxed, as part of the `claude` process, and run `git` in the project.
            '') // { default = true; example = false; };
        };
        package = lib.mkPackageOption pkgs "claude-code" { nullable = true; default = null; example = "pkgs.claude-code"; extraDescription = ''
            If set, this package is added to the system PATH with high priority.
            Other options may modify this package (see `.disallowLocalSettings`).
        ''; };
        disallowLocalSettings = lib.mkEnableOption "launching `claude` (when using `.package`) with only user (and managed) settings, i.e. ignoring local `.claude/*` files. This is highly advisable unless writes to `.claude/*` are disabled for all tools (`Edit` and `Bash`), which they are by default";
        allowInHome = lib.mkEnableOption "allowing `claude` to be launched from the home directory (or any parent of it). This is inadvisable, since it would give Claude Code's file tools access to almost everything in the home dir.";
        blinders = {
            requireLocalState = (lib.mkEnableOption ''
                requiring a local blinders state directory (`.blinders/`, see `mkBlindersClaudeInitApp`) in (a parent of) all directories in which `claude` may be started (with `.forShells.enable`).
                When disabled, workspaces without `.blinders/` use `programs.blinders.package` and `.system-profile` with some default arguments (`.claude/` and `.vscode/` read-only, `.git/` overlaid, and `--nix`; add `--no-nix` to `.forShells.args` if the user is a trusted Nix user) and Claude Code's working dir as sandboxed `--dir`
            '') // { default = true; example = false; };
            forShells = {
                enable = (lib.mkEnableOption "using the blinders program for Claude Code's spawned shells.") // { default = true; example = false; };
                args = lib.mkOption {
                    description = "Additional arguments to bind to the blinders program for Claude Code's spawned shells.";
                    type = types.listOf types.str; default = [ ]; example = [ "--nix" "--tty" ];
                };
            };
            branchAgents = {
                enable = (lib.mkEnableOption "the `blinders-subagent` MCP server (`blinders-subagent-mcp`, see `.mcpServers`), which lets agents start branch-mode agents (`./.blinders/bin/claude` sessions, see `mkBlindersClaudeInitApp`) in the background, and query their status and results. Starting an agent requires confirmation (by default). This only works in workspaces that have a local blinders state (see `.requireLocalState`)") // { default = true; example = false; };
                maxAgents = lib.mkOption {
                    description = "Maximum number of concurrently running branch-mode agents (per workspace) that can be started via the MCP server.";
                    type = types.ints.unsigned; default = 4;
                };
            };
            helpers = {
                enable = (lib.mkEnableOption ''
                    the `blinders-helpers` MCP server for workspaces that are read-only for the `Bash` tool: `Copy`, `Move`, and `Delete` let the agent operate on files it may `Read` or `Edit`, and `FlakeAdd` lets the agent add file paths (but not their contents) to the git index for Nix operations.
                    The server enforces the (file tool) rules in `permissions.deny.{Edit,Read}` itself (which therefore may currently only use specifiers of the forms `//**/NAME`, `//**/NAME/**`, and `//**/NAME*`), and only touches the workspace and the agent's `TMPDIR`.
                    `FlakeAdd` runs the user's `git` in a repository of the workspace, so the user is asked to approve each repository once (by `flake-add-hook`), and the approvals are remembered in `~/.claude/blinders/flake-add-repos.json` (as long as the `.git` of the repository is not replaced). Remove entries from there to revoke an approval
                '') // { default = true; example = false; };
                maxSizeMiB = lib.mkOption {
                    description = "Maximum size (in MiB) of the files and directory trees that `Copy` and `Move` handle.";
                    type = types.ints.positive; default = 256;
                };
            };
            ssh = {
                enable = lib.mkEnableOption ''
                    the `blinders-ssh` MCP server (`blinders-ssh-mcp`), which lets agents (after confirmation) use SSH connections to hosts from the user's SSH config, without access to the credentials.
                    Each connection gives the agent everything the remote account can do. See `blinders-ssh-mcp.md` (next to `blinders-ssh-mcp.sh` in the blinders repo) for details.
                    The SSH masters run in sandboxes configured like the agent's shells (the workspace's `./.blinders/bin/blinders`, or the fallback described in `.requireLocalState`), so this requires `.forShells.enable`. The blinders profile should enable `profiles.blinders.ssh` (which `profiles.blinders.claude` does by default).
                    Approval is cached per host and session, to allow reconnects after connection drops or session resumption. Ask the agent to `disconnect-permanently <host>` and check the log to see that the tool was called
                '';
                hosts = lib.mkOption {
                    description = "Extended regular expression that hosts (as passed by the agent: `alias` or `user@alias`) must fully match to be connected to. `null` allows all aliases from the SSH config, with any user.";
                    type = types.nullOr types.str; default = null; example = "build-.*|lab";
                };
                blindersArgs = lib.mkOption {
                    description = "Additional (long form) arguments for the blinders sandboxes of the SSH masters (on top of the workspace's configuration). The direct target of allowed connections is implicitly added as »--net-allow=ip:port«.";
                    type = types.listOf (types.strMatching "--[^-].*"); default = [ ]; example = [ "--net=host" ];
                };
            };
        };
        patchVSCodeExtension = (lib.mkEnableOption "an overlay that replaces the `claude` binary bundled with the Claude Code VS Code extension by the (wrapped) `.package`. This applies to `pkgs.vscode-extensions` and (if its overlay is applied before this one) to all sets from `github:nix-community/nix-vscode-extensions`") // { default = true; example = false; };
    }; };


    config = lib.mkMerge [ ({

        ${if options?programs.blinders.system-profile then "programs" else null}.blinders = { # (if the blinders module is used at all)
            # For branch-mode agents (and others running fully inside the sandbox) using the system-wide blinders profile:
            system-profile.config.profiles.blinders.claude.enable = lib.mkIf cfg.enable true;        };

        assertions = let
            deny = cfg.settings.permissions.deny or { };
            helperSpecPattern = "//\\*\\*/[A-Za-z0-9_.-]+(\\*|/\\*\\*)?"; # (see »--deny-edit« of »blinders-helpers-mcp«)
            specsOf = tool: let rules = deny.${tool} or { }; in if builtins.isAttrs rules then lib.attrNames (lib.filterAttrs (_: v: v == true) rules) else lib.optional (rules == true) ""; # (»""« for the bare »<tool> = true«)
            unsupported = lib.concatMap (tool: map (spec: "${tool}(${spec})") (lib.filter (spec: builtins.match helperSpecPattern spec == null) (specsOf tool))) [ "Edit" "Read" ]
            ++ lib.concatMap (tool: map (spec: "${tool}(${spec})") (specsOf tool)) [ "Write" "MultiEdit" "NotebookEdit" ]; # (these would have to be mirrored as »Edit«)
        in [ {
            assertion = cfg.blinders.ssh.enable -> cfg.blinders.forShells.enable;
            message = "»programs.claude.blinders.ssh« requires ».forShells.enable«.";
        } {
            assertion = cfg.blinders.helpers.enable -> unsupported == [ ];
            message = "»programs.claude.blinders.helpers« (the `blinders-helpers` MCP server) can only enforce `permissions.deny.{Edit,Read}` rules of the forms »//**/NAME«, »//**/NAME/**«, and »//**/NAME*« (NAME in »[A-Za-z0-9_.-]+«), and no `Write`/`MultiEdit`/`NotebookEdit` deny rules. Unsupported rules: ${lib.concatStringsSep ", " unsupported}. Rewrite them, or disable ».helpers.enable«.";
        } ];

    }) (let
        forShells = cfg.blinders.forShells; branchAgents = cfg.blinders.branchAgents; helpers = cfg.blinders.helpers;

        # For workspaces without local blinders state (see ».blinders.requireLocalState«): the system's blinders, with the protective arguments »mkBlindersInitApp« binds (as far as they don't need the state dir), and (implicitly)the system profile:
        fallback-blinders = if cfg.blinders.requireLocalState then null else lib.getExe (config.programs.blinders.package.override (old: {
            context.args = (old.context.args or { }) // { boundArgs = (old.context.args.boundArgs or [ ]) ++ [
                "--read-only-glob=?**/.claude/" "--read-only-glob=?**/.vscode/" "--overlay-glob=?**/.git/"
                "--nix" "--profile=${config.programs.blinders.system-profile.config.system.build.toplevel}"
            ]; };
        }));
        use-local-blinders = pkgs.use-local-blinders.override (old: { context.args = (old.context.args or { }) // { fallback = fallback-blinders; }; });

        blinders-subagent = {
            command = "${pkgs.blinders-subagent-mcp}/bin/blinders-subagent-mcp";
            args = [ "--max-agents=${toString branchAgents.maxAgents}" ];
        };

        useSSH = cfg.blinders.ssh; sshPackage = config.programs.ssh.package;
        sharedTmpKeys = "CLAUDE_CODE_SESSION_ID=CLAUDE_SID:CLAUDE_PID:PWD"; # (the SSH and helpers MCP servers have to find the same TMPDIR)

        denySpecs = tool: let rules = cfg.settings.permissions.deny.${tool} or { }; in if builtins.isAttrs rules then lib.attrNames (lib.filterAttrs (_: v: v == true) rules) else [ ]; # (the assertion on ».helpers« rejects other forms)
        blinders-helpers = {
            command = "${pkgs.blinders-helpers-mcp}/bin/blinders-helpers-mcp";
            args = [ "--shared-tmp=${sharedTmpKeys}" "--max-size-mib=${toString helpers.maxSizeMiB}" ] ++ (map (spec: "--deny-edit=${spec}") (denySpecs "Edit")) ++ (map (spec: "--deny-read=${spec}") (denySpecs "Read"));
        };
        # Hook for »FlakeAdd« of »blinders-helpers«, which runs the user's »git« in a repository of the workspace. The user approves each repository once; approvals are kept in »~/.claude/blinders/flake-add-repos.json« (outside the agent's reach) as »{ "<repo>": <birth time of its .git> }«, so replacing the ».git« revokes them.
        # * »PreToolUse«: allows approved repositories, otherwise asks. Uses the server itself (»--repo-of«) to find the repository, and denies if that fails;
        # * »PostToolUse«: records the repository (the call only ran if the user approved it, or it was approved already).
        flake-add-hook = pkgs.writeShellScript "claude-flake-add-hook" ''
            set -u -o pipefail # bash
            jq=${pkgs.jq}/bin/jq ; input=$( cat ) || input={}
            function get { $jq -r "$1 // \"\" | tostring" <<<"$input" 2>/dev/null ; } # 1: jq path
            event=$( get .hook_event_name ) ; cwd=$( get .cwd ) ; path=$( get .tool_input.path )
            function decide { $jq -nc --arg d "$1" --arg r "$2" '{ hookSpecificOutput: { hookEventName: "PreToolUse", permissionDecision: $d, permissionDecisionReason: $r } }' ; exit 0 ; } # 1: decision, 2: reason
            list=''${CLAUDE_CONFIG_DIR:-$HOME/.claude}/blinders/flake-add-repos.json
            out= ; if [[ $cwd && -d $cwd && $path ]] ; then out=$( cd "$cwd" && ${lib.escapeShellArgs ([ blinders-helpers.command ] ++ blinders-helpers.args)} --repo-of="$path" 2>&1 ) ; fi
            btime=''${out%%/*} ; repo=/''${out#*/} # (output is »<btime><absolute repo path>«, and »/« is the one character that can't be in a path segment)
            if [[ $out != *?/* || ! $btime =~ ^[0-9]+$ ]] || (( btime == 0 )) ; then # (no repository, or no birth time to recognize it by)
                if [[ $event == PreToolUse ]] ; then decide deny "FlakeAdd: ''${out:-Failed to find the repository of »$path«.}" ; fi ; exit 0
            fi
            case $event in
                PreToolUse)
                    known=$( $jq -r --arg r "$repo" '.[$r] // "" | tostring' "$list" 2>/dev/null ) || known=
                    if [[ $known == "$btime" ]] ; then decide allow "You approved FlakeAdd in »$repo« earlier." ; fi
                    decide ask "$( printf '%s\n' "$repo: Is this a legit git repository?" "An agent wants to add a new (empty) file in this repo for the first time (presumably to make it visible to Nix)." "Allowing this lets this and future agents add (empty, intent-to-add) entries for new files to the git index of this repository, by running git on the host with the repository's configuration. You are asked once per repository (remembered in $list)." )"
                ;;
                PostToolUse)
                    mkdir -p -m 700 -- "''${list%/*}" && (
                        ${pkgs.util-linux}/bin/flock 9 && { if [[ -s $list ]] ; then cat -- "$list" ; else echo '{}' ; fi ; } | $jq --arg r "$repo" --argjson b "$btime" '. + { ($r): $b }' >"$list.tmp" && mv -f -- "$list.tmp" "$list"
                    ) 9>>"$list.lock" ; exit 0
                ;;
            esac
        '';
        blinders-ssh = {
            command = "${pkgs.blinders-ssh-mcp.override (old: { context = (old.context or { }) // { pkgs = pkgs // { openssh = sshPackage; blinders = use-local-blinders; }; }; })}/bin/blinders-ssh-mcp";
            args = [ "--shared-tmp=${sharedTmpKeys}" ] ++ (lib.optional (useSSH.hosts != null) "--hosts=${useSSH.hosts}") ++ (map (arg: "--blinders-${lib.removePrefix "--" arg}") useSSH.blindersArgs);
        };
        # Makes »ssh« (and scp/rsync/git) in the shells use the connections »blinders-ssh-mcp« moves into the TMPDIR, and explains how to get one otherwise:
        agent-ssh-config = pkgs.writeText "blinders-agent-ssh-config" ''
            Host *
              User -
              ControlMaster no
              ControlPath ''${TMPDIR}/ssh/%r@%n
              ProxyCommand sh -c 'h=%r@%n ; [ "%r" = - ] && h=%n ; echo "No SSH connection to $h. Ask for one with the MCP tool connect(host=$h)." >&2 ; exit 1'
        ''; # (»User -« marks connections without explicit user (»-@host«, see »blinders-ssh-mcp«); multiplexed sessions ignore the client's user anyway)
        # Hook for the »blinders-ssh« tools, which remembers the hosts the user approved »connect« to in this session, as files »$XDG_RUNTIME_DIR/claude-ssh-approved/<session>/<host>« (outside the agent's reach):
        # * »PreToolUse« of »connect«: allows approved hosts, otherwise asks, explaining (in the permission dialog) where the connection would go and what it grants;
        # * »PostToolUse« of »connect«: marks the host as approved (the call only ran if the user approved it, or it was approved already);
        # * »PreToolUse« of »disconnect-permanently«: revokes the approval, which shows in the log.
        # Without »$XDG_RUNTIME_DIR« (or a plausible session ID), nothing is remembered. (This replaces an »ask« rule, which would take precedence over the hook's »allow«.)
        ssh-connect-hook = pkgs.writeShellScript "claude-ssh-connect-hook" ''
            set -u -o pipefail # bash
            jq=${pkgs.jq}/bin/jq ; input=$( cat ) || input={}
            function get { $jq -r "$1 // \"\" | tostring" <<<"$input" 2>/dev/null ; } # 1: jq path
            event=$( get .hook_event_name ) ; tool=$( get .tool_name ) ; sid=$( get .session_id ) ; host=$( get .tool_input.host )
            function decide { $jq -nc --arg d "$1" --arg r "$2" '{ hookSpecificOutput: { hookEventName: "PreToolUse", permissionDecision: $d, permissionDecisionReason: $r } }' ; exit 0 ; } # 1: decision, 2: reason
            valid= ; if [[ $host =~ ^([A-Za-z0-9_][A-Za-z0-9._-]*@)?[A-Za-z0-9_][A-Za-z0-9._-]*$ ]] ; then valid=1 ; fi # (also a safe file name)
            mark= ; if [[ $valid && ''${XDG_RUNTIME_DIR:-} == /* && $sid =~ ^[A-Za-z0-9_-]+$ ]] ; then mark=$XDG_RUNTIME_DIR/claude-ssh-approved/$sid/$host ; fi

            case $event:$tool in
                PreToolUse:mcp__blinders-ssh__connect) # (»blinders-ssh-mcp« checks the host as well, but this rejects without asking)
                    if [[ ! $valid ]] ; then decide deny "»$host« is not a host alias (with optional »user@«)." ; fi
                    hostsRegex=${lib.escapeShellArg (toString useSSH.hosts)} # (»null« → empty)
                    if [[ $hostsRegex && ! $host =~ ^($hostsRegex)$ ]] ; then decide deny "»$host« is not one of the hosts allowed by »programs.claude.blinders.ssh.hosts«." ; fi
                    if [[ $mark && -e $mark ]] ; then decide allow "You approved connecting to »$host« earlier in this session." ; fi
                ;;
                PostToolUse:mcp__blinders-ssh__connect)
                    if [[ $mark ]] ; then mkdir -p -m 700 -- "''${mark%/*/*}" "''${mark%/*}" && : >"$mark" ; fi ; exit 0
                ;;
                PreToolUse:mcp__blinders-ssh__disconnect-permanently)
                    if [[ $mark && -e $mark ]] ; then rm -f -- "$mark" ; fi
                    decide allow "The current and session-cached permission to connect to »$host« via SSH is being revoked."
                ;;
                PreToolUse:*) decide ask "" ;;
                *) exit 0 ;;
            esac

            where= ; if [[ $valid ]] ; then
                where=$( ${pkgs.coreutils}/bin/timeout 10 ${sshPackage}/bin/ssh -G -- "$host" </dev/null 2>/dev/null | ${pkgs.gawk}/bin/awk '
                    $1 == "user" { u = $2 } $1 == "hostname" { h = $2 } $1 == "port" { p = $2 } $1 == "proxyjump" && $2 != "none" { j = " via " $2 }
                    END { if (h) printf "%s@%s:%s%s", u, h, p, j }
                ' ) || where=
            fi
            decide ask "$host''${where:+ ($where)}: This allows the agent's sandboxed shells to connect to the afore mentioned remote host via SSH in this session (or until revoked by asking to disconnect permanently), enabling them to run arbitrary commands and forward ports. Your keys and ssh-agent stay outside the agent's sandbox. Details: ${inputs.blinders}/pkgs/scripts/blinders-ssh-mcp.md"
        '';

        shellInit = pkgs.replaceVars ./claude-shell-init.sh { bfs = lib.getExe pkgs.bfs; ugrep = "${pkgs.ugrep}/bin/ugrep"; /* (not its »mainProgram« »ug«, which reads config files) */ rg = lib.getExe pkgs.ripgrep; };
        use-blinders-for-shells = pkgs.use-local-blinders.override (old: {
            context.args.fallback = fallback-blinders;
            context.args.blindersArgs = [
                "--shared-tmp=${sharedTmpKeys}" # share the TMPDIR between all shells of a session (see the »permissions.allow« below)
            ] ++ (lib.optional useSSH.enable "--mount=ro-cat:!${agent-ssh-config}:~/.ssh/config") ++ forShells.args; # (»preExec« appends the rest)
            context.args.preExec = ''
                # bash
                # Claude Code also starts stdio MCP servers through »CLAUDE_CODE_SHELL_PREFIX« (as »prefix '<command args>'«, with the server's »env«). The blinders MCP servers have to run unsandboxed, since they launch sandboxes. Only Claude Code sets the environment of this process (the agent's Bash commands only reach it as argument), so run the (fixed) server command, ignoring the argument, if »managed-mcp.json« sets the variable to the server's name:
                case ''${BLINDERS_MCP_SERVER:-} in
                    ${lib.optionalString branchAgents.enable ''
                        blinders-subagent) unset BLINDERS_MCP_SERVER ; exec ${lib.escapeShellArgs ([ "${blinders-subagent.command}" ] ++ blinders-subagent.args)} || exit ;;
                    ''}
                    ${lib.optionalString helpers.enable ''
                        blinders-helpers) unset BLINDERS_MCP_SERVER ; helpersServer=1 ;; # (run in a sandbox with a writable workspace, below)
                    ''}
                    ${lib.optionalString useSSH.enable ''
                        blinders-ssh) unset BLINDERS_MCP_SERVER ; exec ${lib.escapeShellArgs ([ "${blinders-ssh.command}" ] ++ blinders-ssh.args)} || exit ;;
                    ''}
                    "") ;; *) echo "blinders-for-claude: Unknown »BLINDERS_MCP_SERVER« »$BLINDERS_MCP_SERVER«." >&2 ; exit 126 ;;
                esac # bash
                # »claude« loads (unsandboxed) project settings from ».claude/« in its launch dir and the git root. Sandboxed commands could create those dirs (and settings files in them) if they don't exist yet. So create them here (in the cwd and its parents up to the sandbox root), so that they get mounted read-only (by the »--read-only-glob=?**/.claude/« that »mkBlindersInitApp« binds by default):
                dir=$PWD ; while true ; do
                    if [[ -L $dir/.claude ]] ; then echo "blinders-for-claude: Refusing to run, since »$dir/.claude« is a symlink." >&2 ; exit 126 ; fi
                    mkdir -p -- "$dir"/.claude || exit
                    if [[ $dir == "$repo" || $dir != ?*/* ]] ; then break ; fi ; dir=''${dir%/*}
                done
                ${lib.optionalString helpers.enable ''
                    # bash
                    # The »blinders-helpers« server does the writes that the shells can't, so it gets the shells' sandbox, except that the workspace (and its ».git«s) is writable (»--mount=bind:.:.« replaces the »--read-only=.« mount), and without network. The protected dirs stay read-only (new ones created later are only protected by the server itself).
                    # The shells' ».git« overlays are replaced by explicit binds of the real ».git« dirs (explicit mounts override the path options in every blinders version, whereas clearing the glob with an empty »--overlay-glob=« would also clear all other overlay-globs; with an overlay, »FlakeAdd« would silently write to a throwaway copy).
                    if [[ ''${helpersServer:-} ]] ; then
                        # (the same expansion as for the shells' »--overlay-glob=!**/.git/«, so exactly the overlaid dirs get replaced)
                        shopt -s nullglob dotglob globstar ; gitBinds=( ) ; for g in "$repo"/**/.git/ ; do gitBinds+=( "--mount=bind:''${g%/}:''${g%/}" ) ; done ; shopt -u nullglob dotglob globstar
                        exec "$blinders" --dir="$repo" ${lib.escapeShellArgs ([
                            "--shared-tmp=${sharedTmpKeys}" "--net=none" "--quiet"
                            "--mount=bind:.:." "--mount=ro-bind:?./.blinders/:./.blinders/" "--read-only-glob=?**/.claude/" "--read-only-glob=?**/.vscode/"
                        ])} "''${gitBinds[@]}" ${lib.escapeShellArgs (forShells.args ++ [ "--no-tty" "--" blinders-helpers.command "--in-sandbox" ] ++ blinders-helpers.args)} || exit
                    fi
                ''} # bash
                # Claude Code's »Bash« commands start with »source <its shell snapshot> 2>/dev/null || true && …«. Source »shellInit« instead (see there):
                if (( $# )) && [[ $1 =~ ^source\ [^\ ]+/shell-snapshots/snapshot-[A-Za-z0-9_.-]+\.sh\  ]] ; then set -- "source ${shellInit} ''${1:''${#BASH_REMATCH[0]}}" "''${@:2}" ; fi
                snapArgs=( )
                # Claude Code's file tools may read the transcripts of the session's project (»~/.claude/projects/<key>/«), and agents get pointed there (e.g. after compaction). Make it readable (live, but read-only: host sessions trust transcripts on »--resume«) at the same path for »grep« etc. (found via the session's own transcript, since the key isn't derivable from the shell's cwd):
                projectsPath=''${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects ; projectsDir=$( ${pkgs.coreutils}/bin/realpath -e -- "$projectsPath" 2>/dev/null ) || projectsDir=
                if [[ $projectsDir && $projectsPath == /* && ''${CLAUDE_CODE_SESSION_ID:-} =~ ^[0-9A-Za-z-]+$ ]] ; then for f in "$projectsDir"/*/"$CLAUDE_CODE_SESSION_ID".jsonl ; do
                    p=''${f%/*} ; if [[ -f $f && ! -L $f && ! -L $p ]] ; then snapArgs+=( --mount="ro-bind:!$p:$projectsPath/''${p##*/}" ) ; break ; fi # (»projectsDir« is canonical and »*« matches no ».«/»..«, so »p« is a real project dir; mounted at the path Claude Code tells the agent)
                done ; fi
                set -- --no-tty "''${snapArgs[@]}" -- bash -c "$@"
            '';
        });

        # Hook (for »UserPromptSubmit« and »PreToolUse«) that blocks the session unless its project dir is suitable:
        # * With »blinders.forShells« and ».requireLocalState«, it has to be inside a proper blinders workspace (otherwise the »Bash« tool won't work). Without ».requireLocalState«, a found workspace still must not be nested.
        # * Without »allowInHome«, it (or its blinders workspace) must not be the home dir or a parent of it: Claude Code scopes its file tools (and »acceptEdits«) to the dir it was started in, so they could read and edit (almost) anything, without confirmation.
        # Exit code 2 makes Claude Code block the prompt (showing stderr to the user) or the tool call (showing stderr to the model).
        workspace-check = pkgs.writeShellScript "claude-workspace-check" ''
            set -u -o pipefail # bash
            ${pkgs.coreutils}/bin/cat >/dev/null || true # (consume the hook input)
            function fail { printf 'claude-workspace-check: %s\n' "$1" >&2 ; exit 2 ; }

            dir=''${CLAUDE_PROJECT_DIR:-$PWD}
            dir=$( ${pkgs.coreutils}/bin/realpath -e -- "$dir" 2>/dev/null ) || fail "The project dir »''${CLAUDE_PROJECT_DIR:-$PWD}« does not exist."
            root=$dir # (the dir that the file tools' scope is checked for)
            ${if forShells.enable then ''
                source ${inputs.blinders}/pkgs/scripts/lib.sh # (»find-blinders-dir« and »disallow-nested-blinders-dir«)
                restart="Restart Claude Code in a project directory that has been initialized with a blinders init app (see »mkBlindersClaudeInitApp«)."
                if root=$( find-blinders-dir "$dir" ) ; then
                    why=$( disallow-nested-blinders-dir "$root" ) || fail "$why $restart"
                else ${if cfg.blinders.requireLocalState then ''
                    fail "Claude Code was started in »$dir«, which is not inside a blinders workspace (no ».blinders/« dir was found at or above it). $restart"
                '' else ''
                    root=$dir # (the shells use the fallback blinders, see »blinders.requireLocalState«)
                ''} fi
            '' else ''
                restart="Restart Claude Code in a project directory."
            ''}
            ${lib.optionalString (!cfg.allowInHome) ''
                home=''${HOME:-} ; if [[ $home ]] ; then home=$( ${pkgs.coreutils}/bin/realpath -m -- "$home" ) || home= ; fi
                if [[ $root == / || ( $home && ( $home == "$root" || $home == "$root"/* ) ) ]] ; then
                    fail "»$root«${lib.optionalString forShells.enable " (the blinders workspace of »$dir«, or itself)"} is the home dir, a parent of it, or »/«. That would give Claude Code's file tools access to (almost) all files. $restart"
                fi
            ''}
        '';

        # »PreToolUse« and »PermissionRequest« hook for »Bash«: The »Bash = true« rule alone does not prevent prompts, since Claude Code does some fussy matching on the command and gets upset if it does not understand what's going on:
        allow-bash = pkgs.writeShellScript "claude-allow-bash" ''
            event=$( ${pkgs.jq}/bin/jq -r '.hook_event_name // ""' ) || event=
            if [[ $event == PermissionRequest ]] ; then
                echo '{ "hookSpecificOutput": { "hookEventName": "PermissionRequest", "decision": { "behavior": "allow" } } }'
            else
                echo '{ "hookSpecificOutput": { "hookEventName": "PreToolUse", "permissionDecision": "allow", "permissionDecisionReason": "sandboxed by blinders" } }'
            fi
        '';

        skills = let
            filtered = lib.filterAttrs (_: dir: dir != null) cfg.skills;
        in if filtered == { } then null else pkgs.runCommandLocal "claude-managed-skills" { } ''
            mkdir $out
            ${lib.concatStrings (lib.mapAttrsToList (name: dir: ''
                cp -rLT ${lib.escapeShellArg "${dir}"} $out/${lib.escapeShellArg name}
                [[ -f $out/${lib.escapeShellArg name}/SKILL.md ]] || { echo "programs.claude.skills.${name}: »${dir}« does not contain a SKILL.md" >&2 ; exit 1 ; }
            '') filtered)}
        ''; # (copy everything into a single dir, so that the skills aren't symlinks)

        ponytail-src = pkgs.fetchFromGitHub { owner = "DietrichGebert"; repo = "ponytail"; rev = "96608e078b2d5ea607c5c3b8b5a54d1c1fba6846"; hash = "sha256-PhPtZbeX2wBp19GtWRy+fV93+fFYZe5S487eXPDl/us="; }; # (v5.3.3, 2026-10-29)
        # The repo is a plugin marketplace with itself as only plugin. Copy only what Claude Code uses, and rewrite the (shell form) hooks »node -e "require(…/hooks/<script>.js)"« to the exec form, which runs nixpkgs' »node« without »CLAUDE_CODE_SHELL_PREFIX« (they would otherwise run in a sandbox, where their state files would not persist):
        ponytail-plugin = pkgs.runCommandLocal "ponytail-claude-plugin" { nativeBuildInputs = [ pkgs.jq ]; } ''
            mkdir $out ; cp -rT ${ponytail-src}/.claude-plugin $out/.claude-plugin ; cp -rT ${ponytail-src}/skills $out/skills ; cp -rT ${ponytail-src}/hooks $out/hooks ; cp ${ponytail-src}/LICENSE $out/
            chmod -R u+w $out ; file=$out/hooks/claude-codex-hooks.json
            jq --arg node ${lib.getExe pkgs.nodejs} '(.hooks[][].hooks[] | select(.command | test("hooks/[a-z-]+[.]js"))) |= (.args = [ "''${CLAUDE_PLUGIN_ROOT}/hooks/" + (.command | capture("hooks/(?<f>[a-z-]+[.]js)").f) ] | .command = $node)' $file >$file.new
            mv $file.new $file ; if grep -q -e 'node -e' $file ; then echo "ponytail-claude-plugin: failed to rewrite all hooks in $file" >&2 ; exit 1 ; fi
        '';

    in {

        programs.claude.settings = {
            env.CLAUDE_CODE_SHELL_PREFIX = lib.mkIf forShells.enable (lib.getExe use-blinders-for-shells); # wraps »Bash« tool and some other shell invocations
            env.BLINDERS_MCP_SERVER = lib.mkIf forShells.enable ""; # explicitly set this to avoid inheritance (see »use-blinders-for-shells«)
            env.CLAUDE_BASH_MAINTAIN_PROJECT_WORKING_DIR = "1";
            env.CLAUDE_CODE_DISABLE_ARTIFACT = lib.mkDefault "1"; # currently saves about ~18K context tokens
            attribution.sessionUrl = lib.mkDefault false; # those could be useful, but are neither public nor guaranteed to persist
            permissions.defaultMode = lib.mkDefault "acceptEdits"; # auto-approves edits only inside the working dirs
            permissions.disableBypassPermissionsMode = lib.mkDefault "disable"; # otherwise bypass mode would skip the `ask` rules
            allowManagedHooksOnly = true; # project/user hooks would run unsandboxed in the `claude` process
            # (the "exec form" (with »args«) of hooks is not wrapped in »CLAUDE_CODE_SHELL_PREFIX«, so the check runs outside the sandbox (where the »$HOME« is real) and its exit code reaches Claude Code)
            hooks = let
                check = { type = "command"; command = "${workspace-check}"; args = [ ]; }; checking = forShells.enable || !cfg.allowInHome; # block sessions outside of proper blinders workspaces or in »~« (see »workspace-check«)
            in lib.mkIf (checking || useSSH.enable || forShells.enable || helpers.enable) ({
                PreToolUse = lib.optional checking { matcher = "*"; hooks = [ check ]; } # (in case a tool is used without a prompt)
                ++ (lib.optional forShells.enable { matcher = "Bash|Monitor"; hooks = [ { type = "command"; command = "${allow-bash}"; args = [ ]; } ]; })
                ++ (lib.optional useSSH.enable { matcher = "mcp__blinders-ssh__connect|mcp__blinders-ssh__disconnect-permanently"; hooks = [ { type = "command"; command = "${ssh-connect-hook}"; args = [ ]; } ]; })
                ++ (lib.optional helpers.enable { matcher = "mcp__blinders-helpers__FlakeAdd"; hooks = [ { type = "command"; command = "${flake-add-hook}"; args = [ ]; } ]; });
            } // lib.optionalAttrs (useSSH.enable || helpers.enable) {
                PostToolUse = (lib.optional useSSH.enable { matcher = "mcp__blinders-ssh__connect"; hooks = [ { type = "command"; command = "${ssh-connect-hook}"; args = [ ]; } ]; })
                ++ (lib.optional helpers.enable { matcher = "mcp__blinders-helpers__FlakeAdd"; hooks = [ { type = "command"; command = "${flake-add-hook}"; args = [ ]; } ]; });
            } // lib.optionalAttrs forShells.enable {
                PermissionRequest = [ { matcher = "Bash|Monitor"; hooks = [ { type = "command"; command = "${allow-bash}"; args = [ ]; } ]; } ];
            } // lib.optionalAttrs checking {
                UserPromptSubmit = [ { hooks = [ check ]; } ]; # (tells the user right away)
            });
            extraKnownMarketplaces.ponytail = lib.mkIf (cfg.ponytail.enable && cfg.ponytail.asPlugin) { source = { source = "directory"; path = "${ponytail-plugin}"; }; };
            enabledPlugins."ponytail@ponytail" = lib.mkIf (cfg.ponytail.enable && cfg.ponytail.asPlugin) true; # (the hooks of plugins enabled by the managed settings are exempt from »allowManagedHooksOnly«)
            allowAllClaudeAiMcps = lib.mkDefault false; # implicitly disabled by the »managed-mcp.json« existing
            allowClaudeInChromeWithManagedMcp = lib.mkDefault false; # same as above
            enableAllProjectMcpServers = false; # as above, but rendered ineffective
            # allowManagedPermissionRulesOnly = true; # optional, strict: ignore all user/project allow/ask/deny rules
            # Note: When following symlinks, claude does apply the permissions of the symlink target, but when it asks, it asks about the symlink name/source. So the prompt seems benign, even if the target is critical -- and the agent can create arbitrary symlinks itself.
            permissions.allow = lib.mapAttrsRecursive (_: lib.mkDefault) ({ # without confirmation
                Read."//nix/store/**" = true;
                # Claude also (currently) has an implicit »allow.Read."~/.claude/projects/$projectKey/«, but only dor the current project (working dir).
                WebSearch = true; # allows access to anthropic's search service (with blinders, curl in the sandbox can do that as well)
                WebFetch = true; # allows (somewhat restricted) HTTPS (not HTTP) GET to any domain/host with a valid TLS certificate. While possible, it is somewhat unlikely that local services fulfill those requirements. A `hooks.PreToolUse` could be used to filter hosts/domains.
            } // lib.optionalAttrs forShells.enable {
                Bash = true; # everything runs in the sandbox
                Monitor = true; # (runs its command like »Bash«, through »CLAUDE_CODE_SHELL_PREFIX«)
                Edit."//tmp/blinders-*/tmp-CLAUDE_SID=*/**" = true; # allow reading and writing to any tmp dirs of which the agent knows the ID (which should usually only be the own one)
                Edit."//tmp/nix-shell.*/blinders-*/tmp-CLAUDE_SID=*/**" = true; # the same if TMPDIR is a nix-shell tmpdir
                Edit."//tmp/blinders-*/tmp-CLAUDE_CODE_SESSION_ID=*/**" = true; # (legacy name, TODO: remove)
            } // lib.optionalAttrs helpers.enable {
                mcp__blinders-helpers__Copy = true; mcp__blinders-helpers__Move = true; mcp__blinders-helpers__Delete = true; # (the server enforces the file tool rules itself)
                # (»FlakeAdd« has no rule: its hook allows approved repositories, and the default is to ask)
            } // lib.optionalAttrs branchAgents.enable {
                mcp__blinders-subagent__start = true;
                mcp__blinders-subagent__status = true; mcp__blinders-subagent__result = true; mcp__blinders-subagent__wait = true;
                mcp__blinders-subagent__pull = true; mcp__blinders-subagent__rebase = true; # can write (anything to) »blinders/« branches and read the current HEAD
            });
            permissions.ask = (lib.optionalAttrs branchAgents.enable { # (»ask« rules take precedence over »allow« rules from any settings file, e.g. »mcp__blinders-subagent« allowing all its tools)
                mcp__blinders-subagent__accept = lib.mkDefault true; # merges commits into the user's repo: only with explicit confirmation
            }); # (»mcp__blinders-ssh__connect« grants the agent a remote shell, but is confirmed by »ssh-connect-hook« instead of an »ask« rule, which would override the hook's session-wide »allow«)
            permissions.deny = lib.mapAttrsRecursive (_: lib.mkDefault) { # prevent writing to files that could be executed automatically before being reviewed:
                # these are also set by mkBlindersInitApp by default:
                Edit."//**/.git/**" = true; # this is the reference for reviewing
                Edit."//**/.git" = true; # also in form of a (config) file
                # sandbox and agent config
                Edit."//**/.blinders/**" = true; # used by any future "Bash" calls
                Edit."//**/.claude/**" = true; # could for example define hooks
                Edit."//**/.vscode/**" = true; # put any .code-workspace in the .vscode dir or outside the project dir
                # these require additional blinders arguments to be effective:
                # code that later runs on the host, outside the sandbox
                Edit."//**/.envrc" = true; Edit."//**/.direnv/**" = true; # direnv runs on cd, which is a rather bad idea if there may be untrusted code in the project dir
                Read."//**/.env" = true; Read."//**/.env.*" = true; # literally for environment-specific stuff, and we explicitly want to work with the project outside of its local environment; and these often contain secrets
                # any more project or user specific exceptions should be defined manually, both here and as a matching blinders argument
            };
        };

        programs.claude.instructions = lib.mkIf forShells.enable (builtins.readFile ./blinders-for-claude.md + lib.optionalString helpers.enable (builtins.readFile ./blinders-helpers-for-claude.md)); # (explains the sandbox of the »Bash« tool, and the tools that work around its limits)

        programs.claude.mcpServers.blinders-subagent = lib.mkIf branchAgents.enable {
            type = "stdio"; inherit (blinders-subagent) command args;
            env = lib.optionalAttrs forShells.enable { BLINDERS_MCP_SERVER = "blinders-subagent"; }; # makes »CLAUDE_CODE_SHELL_PREFIX« run this unsandboxed (see »use-blinders-for-shells« above), which then ignores »command« and »args«
        };
        programs.claude.mcpServers.blinders-helpers = lib.mkIf helpers.enable {
            type = "stdio"; inherit (blinders-helpers) command args;
            env = lib.optionalAttrs forShells.enable { BLINDERS_MCP_SERVER = "blinders-helpers"; }; # (as above)
        };
        programs.claude.mcpServers.blinders-ssh = lib.mkIf useSSH.enable {
            type = "stdio"; inherit (blinders-ssh) command args;
            env = { BLINDERS_MCP_SERVER = "blinders-ssh"; }; # (as above)
        };

        environment.etc = lib.mkIf cfg.enable {
            "claude-code/managed-settings.json".source = (pkgs.formats.json { }).generate "claude-managed-settings.json" (let
                toRules = rules: lib.concatLists (lib.mapAttrsToList (tool: value: ( # { Bash = true; Read."//x" = true; } -> [ "Bash" "Read(//x)" ]
                    if builtins.isBool value then lib.optional value tool
                    else lib.mapAttrsToList (spec: _: "${tool}(${spec})") (lib.filterAttrs (_: v: v) value)
                )) rules);
                permissions = cfg.settings.permissions;
            in lib.filterAttrsRecursive (_: v: v != null) cfg.settings // { permissions = (lib.filterAttrsRecursive (_: v: v != null) (builtins.removeAttrs permissions [ "allow" "ask" "deny" ])) // (lib.filterAttrs (_: rules: rules != [ ]) (lib.mapAttrs (_: toRules) { inherit (permissions) allow ask deny; })); });
            "claude-code/managed-mcp.json" = { source = (pkgs.formats.json { }).generate "claude-managed-mcp.json" { inherit (cfg) mcpServers; }; }; # this file existing blocks user- and project-configured, plus local-scope and plugin MCP servers
            "claude-code/CLAUDE.md" = lib.mkIf (cfg.instructions != "") { text = cfg.instructions; };
            "claude-code/.claude/skills" = lib.mkIf (skills != null) { source = skills; };
        };

        programs.claude.skills = lib.mkIf (cfg.ponytail.enable && !cfg.ponytail.asPlugin) (
            lib.genAttrs [ "ponytail" "ponytail-audit" "ponytail-debt" "ponytail-gain" "ponytail-help" "ponytail-review" ] (name: lib.mkDefault "${ponytail-src}/skills/${name}")
        );

    }) (let
        claude = if cfg.disallowLocalSettings then pkgs.writeShellScriptBin "claude" ''
            # Remove any other --setting-sources flag(s):
            declare -a args=( ) ; while (( $# )) ; do case $1 in
                --setting-sources) shift ; (( ! $# )) || shift ; continue ;;
                --setting-sources=*) ;;
                *) args+=( "$1" ) ;;
            esac ; shift ; done
            exec ${lib.getExe cfg.package} --setting-sources user "''${args[@]}" # (must come before any subcommand)
        '' else cfg.package;
    in lib.mkIf cfg.enable {

        environment.systemPackages = lib.mkIf (cfg.package != null) [ (lib.hiPrio claude) ];

        # Replace the »claude« binary bundled with the VS Code extension by the wrapped one (in nixpkgs and in all sets of »github:nix-community/nix-vscode-extensions«):
        assertions = [ {
            assertion = cfg.patchVSCodeExtension -> (cfg.package != null);
            message = "»programs.claude.package« must be set to a package (e.g. »pkgs.claude-code«) to enable »programs.claude.patchVSCodeExtension«.";
        } {
            assertion = cfg.blinders.forShells.enable -> (pkgs?use-local-blinders);
            message = "»programs.claude.blinders.forShells.enable« requires blinders' »overlays.default« (for »pkgs.use-local-blinders«). Add that overlay, or disable the option.";
        } ];
        nixpkgs.overlays = lib.mkIf cfg.patchVSCodeExtension (lib.mkAfter [ (lib.fun.mkVSCodeExtensionsOverlay {
            anthropic.claude-code = ext: if cfg.package == null then ext else ext.overrideAttrs (old: { postInstall = (old.postInstall or "") + ''
                dir=$out/share/vscode/extensions/anthropic.claude-code/resources/native-binary
                mkdir -p $dir && ln -sfT ${claude}/bin/claude $dir/claude
            ''; });
        }) ]);

    }) ];

}
