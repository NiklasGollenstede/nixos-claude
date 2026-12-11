dirname: inputs: moduleArgs@{ config, options, pkgs, lib, noUserModules, ... }: let lib = inputs.self.lib.__internal__; in let
    types = moduleArgs.lib.types;
    cfg = config.services.claude-remote-env;

    # For the host and the sandboxes' profiles (if they have wiplib's »nix.patches«), as in »mkBlindersInitApp«: one fetcher cache (instead of one per sandbox), which also makes inputs of local flakes that point to other (locked and copied) directories work.
    nixPatches = options: lib.optionalAttrs (options.nix.patches or null != null) {
        nix.patches.fetcher-cache.enable = true;
        nix.patches.allow-hidden-paths.enable = true;
    };

    # Common to all ».profiles«: what »programs.blinders.system-profile« sets, and the parts of »programs.claude« that make sense with Claude Code itself inside the sandbox:
    profileBase = { options, ... }: {
        imports = [ { config = nixPatches options; } ];
        nixpkgs.hostPlatform = config.nixpkgs.hostPlatform; nixpkgs.pkgs = pkgs; nixpkgs.overlays = lib.mkForce [ ];
        profiles.blinders.enable = true;
        programs.claude = {
            enable = lib.mkDefault true;
            patchVSCodeExtension = false; allowInHome = true; # (the sandbox has nothing else of the home)
            blinders = { forShells.enable = false; helpers.enable = false; branchAgents.enable = false; }; # (these sandbox Claude Code's shells, or work around that sandbox)
            settings.permissions.defaultMode = null; # (the session's mode is chosen in claude.ai)
            settings.permissions.disableBypassPermissionsMode = "disable"; # (but bypassing permissions stays disabled, since it would skip the rules here)
            # The sandbox only contains what the session may use, so the file tools need no restrictions, except that they may not write ».claude/« dirs (the workspace's, and Claude Code's config dir, which »sessionWrapper« puts at »~/.claude/«), whose settings Claude Code applies (e.g. »env«, »apiKeyHelper«), nor the runner's dir (where that config dir actually is):
            settings.permissions.allow = { Read = lib.mkForce true; Edit = lib.mkForce true; }; # (»Write« still asks, unless the mode is »acceptEdits« or more permissive, even with an explicit allow rule)
            settings.permissions.deny = { Read = lib.mkForce false; Edit = lib.mkForce { "//**/.claude/**" = true; "/${cfg.stateDir}/**" = true; }; };
            settings.allowAllClaudeAiMcps = true; # (the user's claude.ai connectors; not that useful here, but harmless)
        };
    };
in {

    options = { services.claude-remote-env = {
        enable = lib.mkEnableOption ''
            a Claude Code self-hosted environment on this host (see `https://code.claude.com/docs/en/self-hosted`).
            An orchestrator polls claude.ai for sessions of the environment whose key is in `.secretFile`, and runs each of them as the local user that `.accountCommand` maps the session's Claude account to, in a blinders sandbox
        '';
        package = lib.mkOption { description = ''
            Claude Code, for the orchestrator and (in the sandboxes) the runners and sessions.
        ''; type = types.package; default = pkgs.claude-code; defaultText = lib.literalExpression "pkgs.claude-code"; };
        secretFile = lib.mkOption { description = ''
            File holding the environment key (created on claude.ai when adding the environment), readable by root only. Must be outside the Nix store; use `wip.services.secrets` (`config.age.secrets.<name>.path`) to provide it declaratively. If it is created by hand, it must be on persistent storage, and its directory has to exist.
            The orchestrator starts as soon as the file exists.
        ''; type = types.str; example = lib.literalExpression ''config.age.secrets."claude/environment".path''; };
        accountCommand = lib.mkOption { description = ''
            Executable that maps the Claude account of a session to a local user, which then runs the session. It is called (as root, without arguments) for every session, with the (signature-verified) claims of the session's work order as JSON on stdin, and the most relevant ones in the environment: `CLAUDE_REMOTE_ENV_ACCOUNT_EMAIL`, `CLAUDE_REMOTE_ENV_ACCOUNT_ID` (`user_...`), and `CLAUDE_REMOTE_ENV_ORG_ID`.
            It prints the local user's name or UID, or nothing (or exits non-zero) to refuse the session. The user can't be root or `.user`, and needs sub-UID/-GID ranges (for blinders).
            The session then uses parts of the user's home: `~/workspaces/<type>/...` (one workspace per session, see `SetupWorkspace`: `local/<name>/`, or `blinders/<repo>/<branch>/`), and `~/.claude/projects/<workspace>/` (for the session's transcripts).
        ''; type = types.path; example = lib.literalExpression "pkgs.writeShellScript \"claude-accounts\" ''case $CLAUDE_REMOTE_ENV_ACCOUNT_EMAIL in jane.doe@example.org) echo jane ;; esac''"; };
        user = lib.mkOption { description = ''
            The system user that runs the orchestrator (not the sessions).
        ''; type = types.str; default = "claude-env"; };
        uid = lib.mkOption { description = ''
            The user's UID. Should be fixed, as it is used in persistent state.
        ''; type = types.int; default = 970; };
        stateDir = lib.mkOption { description = ''
            Persistent state for: one directory per runner (`sessions/<order>/`, owned by the session's user), and per local user, each session's selected workspace (`users/<uid>/<session>/state/`).
            In a cluster, on the master: each workspace's runner (`runners/<uid>/<type>/<name>`); on the runners: the workspaces that move away (`users/<uid>/moved/<type>/<name>`, until the master learned of it).
        ''; type = types.str; default = "/var/lib/claude-remote-env"; };
        runnerDirsMaxAge = lib.mkOption { description = ''
            Age after which `systemd-tmpfiles-clean` (daily) deletes the contents of the runner directories (`sessions/<order>/`: the work order, the runner's log, and Claude Code's config dir and debug log of the session; the transcripts are in the user's home). Each file and dir is judged by its own most recent timestamp (on file systems without atime, effectively its last write). `null` keeps them forever.
            In the `systemd-tmpfiles` age format, see `tmpfiles.d(5)` (e.g. `"30d"`, or `"mM:7d"` to only consider modification times).
        ''; type = types.nullOr types.str; default = "7d"; };
        blindersArgs = lib.mkOption { description = ''
            Additional arguments for the `blinders` sandbox of each session. By default sessions have the Nix store, a private network that reaches the internet but not the local network, and nothing else of the host.
        ''; type = types.listOf types.str; default = [ "--nix" ]; example = [ "--net-allow=git.example.org" ]; };
        profiles = lib.mkOption {
            description = ''
                The blinders profiles (NixOS configurations) of the sessions' sandboxes: `setup` before a workspace is selected, and one per workspace type (`local`, `blinders`) afterwards. Each sets up Claude Code's managed configuration with `programs.claude` (settings, hooks, MCP servers, instructions, skills), which is (in its parts that work inside a sandbox) enabled by default.
                A workspace type without profile can't be used.
            '';
            type = types.attrsOf (noUserModules.extendModules { modules = [ profileBase ]; }).type; default = { }; visible = "shallow";
            example = lib.literalExpression ''{ local = { profiles.blinders.tools.enable = true; }; }'';
        };
        runnerArgs = lib.mkOption { description = ''
            Additional arguments to each `claude self-hosted-runner`.
            The module adds (`mkBefore`) `--release-idle-session-min 2880` (release a session whose user is idle after 48 hours) and `--kill-session-after-min 0` (no hard limit); for these, later arguments override earlier ones.
        ''; type = types.listOf types.str; default = [ ]; };
        memoryMax = lib.mkOption { description = ''
            Memory limit for all sessions together (`claude.slice`).
        ''; type = types.str; default = "75%"; };
        tasksMax = lib.mkOption { description = ''
            Process/thread limit for all sessions together.
        ''; type = types.int; default = 16384; };
        userMemoryMax = lib.mkOption { description = ''
            Memory limit for all sessions of one local user together (`claude-u<uid>.slice`).
        ''; type = types.str; default = "60%"; };
        userTasksMax = lib.mkOption { description = ''
            Process/thread limit for all sessions of one local user together.
        ''; type = types.int; default = 8192; };
        sessionMemoryMax = lib.mkOption { description = ''
            Memory limit for each session (its runner, sandbox, and everything therein).
        ''; type = types.str; default = "50%"; };
        sessionTasksMax = lib.mkOption { description = ''
            Process/thread limit for each session.
        ''; type = types.int; default = 4096; };

        cluster = {
            master = lib.mkOption { description = ''
                Host name of the master of a cluster of hosts that together run the environment's sessions. `null`: this host runs them all itself.
                With a master, its orchestrator receives all sessions, and runs those that have no workspace selected itself. Every other session runs on the runner its workspace is designated to (see `.runners`), to which the master forwards it. Each host of the cluster has the same `.cluster` config, and learns its role from its `networking.hostName`.
                The hosts have to share the users' homes (e.g., via NFS), have the same local users (and UIDs), and the same config otherwise.
            ''; type = types.nullOr types.str; default = null; };
            runners = lib.mkOption { description = ''
                The cluster's runners. The master designates each selected workspace to one of them, and forwards the workspace's sessions to it. The agent of a session can move it (and so its workspace) to another runner, with its `MoveSession` tool.
                When a runner can't start a session (e.g. it is unreachable, or low on memory, see `.minFreeMemory`), the master tries the runner a failed move came from, or else the other runners (and the agent learns why its session is there). If none can start it, the session goes back to the workspace selection, on the master (where the agent learns why).
            ''; type = types.attrsOf (types.submodule ({ name, ... }: { options = {
                enable = lib.mkOption { description = ''
                    Whether the master designates workspaces to this runner. Sessions of workspaces designated to a disabled runner get a new one.
                ''; type = types.bool; default = true; };
                address = lib.mkOption { description = ''
                    The runner's SSH destination, for the master.
                ''; type = types.str; default = name; };
                hostKey = lib.mkOption { description = ''
                    The runner's public SSH host key, which the master checks (added to `programs.ssh.knownHosts`).
                ''; type = types.nullOr types.str; default = null; };
            }; })); default = { }; };
            sshKeyFile = lib.mkOption { description = ''
                On the master: (outside the Nix store, readable by root only) the private SSH key with which it forwards sessions to the runners (as their `.user`).
            ''; type = types.nullOr types.str; default = null; };
            masterKey = lib.mkOption { description = ''
                On the runners: the master's public SSH key (of `.sshKeyFile`). It can only hand them (signature-checked) work orders, plus the workspace to run each in.
            ''; type = types.nullOr types.str; default = null; };
            placeCommand = lib.mkOption { description = ''
                Executable (run as root, on the master) that picks the runner for a workspace that has none (or whose runner wants to hand it off): called with the names of the candidate runners as arguments, and `CLAUDE_REMOTE_ENV_USER` and `CLAUDE_REMOTE_ENV_WORKSPACE` (`type/name`) in the environment, it prints one of them. The default picks one at random.
            ''; type = types.path; default = pkgs.writeShellScript "claude-remote-env-place" ''exec ${pkgs.coreutils}/bin/shuf -n 1 -e -- "$@"''; }; # shortcut: random, not by load, until there is a backend that knows the runners' load
            # TODO: placeCommand should not run as root
            minFreeMemory = lib.mkOption { description = ''
                On the runners: the memory (a size like `512M`) that has to be left for a session (within `.memoryMax`, the session's user's `.userMemoryMax`, and the host's available memory) for the runner to accept it. Otherwise, the master tries other runners (see `.runners`), instead of pushing the sessions there over a limit (which gets one of them killed, which claude.ai then restarts there, and so on).
            ''; type = types.str; default = "512M"; };
        };
        decodeOrderCommand = lib.mkOption { internal = true; description = ''
            (For tests only.) Command that verifies a work order (its argument) and prints its claims. Whatever it accepts can start sessions as any local user.
        ''; type = types.str; default = "${cfg.package}/bin/claude self-hosted-runner decode-token"; };
    }; };

    config = lib.mkIf cfg.enable (let
        workspaceTool = "${pkgs.claude-remote-env-workspace}/bin/claude-remote-env-workspace";
        hostName = config.networking.hostName;
        role = if cfg.cluster.master == null then "single" else if hostName == cfg.cluster.master then "master" else "runner";
        runners = lib.attrNames (lib.filterAttrs (_: runner: runner.enable) cfg.cluster.runners);
        wsPattern = let part = "[A-Za-z0-9_-][A-Za-z0-9._-]{0,99}"; in "^(local/${part}|blinders/${part}/${part})$"; # (a valid workspace »type/name«, as »claude-remote-env-workspace« checks it)
        spawnTimeout = if role == "master" then 115 else 25; # (forwarding may take a few SSH round trips)

        # Runs in the orchestrator's context (as the unprivileged `.user`) once per session that claude.ai wants to start. Environment: CLAUDE_RUNNER_{ORDER_ID,SESSION_ID,ACCOUNT_ID,ACCOUNT_EMAIL,WORK_ORDER_FILE,...}.
        # Exit 0: the runner was started; 1: try again later; 2: refuse the session.
        # It only hands the work order to »spawnSession« (as root, see the polkit rule), which takes the account from the (verified) order itself, not from the orchestrator.
        spawnHook = pkgs.writeShellScript "claude-remote-env-spawn-hook" ''
            set -u ; export PATH=${lib.makeBinPath [ pkgs.coreutils config.systemd.package ]}
            refuse() { echo "claude-remote-env: refusing session: $*" >&2 ; exit 2 ; }
            [[ ''${CLAUDE_RUNNER_SESSION_ID:-} ]] || refuse "pre-warmed standby runners have no owner, so are not supported"
            order=''${CLAUDE_RUNNER_ORDER_ID:-} ; [[ $order =~ ^[A-Za-z0-9_-]+$ ]] || refuse "unexpected order id"

            d=${cfg.stateDir}/spawn/$order ; mkdir -p -m 700 "$d" && install -m 600 "$CLAUDE_RUNNER_WORK_ORDER_FILE" "$d"/order || exit 1
            systemctl start --no-ask-password claude-remote-env-spawn@"$order".service ; rc=$?
            rm -rf -- "$d"
            result=$( cat /run/claude-remote-env-spawn/"$order" 2>/dev/null ) ; [[ $rc == 0 && $result ]] || exit 1
            [[ $result == started ]] || refuse "$result"
        '';
        hooksDir = pkgs.runCommand "claude-remote-env-hooks" { } "mkdir $out && ln -s ${spawnHook} $out/spawn-runner";

        # On runners: the forced command of the master's SSH key (as `.user`), as »spawnHook« (»accept <order id> <workspace>«, with the work order on stdin). Prints »spawnSession«'s result.
        acceptCommand = pkgs.writeShellScript "claude-remote-env-accept" ''
            set -u ; export PATH=${lib.makeBinPath [ pkgs.coreutils config.systemd.package ]}
            read -r verb order ws note rest <<<"''${SSH_ORIGINAL_COMMAND:-}" ; wsPattern='${wsPattern}' # (»note«: base64 of why other runners could not start the session, for the agent)
            [[ $verb == accept && $order =~ ^[A-Za-z0-9_-]+$ && $ws =~ $wsPattern && $note =~ ^[A-Za-z0-9+/=]*$ && ''${#note} -le 8000 && ! $rest ]] || { echo "unexpected request" ; exit 2 ; }
            d=${cfg.stateDir}/spawn/$order ; mkdir -m 700 "$d" && head -c 16384 >"$d"/order && printf '%s\n' "$ws" >"$d"/workspace && base64 -d <<<"$note" >"$d"/notice || { echo "can't take the order" ; exit 1 ; }
            systemctl start --no-ask-password claude-remote-env-spawn@"$order".service ; rc=$?
            rm -rf -- "$d"
            result=$( cat /run/claude-remote-env-spawn/"$order" 2>/dev/null ) ; [[ $rc == 0 && $result ]] || result="its spawn service failed (see its journal)"
            echo "$result"
        '';

        # As root, per work order (»$1«, from »spawnHook«): verify it, map its account to a local user, and start the runner as that user.
        # Result (»started« or the reason for the refusal) in »/run/claude-remote-env-spawn/$1«. (It never writes into the orchestrator's dirs, and only uses the order file's content once its signature checked out.)
        spawnSession = pkgs.writeShellScript "claude-remote-env-spawn" ''
            set -u ; export PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.getent pkgs.jq config.systemd.package pkgs.util-linux pkgs.openssh pkgs.bc ]}
            order=$1 ; [[ $order =~ ^[A-Za-z0-9_-]+$ ]] || exit 1
            result() { printf '%s\n' "$1" >/run/claude-remote-env-spawn/"$order" ; echo "$order: $1" >&2 ; exit 0 ; }

            token=$( head -c 16384 -- ${cfg.stateDir}/spawn/"$order"/order ) || exit 1
            claims=$( HOME=/var/empty ${cfg.decodeOrderCommand} "$token" 2>/dev/null ) || result "the work order's signature could not be verified" # (fetches the public keys from the API)
            [[ $( jq -r '."ccr:role" // ""' <<<"$claims" ) == pool_spawn ]] || result "not a work order"
            claim() { jq -r --arg k "$1" '.[$k] // ""' <<<"$claims" ; }
            email=$( claim ccr:spawn_account_email ) account=$( claim ccr:spawn_account_id ) org=$( claim ccr:org_id )

            user=$( CLAUDE_REMOTE_ENV_ACCOUNT_EMAIL=$email CLAUDE_REMOTE_ENV_ACCOUNT_ID=$account CLAUDE_REMOTE_ENV_ORG_ID=$org ${cfg.accountCommand} <<<"$claims" ) || user=
            [[ $user =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]*$ ]] || result "the account ''${email:-$account} has no local user on this host"
            IFS=: read -r name _ uid gid _ home _ < <( getent passwd "$user" ) ; [[ ''${uid:-} =~ ^[0-9]+$ ]] || result "the local user »$user« does not exist"
            (( uid != 0 && uid != ${toString cfg.uid} )) || result "the local user »$user« can't run sessions"
            [[ $home == /* && -d $home ]] || result "the home dir of »$name« does not exist"
            u=${cfg.stateDir}/users/$uid ; install -d -o "$uid" -g "$gid" -m 700 "$u" || exit 1
            ${lib.optionalString (role != "single") ''
                asUser() { setpriv --reuid="$uid" --regid="$gid" --clear-groups -- "$@" ; } # (in the user's state: as root, links there could redirect reads and writes)
                sid=$( claim ccr:spawn_session_id ) ; sid=''${sid#session_} ; sid=cse_''${sid#cse_} # (the form of »CLAUDE_CODE_REMOTE_SESSION_ID«, which »sessionWrapper« uses)
                if [[ $sid =~ ^cse_([0-9a-f]{8})-([0-9a-f]{4})-([0-9a-f]{4})-([0-9a-f]{4})-([0-9a-f]{12})$ ]] ; then # (a plain UUID, in current orders: the tagged ID is »01« + the UUID in base58, padded to 22 digits)
                    b58=123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz hex=$( IFS= ; echo "''${BASH_REMATCH[*]:1}" ) sid=
                    for d in $( BC_LINE_LENGTH=0 bc <<<"obase=58; ibase=16; ''${hex^^}" ) ; do sid+=''${b58:10#$d:1} ; done
                    while (( ''${#sid} < 22 )) ; do sid=1$sid ; done ; sid=cse_01$sid
                fi
                [[ $sid =~ ^cse_[A-Za-z0-9_-]+$ ]] || result "the work order names no session"
                state=$u/$sid/state wsPattern='${wsPattern}'
            ''}${lib.optionalString (role == "master") ''
                # A session with a selected workspace runs on the workspace's runner: forward the order to it (also see »acceptCommand«). It may answer that the workspace moved (to another runner, or any), see »MoveSession«:
                if [[ -e $state/workspace ]] ; then
                    ws=$( asUser head -c 300 -- "$state"/workspace ) ; ws=''${ws%$'\n'} ; why=
                    declare -A address=( ${lib.concatMapStrings (runner: "[${runner}]=${lib.escapeShellArg cfg.cluster.runners.${runner}.address} ") runners}) ; tried=( )
                    usable() { [[ $1 && ''${address[$1]:-} && " ''${tried[*]} " != *" $1 "* ]] ; }
                    designation= runner= # (the setup sandbox can write the state: only use the name once it checked out)
                    if [[ $ws =~ $wsPattern ]] ; then
                        designation=${cfg.stateDir}/runners/$uid/$ws ; runner=$( cat -- "$designation" 2>/dev/null ) || runner=
                        preferred=$( asUser cat -- "$state"/runner 2>/dev/null ) ; asUser rm -f -- "$state"/runner # (chosen in »SetupWorkspace«)
                        if usable "$preferred" ; then runner=$preferred ; fi
                    else why="»$ws« is not a valid workspace" ; fi
                    # When a runner refuses, the next one is (once) the runner that the workspace was just moved away from (the move failed), or else another one; the one that starts it tells the agent why (»notes«):
                    notes=( ) back= again= ; joined() { local IFS=';' s ; s="''${notes[*]}" ; printf %s "''${s//;/; }" ; }
                    for (( i = 0 ; i < ''${#address[@]} + 3 && ! ''${#why} ; i++ )) ; do
                        if [[ $again ]] ; then again=
                        elif ! usable "$runner" ; then
                            candidates=( ) ; for r in "''${!address[@]}" ; do if usable "$r" ; then candidates+=( "$r" ) ; fi ; done
                            if (( ''${#candidates[@]} )) ; then
                                runner=$( CLAUDE_REMOTE_ENV_USER=$name CLAUDE_REMOTE_ENV_WORKSPACE=$ws ${cfg.cluster.placeCommand} "''${candidates[@]}" ) ; usable "$runner" || runner=''${candidates[0]}
                            elif [[ $back ]] ; then runner=$back back= # (it moved away from there, but no other runner can take it)
                            else why="no runner could start it" ; break ; fi
                        fi
                        tried+=( "$runner" ) ; note=$( joined | base64 -w0 )
                        answer=$( timeout 30 ssh -F /dev/null -i ${lib.escapeShellArg cfg.cluster.sshKeyFile} -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=yes -o UserKnownHostsFile=/dev/null \
                            -- ${cfg.user}@"''${address[$runner]}" accept "$order" "$ws" $note <<<"$token" 2>&1 | tail -n 1 )
                        case $answer in
                            started) mkdir -p -- "''${designation%/*}" && printf '%s\n' "$runner" >"$designation" ; result started ;;
                            moved|"moved "*) echo "$order: runner »$runner« answered: $answer" >&2 ; back=$runner ; runner=''${answer#moved} ; runner=''${runner# } ;;
                            *) notes+=( "»$runner« could not start it: ''${answer:-no answer}" ) ; echo "$order: runner »$runner« could not start it: ''${answer:-no answer}" >&2
                                if [[ $back ]] ; then runner=$back back= again=1 ; fi ;; # (it consumed the move)
                        esac
                    done
                    # It can't run on any runner: back to the workspace selection (»SetupWorkspace«, which tells why), here:
                    why=''${why:-it was moved too often in a row} ; if (( ''${#notes[@]} )) ; then why+=": $( joined )" ; fi
                    echo "$order: the session's workspace »$ws« goes back to the selection: $why" >&2
                    [[ ! $designation ]] || rm -f -- "$designation" ; printf '%s\n' "''${ws:0:300}" "$why" | asUser tee -- "$state"/failed >/dev/null ; asUser rm -f -- "$state"/workspace
                fi
            ''}${lib.optionalString (role == "runner") ''
                # Only the master's sessions (»acceptCommand«), with their workspace: record it for »sessionWrapper«, unless the workspace moved from here (see »MoveSession«), which tells the master to pick another runner:
                ws=$( head -c 300 -- ${cfg.stateDir}/spawn/"$order"/workspace 2>/dev/null ) ; ws=''${ws%$'\n'}
                [[ $ws =~ $wsPattern ]] || result "this runner only runs sessions forwarded by the master"
                moved=$u/moved/$ws ; if [[ -e $moved ]] ; then
                    target=$( asUser head -c 100 -- "$moved" ) ; asUser rm -f -- "$moved" ; target=''${target%$'\n'} ; result "moved''${target:+ $target}"
                fi
                # Enough memory left for another session (see ».cluster.minFreeMemory«)?
                left= ; while read -r k v _ ; do [[ $k == MemAvailable: ]] && left=$(( v * 1024 )) ; done </proc/meminfo
                for cg in /sys/fs/cgroup/claude.slice /sys/fs/cgroup/claude.slice/claude-u"$uid".slice ; do
                    max=$( cat -- "$cg"/memory.max 2>/dev/null ) && [[ $max =~ ^[0-9]+$ ]] || continue # (no limit, e.g. the user's slice before its first session)
                    used=$( cat -- "$cg"/memory.current ) || exit 1
                    while read -r k v ; do case $k in active_file|inactive_file|slab_reclaimable) used=$(( used - v )) ;; esac ; done <"$cg"/memory.stat # (caches that the kernel frees under pressure, e.g. after a »find« over the store)
                    if (( max - used < left )) ; then left=$(( max - used )) ; fi
                done
                need=$( numfmt --from=iec ${lib.escapeShellArg cfg.cluster.minFreeMemory} ) || exit 1
                (( left >= need )) || result "it is low on memory: $(( left >> 20 ))MiB left for sessions of »$name«, but a session needs $(( need >> 20 ))MiB"
                asUser mkdir -p -m 700 -- "$state" && printf '%s\n' "$ws" | asUser tee -- "$state"/workspace.tmp >/dev/null && asUser mv -- "$state"/workspace.tmp "$state"/workspace || exit 1
                notice=$( head -c 2000 -- ${cfg.stateDir}/spawn/"$order"/notice 2>/dev/null | tr -d '\0-\37' ) # (for »sessionWrapper«)
            ''}

            s=${cfg.stateDir}/sessions/$order
            install -d -o "$uid" -g "$gid" -m 700 "$s" "$s"/work && install -o "$uid" -g "$gid" -m 600 /dev/null "$s"/log &&
            ( umask 077 ; printf '%s' "$token" >"$s"/order ) && chown "$uid":"$gid" "$s"/order || exit 1
            ${lib.optionalString (role == "runner") ''if [[ $notice ]] ; then printf '%s' "$notice" >"$s"/notice && chown "$uid":"$gid" "$s"/notice || exit 1 ; fi''}

            # The runner itself (which holds the session's credentials) runs unsandboxed (as the user); it starts Claude Code through the »sessionWrapper«, which sandboxes it.
            # Each runner is its own unit (in a slice per user), not in the orchestrator's cgroup: that applies the limits, and restarting the orchestrator does not affect the sessions.
            # When the unit is stopped, only the runner gets the SIGTERM (»KillMode=mixed«), so that it can stop Claude Code itself and release the session (which claude.ai then re-dispatches right away, instead of after the lease expired):
            systemctl set-property --runtime claude-u"$uid".slice MemoryMax=${cfg.userMemoryMax} TasksMax=${toString cfg.userTasksMax} || exit 1
            systemd-run --quiet --collect --unit=claude-session-"$order" --slice=claude-u"$uid".slice --uid="$name" --gid="$gid" --working-directory="$s" \
                --property=KillMode=mixed --property=TimeoutStopSec=90 \
                --property=MemoryMax=${cfg.sessionMemoryMax} --property=TasksMax=${toString cfg.sessionTasksMax} \
                --property=StandardOutput=append:"$s"/log --property=StandardError=append:"$s"/log \
                --setenv=HOME="$s" --setenv=USER="$name" --setenv=DISABLE_AUTOUPDATER=1 --setenv=PATH=/run/wrappers/bin:/run/current-system/sw/bin \
                --setenv=CLAUDE_REMOTE_ENV_SESSION="$s" --setenv=CLAUDE_REMOTE_ENV_HOME="$home" --setenv=CLAUDE_REMOTE_ENV_USER_STATE="$u" --setenv=CLAUDE_REMOTE_ENV_ACCOUNT_EMAIL="$email" \
                -- ${cfg.package}/bin/claude self-hosted-runner --environment-secret-file "$s"/order --base-dir "$s"/work \
                --capacity 1 --health-port 0 --client-label ${config.networking.hostName} --exec-path ${sessionWrapper} ${lib.escapeShellArgs cfg.runnerArgs} \
                </dev/null || exit 1
            result started
        '';

        # The runner's »--exec-path« (as the session's user): starts Claude Code (with the runner's arguments and environment) in a new blinders sandbox each time. Before a workspace is selected, that sandbox has the user's »~/workspaces/«, and the session's state dir (where »SetupWorkspace« records the selection); its »~« is temporary.
        # Afterwards, it has only the selected workspace's »repo/« (at the same path) and its »~/.claude/projects/« dir (for the transcripts), and the agent's shell commands run in a second sandbox (the »shell sandbox«, see »shellBridge«), with the »repo/«, the workspace's »home/« (as »~«), and type-specific things.
        # Nothing the shell sandbox can write may make Claude Code's sandbox run code (it has Claude Code's credentials, and its MCP servers, e.g. SSH, are only confirmed by Claude Code's permission checks): ».claude/« is read-only there, Claude Code's »~« isn't the workspace's »home/«, and »git« (which would apply the repo's config) doesn't work in Claude Code's sandbox.
        # The sandboxes' profile (».profiles«) is »setup« before, and the workspace's type afterwards.
        # Claude Code's sandbox always has the runner's dir of the session (Claude Code's config dir and sockets are in there).
        sessionWrapper = pkgs.writeShellScript "claude-remote-env-session" ''
            set -u ; export PATH=${lib.makeBinPath [ pkgs.coreutils ]} # bash
            fail() { echo "claude-remote-env: $*" >&2 ; exit 1 ; } # (the runner shows the last lines of stderr in the session)
            s=''${CLAUDE_REMOTE_ENV_SESSION:?} ; userHome=''${CLAUDE_REMOTE_ENV_HOME:?} ; workspaces=$userHome/workspaces
            # The selection is per claude.ai session, not per runner (»$s«): when Claude Code exits after the selection, the runner ends, and the next message gets a new runner (with a new work order).
            sid=''${CLAUDE_CODE_REMOTE_SESSION_ID:-} ; [[ $sid =~ ^[A-Za-z0-9_-]+$ ]] || fail "unexpected session id"
            state=''${CLAUDE_REMOTE_ENV_USER_STATE:?}/$sid/state
            mkdir -p -m 700 "$state" && mkdir -p "$workspaces" || fail "can't create the session's dirs"

            name= ; [[ ! -e $state/workspace ]] || name=$( <"$state"/workspace ) || fail "can't read the session's workspace"
            ${lib.optionalString (role == "master") ''[[ ! $name ]] || fail "this session's workspace was selected, so it runs on a runner (its next message starts it there)"''}
            if [[ $name ]] ; then
                ws=$( CLAUDE_REMOTE_ENV_WORKSPACES=$workspaces ${workspaceTool} --resolve="$name" ) || fail "the session's workspace is unusable: $ws"
                dir=$ws/repo home=$ws/home
                [[ ! -L $home ]] && mkdir -p -m 700 "$home" || fail "can't create the workspace's home dir"
                # Claude Code loads project settings from ».claude/« in the workspace: create it, so that the shell sandbox gets it read-only (and Claude Code's file tools may not write it, see »profileBase«):
                [[ ! -L $dir/.claude ]] && mkdir -p "$dir"/.claude || fail "can't create the workspace's ».claude/« dir"
                shellDir=$s/shell ; ( umask 077 ; mkdir -p "$shellDir" ) && rm -f "$shellDir"/sock || fail "can't create the shell sandbox's dir"
                extra=( --mount=bind:"$shellDir":/run/claude-remote-env/shell ) # (only to reach the shell sandbox's socket)
                shell=( --mount=bind:"$home":"$userHome" --mount=ro-bind:"$dir"/.claude --mount=bind:"$shellDir":/run/claude-remote-env/shell )
                # »/tmp« of both sandboxes on disk (not in RAM), until the runner ends; the shells can read Claude Code's »/tmp/claude-$UID/« (e.g. the output files of background commands):
                tmp=$s/tmp ; rm -rf "$tmp" ; ( umask 077 ; mkdir -p "$tmp"/claude/claude-$UID "$tmp"/shell ) || fail "can't create the sandboxes' /tmp dirs"
                extra+=( --mount=bind:"$tmp"/claude:/tmp ) ; shell+=( --mount=bind:"$tmp"/shell:/tmp --mount=ro-bind:"$tmp"/claude/claude-$UID:/tmp/claude-$UID )
                if [[ $name == blinders/*/* ]] ; then # a branch pushed by »blinders-claude --host=...«
                    # As a local sandbox does, hold the branch's lock (so only one session uses it, and »blinders-claude --unhost« and »--drop« wait for it to end); not passed into the sandboxes (fd 9 is closed for them):
                    exec 9>>"$ws"/lock && ${pkgs.util-linux}/bin/flock -n 9 || fail "the blinders branch »''${name#*/}« is in use (by another session, or being moved)"
                    shell+=( --var=BLINDERS_BRANCH_NAME="''${name##*/}" )
                    if [[ -e $ws/env || -L $ws/env ]] ; then # the project's env (built by »blinders-claude --host=...«; the sandboxes can't write it)
                        env=$( realpath -e -- "$ws"/env ) && [[ $env == /nix/store/* ]] || fail "the branch's env is not a link to an existing path in /nix/store/"
                        shell+=( --env="$env" )
                    fi
                    if [[ -d $ws/inbox && ! -L $ws/inbox ]] ; then shell+=( --mount=ro-bind:"$ws"/inbox:/run/blinders/inbox ) ; fi # (upstream states for »/rebase«, sent by »blinders-claude --rebase=...«)
                fi
                # The user's git identity (as author and committer; Claude Code adds itself as co-author): from their (unsandboxed) global git config, or else their full name (or user name) and their Claude account's email:
                gitName=$( HOME=$userHome XDG_CONFIG_HOME= ${pkgs.git}/bin/git -C / config --global --includes user.name ) || gitName=$( ${pkgs.getent}/bin/getent passwd "$USER" | cut -d: -f5 | cut -d, -f1 ) ; gitName=''${gitName:-$USER}
                gitEmail=$( HOME=$userHome XDG_CONFIG_HOME= ${pkgs.git}/bin/git -C / config --global --includes user.email ) || gitEmail=''${CLAUDE_REMOTE_ENV_ACCOUNT_EMAIL:-$USER@${config.networking.hostName}}
                shell+=( --var=GIT_COMMITTER_NAME="$gitName" --var=GIT_COMMITTER_EMAIL="$gitEmail" --var=GIT_AUTHOR_NAME="$gitName" --var=GIT_AUTHOR_EMAIL="$gitEmail" )
                # SSH (»blinders-ssh-mcp«, started below): its socket for Claude Code, and the connections (and an SSH config that uses them) for the shells:
                sshTmp=$s/ssh-tmp ; ( umask 077 ; mkdir -p "$sshTmp" "$s"/ssh-mcp "$s"/ssh-cwd ) && rm -f "$s"/ssh-mcp/mcp.sock "$s"/ssh-agent.sock || fail "can't create the SSH dirs"
                extra+=( --mount=bind:"$s"/ssh-mcp:/run/claude-remote-env/ssh-mcp )
                shell+=( --mount=bind:"$sshTmp":/run/blinders/ssh --mount=ro-cat:!${agentSshConfig}:~/.ssh/config )
                ${lib.optionalString (role == "runner") ''
                    ( umask 077 ; mkdir -p "$s"/move ) && rm -f "$s"/move/request || fail "can't create the move dir"
                    extra+=( --mount=bind:"$s"/move:/run/claude-remote-env/move ) # (where »MoveSession« asks for the move, see below; only Claude Code's sandbox has it)
                    notice=$( cat -- "$s"/notice 2>/dev/null ) ; rm -f -- "$s"/notice ; extra+=( --var=CLAUDE_REMOTE_ENV_NOTICE="$notice" ) # (why other runners didn't start it, from »spawnSession«; once)
                ''}
                if [[ ''${CLAUDE_CONFIG_DIR:-} ]] ; then # transcripts go where a local »claude« would put them (the shells may read them, as locally):
                    p=projects/''${dir//[^a-zA-Z0-9]/-} # shortcut: Claude Code shortens (and hashes) very long such names, so with a workspace path of over 200 chars, they would end up in a different dir
                    ( umask 077 ; mkdir -p "$userHome"/.claude/"$p" "$CLAUDE_CONFIG_DIR"/"$p" ) || fail "can't create the transcripts' dir"
                    extra+=( --mount=bind:"$userHome"/.claude/"$p":"$userHome"/.claude/"$p" ) # (in the config dir, see below)
                    shell+=( --mount=ro-bind:"$userHome"/.claude/"$p":"$userHome"/.claude/"$p" )
                fi
                # Claude Code's file tools may not write any ».claude/« dir (see »profileBase«), so its auto-memory and plans (stored in ».claude/{memory,plans}/«) are writable for it at other paths: the memory outside the workspace (see below), and the plans (which have to be in the project) in a new dir with a random name (that can't be in the repo already), passed with »--settings«.
                # The shells get that dir read-only (so they can't replace it with a link), and git there ignores it, with a »core.excludesFile« that is the user's global one (from their unsandboxed git config, as read now) plus that dir (it replaces one set in the workspace's »home/«):
                for d in memory plans ; do [[ ! -L $dir/.claude/$d ]] && mkdir -p "$dir"/.claude/$d || fail "can't create the workspace's ».claude/$d/« dir" ; done
                plans=.plans-mount-$RANDOM ; mkdir "$dir"/$plans || fail "can't create the workspace's »$plans/« dir"
                extra+=( --mount=bind:"$dir"/.claude/memory:/run/claude-remote-env/memory --mount=bind:"$dir"/.claude/plans:"$dir"/$plans )
                ignore=$( HOME=$userHome XDG_CONFIG_HOME= ${pkgs.git}/bin/git -C / config --global --includes --path core.excludesFile ) || ignore=$userHome/.config/git/ignore
                { if [[ -f $ignore ]] ; then cat -- "$ignore" ; echo ; fi ; echo '/.plans-mount-*/' ; } >"$s"/gitignore || fail "can't write the shells' git ignore file"
                shell+=( --mount=ro-bind:"$dir"/.claude/plans:"$dir"/$plans --mount=ro-bind:"$s"/gitignore:/run/claude-remote-env/gitignore --var=GIT_CONFIG_COUNT=1 --var=GIT_CONFIG_KEY_0=core.excludesFile --var=GIT_CONFIG_VALUE_0=/run/claude-remote-env/gitignore )
                claudeArgs=( --settings "{\"plansDirectory\":\"$plans\"}" )
            else
                dir=$workspaces ; extra=( --mount=bind:"$state" --var=CLAUDE_REMOTE_ENV_STATE="$state" --mount=dir:/run/claude-remote-env/memory ) ; claudeArgs=( ) # (»~« is just the parent of »~/workspaces« on the sandbox's temporary root)
            fi
            # Claude Code keeps the memory dir that a session started with (in the setup sandbox) when it is resumed, so it has to be this path from the start:
            extra+=( --var=CLAUDE_COWORK_MEMORY_PATH_OVERRIDE=/run/claude-remote-env/memory )
            homeTarget=$userHome # (Claude Code's »~«, on its sandbox's temporary root)
            # Claude Code's config dir (the runner's, in »$s/work/«) at »~/.claude/«, so that the deny rule for ».claude/« dirs covers it (see »profileBase«), and paths in it are those of a local »claude«:
            conf=( ) ; if [[ ''${CLAUDE_CONFIG_DIR:-} ]] ; then # (after »vars«, which they overwrite)
                conf=( --mount=bind:"$CLAUDE_CONFIG_DIR":"$homeTarget"/.claude --var=CLAUDE_CONFIG_DIR="$homeTarget"/.claude )
                if [[ ''${CLAUDE_CODE_HOST_OWNED_CONFIG_DIR:-} == "$CLAUDE_CONFIG_DIR" ]] ; then conf+=( --var=CLAUDE_CODE_HOST_OWNED_CONFIG_DIR="$homeTarget"/.claude ) ; fi
            fi

            # »--strict-profile« (for the profile's »/etc/claude-code/«) clears the environment, so explicitly pass on all of the runner's (except what the profile sets, and what systemd sets for the runner's unit):
            vars=( ) ; while IFS= read -r -d "" v ; do v=''${v%%=*} ; case $v in PATH|HOME|USER|SHELL|TERM|TMPDIR|LOCALE_ARCHIVE|TZDIR|NIX_*|XDG_*|SHLVL|PWD|OLDPWD|_|DBUS_*|INVOCATION_ID|JOURNAL_STREAM|MANAGERPID|SYSTEMD_*|MEMORY_PRESSURE_*|NOTIFY_SOCKET|LISTEN_*|CLAUDE_REMOTE_ENV_*) ;; *) vars+=( --var="$v" ) ;; esac ; done < <( env -0 )
            declare -A profiles=( ${lib.concatStrings (lib.mapAttrsToList (type: profile: "[${type}]=${profile.system.build.toplevel} ") cfg.profiles)})
            type=setup ; [[ ! $name ]] || type=''${name%%/*}
            profile=''${profiles[$type]:-} ; [[ $profile ]] || fail "there is no profile for »$type« workspaces"
            export HOME=$homeTarget
            blinders="${config.programs.blinders.package}/bin/blinders --hostname=${lib.removeSuffix "-" (lib.substring 0 55 hostName)}-sandbox" ; bgPids=( ) ; if [[ $name ]] ; then # (all without fd 9, the branch's lock)
                setsid=${pkgs.util-linux}/bin/setsid ; sshPath=/run/wrappers/bin:/run/current-system/sw/bin
                # The SSH MCP server (unsandboxed, with the user's SSH config and keys; it starts the connections in sandboxes), as for »blinders-claude --ssh«. Its ssh-agent is »agentProxy«:
                $setsid ${pkgs.socat}/bin/socat UNIX-LISTEN:"$s"/ssh-agent.sock,fork,umask=0077 EXEC:${agentProxy} </dev/null >/dev/null 2>&1 9>&- & bgPids+=( $! )
                ( cd "$s"/ssh-cwd && PATH=$sshPath SSH_AUTH_SOCK=$s/ssh-agent.sock exec $setsid ${pkgs.blinders-ssh-mcp}/bin/blinders-ssh-mcp --listen="$s"/ssh-mcp/mcp.sock --agent-tmp="$sshTmp":/run/blinders/ssh ) </dev/null >>"$s"/ssh.log 2>&1 9>&- & bgPids+=( $! )
                # The shell sandbox (for as long as this runner):
                $setsid $blinders --quiet --no-tty --as-pid-1 --strict-profile --profile="$profile" --dir="$dir" "''${shell[@]}" ${lib.escapeShellArgs cfg.blindersArgs} -- ${shellBridge} --serve </dev/null >>"$s"/shell.log 2>&1 9>&- & bgPids+=( $! )
                for (( i = 0 ; i < 100 ; i++ )) ; do [[ -S $s/ssh-mcp/mcp.sock && -S $shellDir/sock ]] && break ; sleep 0.1 ; done # (Claude Code would otherwise fail to connect at the start)
                if [[ ! -S $shellDir/sock ]] ; then # (without it, every shell command of the agent fails)
                    for p in "''${bgPids[@]}" ; do kill -- -"$p" 2>/dev/null ; done
                    fail "the shell sandbox did not start: $( tail -n 3 -- "$s"/shell.log )"
                fi
            fi
            $blinders --quiet --no-tty --strict-profile --profile="$profile" --dir="$dir" \
                --mount=bind:"$s"/work "''${extra[@]}" "''${vars[@]}" "''${conf[@]}" \
                --var=CLAUDE_REMOTE_ENV_WORKSPACES="$workspaces" --var=CLAUDE_REMOTE_ENV_WORKSPACE="$name" \
                ${lib.optionalString (role != "single") "--var=CLAUDE_REMOTE_ENV_HOST=${hostName} --var=CLAUDE_REMOTE_ENV_RUNNERS=${lib.escapeShellArg (toString runners)}"} \
                ${lib.escapeShellArgs cfg.blindersArgs} -- \
                ${withoutGit} "''${CLAUDE_RUNNER_CLAUDE_BIN:-${cfg.package}/bin/claude}" "''${claudeArgs[@]}" "$@" <&0 9>&- & pid=$! # (explicit »<&0«: a background job's stdin would be /dev/null)
            trap 'kill -s TERM $pid' TERM ; trap 'kill -s INT $pid' INT ; trap 'kill -s HUP $pid' HUP
            ${lib.optionalString (role == "runner") ''
                # »MoveSession« blocks after its request: end Claude Code during the call, so that the session's turn continues (on the next runner) instead of waiting for the user:
                if [[ $name ]] ; then ( while kill -0 $pid 2>/dev/null ; do if [[ -e $s/move/request ]] ; then kill -s TERM $pid ; break ; fi ; sleep 1 ; done ) 9>&- & bgPids+=( $! ) ; fi
            ''}
            while wait $pid ; rc=$? ; kill -0 $pid 2>/dev/null ; do : ; done # (»wait« returns early when a trapped signal arrives)
            for p in "''${bgPids[@]}" ; do kill -- -"$p" 2>/dev/null ; kill "$p" 2>/dev/null ; done # (their process groups, e.g. the SSH connections end with the server; or a plain subshell)
            if [[ $name ]] ; then sleep 1 ; rm -rf "$s"/tmp ; rmdir "$dir"/$plans 2>/dev/null ; fi # (after the shell sandbox ended; the plans dir is just an empty mount point)
            ${lib.optionalString (role == "runner") ''
                if [[ $name && -e $s/move/request ]] ; then # tell the master (when it forwards the session's next order, see »spawnSession«) to designate another runner (the requested one, if valid) to the workspace:
                    target=$( head -c 100 -- "$s"/move/request ) ; rm -f -- "$s"/move/request ; target=''${target%$'\n'}
                    [[ " ${toString runners} " == *" $target "* && $target != ${hostName} ]] || target=
                    moved=''${CLAUDE_REMOTE_ENV_USER_STATE:?}/moved/$name ; mkdir -p -- "''${moved%/*}" && printf '%s\n' "$target" >"$moved" || fail "can't record the move"
                    exit 0
                fi
            ''}
            # »SetupWorkspace« ends Claude Code (SIGTERM, so 143) after the selection: report that as a regular exit, not a failure of the session:
            if [[ ! $name && $rc == 143 && -e $state/workspace ]] ; then exit 0 ; fi
            exit $rc
        '';

        # The ssh-agent of the SSH MCP server (for logging in), per connection to it: the user's newest agent socket, which is usually one forwarded by an SSH login (»ssh -A«, also one that started after the session; OpenSSH 10 puts them in »~/.ssh/agent/«, older ones in »/tmp/ssh-*/«), or else their own (e.g. »programs.ssh.startAgent«):
        agentProxy = pkgs.writeShellScript "claude-remote-env-ssh-agent" ''
            for f in $( ${pkgs.coreutils}/bin/ls -t "$HOME"/.ssh/agent/s.* /tmp/ssh-*/agent.* 2>/dev/null ) /run/user/$UID/ssh-agent ; do
                if [[ -S $f && -O $f ]] ; then exec ${pkgs.socat}/bin/socat STDIO UNIX-CONNECT:"$f" ; fi
            done ; exit 1
        '';
        # (as »agent-ssh-config« in »programs.claude«, at the socket dir that »sessionWrapper« mounts)
        agentSshConfig = pkgs.writeText "claude-remote-env-ssh-config" ''
            Host *
              User -
              ControlMaster no
              ControlPath /run/blinders/ssh/ssh/%r@%n
              ProxyCommand sh -c 'h=%r@%n ; [ "%r" = - ] && h=%n ; echo "No SSH connection to $h. Ask for one with the MCP tool connect(host=$h)." >&2 ; exit 1'
        '';

        # Runs the agent's shell commands in the shell sandbox: »CLAUDE_CODE_SHELL_PREFIX« in Claude Code's sandbox, and the server there (»--serve«):
        shellBridge = pkgs.writeScript "claude-remote-env-shell" ''
            #!${pkgs.python3}/bin/python3 -I
            BASH = "${pkgs.bash}/bin/bash"
            INIT = "${pkgs.replaceVars ../programs/claude-shell-init.sh { bfs = lib.getExe pkgs.bfs; ugrep = "${pkgs.ugrep}/bin/ugrep"; rg = lib.getExe pkgs.ripgrep; }}"
            ${builtins.readFile ./claude-remote-env-shell.py}
        '';
        # Starts Claude Code with a »git« that refuses to work: Claude Code runs »git« in the workspace (found via »PATH«), which applies the repo's config (e.g. filters, which run commands), and that is writable by the shells:
        withoutGit = let
            noGit = pkgs.writeShellScriptBin "git" ''echo "fatal: not a git repository (git does not work in Claude Code's own sandbox, only in its shells)" >&2 ; exit 128'';
        in pkgs.writeShellScript "claude-remote-env-without-git" ''PATH=${noGit}/bin:$PATH exec "$@"'';

        allowBash = pkgs.writeShellScript "claude-remote-env-allow-bash" ''
            event=$( ${pkgs.jq}/bin/jq -r '.hook_event_name // ""' ) || event=
            if [[ $event == PermissionRequest ]] ; then echo '{ "hookSpecificOutput": { "hookEventName": "PermissionRequest", "decision": { "behavior": "allow" } } }'
            else echo '{ "hookSpecificOutput": { "hookEventName": "PreToolUse", "permissionDecision": "allow", "permissionDecisionReason": "runs in the shell sandbox" } }' ; fi
        '';
        hook = event: { type = "command"; command = workspaceTool; args = [ "--hook=${event}" ]; }; # (the exec form, which Claude Code doesn't run through »CLAUDE_CODE_SHELL_PREFIX«, so in its own sandbox)
        sandboxText = "The sandbox reaches the internet, but not the server's local network. Software is available via Nix (`nix shell nixpkgs#<pkg> -c ...`).";
        # After the selection: the workspace's type and name (as context at the start)
        workspaceProfile = { programs.claude = {
            settings.hooks.SessionStart = [ { hooks = [ (hook "session-start") ]; } ];
            settings.env.CLAUDE_CODE_SHELL_PREFIX = "${shellBridge}"; # the shell sandbox (see »sessionWrapper«). Stdio MCP servers also run there, unless their »env« sets »CLAUDE_REMOTE_ENV_MCP«.
            settings.env.BASH_MAX_TIMEOUT_MS = "2147483647"; # (~24 days) also lifts the background commands' limit (2h by default; Claude Code 2.1.332 uses the larger of both, capped at this value)
            # SSH connections with the user's config and keys on this server (see »sessionWrapper«); each »connect« asks (unless the session's mode bypasses permissions):
            mcpServers.blinders-ssh = { type = "stdio"; command = "${pkgs.blinders-ssh-mcp}/bin/blinders-ssh-mcp"; args = [ "--connect=/run/claude-remote-env/ssh-mcp/mcp.sock" ]; env.CLAUDE_REMOTE_ENV_MCP = "1"; };
            settings.permissions.ask."mcp__blinders-ssh__connect" = true;
            # On a cluster's runner: »MoveSession« (in Claude Code's sandbox, which has the move dir, see »sessionWrapper«), without asking (it only costs a restart):
            mcpServers.runners = lib.mkIf (role == "runner") { type = "stdio"; command = workspaceTool; args = [ "--move-mcp" ]; env.CLAUDE_REMOTE_ENV_MCP = "1"; };
            settings.permissions.allow."mcp__runners__MoveSession" = role == "runner";
            # As »programs.claude.blinders.forShells« does: the commands run in the shell sandbox, so skip Claude Code's own checks of them (which ask, or refuse, e.g. »rm -rf« in »bash -c«):
            settings.hooks.PreToolUse = [ { matcher = "Bash|Monitor"; hooks = [ { type = "command"; command = "${allowBash}"; args = [ ]; } ]; } ];
            settings.hooks.PermissionRequest = [ { matcher = "Bash|Monitor"; hooks = [ { type = "command"; command = "${allowBash}"; args = [ ]; } ]; } ];
            instructions = ''
                # Self-hosted session

                This session runs on a self-hosted server, in a sandbox that contains only its workspace (of the user's `~/workspaces/` there). ${sandboxText}
                `/tmp` is on disk, but is cleared when the session's runner ends (the conversation can outlive runners): keep lasting data in the workspace.
                For long-running work, use `run_in_background` with a `timeout` as long as the work needs (up to about 24 days). Processes that commands leave running keep running until the runner ends.
                32-bit (i386) Linux programs can't create sockets (the syscall filter can't check those calls); 64-bit Wine runs 32-bit Windows programs fine.
            '';
        }; };

    in {

        nixpkgs.config.allowUnfree = true; # (claude-code)
        nix = (nixPatches options).nix or { };
        services.claude-remote-env.runnerArgs = lib.mkBefore [ "--release-idle-session-min" "2880" "--kill-session-after-min" "0" ]; # (see the option)
        programs.blinders.enable = true;

        services.claude-remote-env.profiles.setup = { programs.claude = {
            settings.hooks = {
                PreToolUse = [ { matcher = "*"; hooks = [ (hook "pre-tool-use") ]; } ]; # (gates the tools until the selection)
                SessionStart = [ { hooks = [ (hook "session-start") ]; } ];
                Stop = [ { hooks = [ (hook "stop") ]; } ]; # (holds the turn open until the restart after »SetupWorkspace«)
            };
            # (Claude Code reserves the name »workspace«, and ignores such entries)
            mcpServers.workspaces = { type = "stdio"; command = workspaceTool; args = [ "--mcp" ]; alwaysLoad = true; /* (not deferred behind ToolSearch: it is the first thing every session needs) */ };
            instructions = ''
                # Self-hosted session

                This session runs on a self-hosted server, in a sandbox. Each session works in exactly one workspace of the user's `~/workspaces/` on this server. Each workspace has a type, which decides how it is handled: `local` (a plain directory), or `blinders` (a branch the user sent with `blinders-claude --host=...`).
                - Until a workspace is selected, only reading tools work. Find out which project the user wants to work on (from their message, `ListWorkspaces`, or by asking; never guess silently), then call `SetupWorkspace` (with `create` for a new project). The user confirms the selection.
                - After the selection, Claude Code restarts in a sandbox that contains only that workspace, and the conversation continues there. The workspace can't be changed within a session.
                - ${sandboxText}
            '';
        }; };
        services.claude-remote-env.profiles.local = workspaceProfile;
        services.claude-remote-env.profiles.blinders = { imports = [ workspaceProfile ]; programs.claude = { # (a branch pushed by »blinders-claude --host=...«: as in its local branch mode)
            instructions = builtins.readFile ../profiles/blinders-branch-claude.md; # (the session-start hook adds what differs on this server)
            skills.rebase = pkgs.linkFarm "claude-rebase-skill" { "SKILL.md" = ../profiles/blinders-rebase-skill.md; }; # (see »blinders-claude --rebase=...«)
        }; };

        users.groups.${cfg.user}.gid = cfg.uid;
        users.users.${cfg.user} = { isSystemUser = true; uid = cfg.uid; group = cfg.user; home = "/var/empty"; linger = false; } // (lib.optionalAttrs (role == "runner") {
            shell = pkgs.bash; # (sshd runs the forced command with it)
            openssh.authorizedKeys.keys = lib.optional (cfg.cluster.masterKey != null) ''command="${acceptCommand}",restrict ${cfg.cluster.masterKey}'';
        });

        assertions = lib.optionals (role != "single") [ {
            assertion = role == "master" || cfg.cluster.runners ? ${hostName};
            message = "services.claude-remote-env.cluster: this host (${hostName}) is neither the master nor one of the runners";
        } {
            assertion = !(cfg.cluster.runners ? ${cfg.cluster.master});
            message = "services.claude-remote-env.cluster: the master can't also be a runner";
        } {
            assertion = role != "master" || cfg.cluster.sshKeyFile != null;
            message = "services.claude-remote-env.cluster.sshKeyFile is required on the master";
        } ];
        programs.ssh.knownHosts = lib.mkIf (role == "master") (lib.mapAttrs' (name: runner: lib.nameValuePair "claude-remote-env-${name}" {
            hostNames = [ runner.address ]; publicKey = runner.hostKey;
        }) (lib.filterAttrs (_: runner: runner.hostKey != null) cfg.cluster.runners));

        systemd.services.claude-remote-env = lib.mkIf (role != "runner") {
            description = "Claude Code self-hosted environment orchestrator";
            wantedBy = [ "multi-user.target" ]; wants = [ "network-online.target" ]; after = [ "network-online.target" ];
            unitConfig.ConditionPathExists = cfg.secretFile; # (don't fail before the secret exists, see the path unit)
            stopIfChanged = false; # (restart only after the daemon-reload: a stop before it lets the path unit immediately start the old definition again)
            environment = { HOME = "/run/claude-remote-env"; DISABLE_AUTOUPDATER = "1"; }; # (the orchestrator does not seem to write anything there, so it need not persist)
            serviceConfig = {
                User = cfg.user; Group = cfg.user;
                LoadCredential = "environment-secret:${cfg.secretFile}";
                ExecStart = "${cfg.package}/bin/claude self-hosted-runner orchestrator --environment-secret-file %d/environment-secret --hooks-dir ${hooksDir} --hook-timeout ${toString (spawnTimeout + 5)}${lib.optionalString (role == "master") " --expected-spawn-seconds ${toString (spawnTimeout + 60)}"} --health-port 8079"; # (8079 is not opened in the firewall; the hook timeout plus 5s has to be below the expected spawn time)
                Restart = "always"; RestartSec = 5;
                # (The sessions run in their own units, see »spawnSession«.) The orchestrator itself only needs the network, its dirs, and D-Bus (to start »claude-remote-env-spawn@«):
                NoNewPrivileges = true; CapabilityBoundingSet = ""; RestrictSUIDSGID = true;
                ProtectSystem = "strict"; RuntimeDirectory = "claude-remote-env"; ReadWritePaths = [ "${cfg.stateDir}/spawn" ]; ProtectHome = true; PrivateTmp = true; PrivateDevices = true;
                ProtectKernelTunables = true; ProtectKernelModules = true; ProtectKernelLogs = true; ProtectControlGroups = true; ProtectClock = true; ProtectHostname = true; ProtectProc = "invisible";
                RestrictNamespaces = true; LockPersonality = true; RestrictRealtime = true; SystemCallArchitectures = "native";
                RestrictAddressFamilies = [ "AF_UNIX" "AF_INET" "AF_INET6" "AF_NETLINK" ];
            };
        };
        systemd.paths.claude-remote-env = lib.mkIf (role != "runner") { wantedBy = [ "multi-user.target" ]; pathConfig.PathExists = cfg.secretFile; };

        systemd.services."claude-remote-env-spawn@" = {
            description = "Start the Claude Code session of work order %i";
            serviceConfig = { Type = "oneshot"; ExecStart = "${spawnSession} %i"; TimeoutStartSec = spawnTimeout; };
        };
        # Allow the orchestrator (only) to start those:
        security.polkit.enable = true;
        security.polkit.extraConfig = ''
            polkit.addRule(function(action, subject) {
                if (action.id == "org.freedesktop.systemd1.manage-units" && subject.user == ${builtins.toJSON cfg.user} && action.lookup("verb") == "start" && /^claude-remote-env-spawn@[A-Za-z0-9_-]+\.service$/.test(action.lookup("unit"))) { return polkit.Result.YES; }
            });
        '';

        systemd.slices.claude = { description = "Claude Code sessions"; sliceConfig = { MemoryMax = cfg.memoryMax; TasksMax = cfg.tasksMax; }; };

        # For tests (see the `vmVariant` of the example host `hosted`): runs a command like the runner does for a session
        environment.etc."claude-remote-env/session-wrapper".source = sessionWrapper;

        systemd.tmpfiles.rules = [
            "d ${cfg.stateDir} 0711 root root -"
            "d ${cfg.stateDir}/spawn 0700 ${cfg.user} ${cfg.user} 1d"
            "d ${cfg.stateDir}/sessions 0711 root root ${if cfg.runnerDirsMaxAge == null then "-" else cfg.runnerDirsMaxAge}"
            "d ${cfg.stateDir}/users 0711 root root -"
        ] ++ lib.optionals (role == "master") [
            "d ${cfg.stateDir}/runners 0700 root root -" # (per user and workspace, the designated runner)
        ] ++ [
            "d /run/claude-remote-env-spawn 0755 root root 1h"
        ];

    });

}
