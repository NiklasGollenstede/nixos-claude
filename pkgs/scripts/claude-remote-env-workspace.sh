set -u -o pipefail # bash
binaryName=@{args.binaryName:-claude-remote-env-workspace}
description='
    Workspace selection for sessions of a self-hosted Claude Code environment (see »services.claude-remote-env«). Sessions start without a workspace, in a sandbox that only has the user'"'"'s »~/workspaces/«. »SetupWorkspace« (after the user confirmed it) selects one workspace (or creates it), and ends Claude Code, which the runner then restarts in a sandbox with only that workspace.
    Each workspace has a type, which decides how it is handled, and lives in »~/workspaces/<type>/<name>/«. That dir contains »repo/« (the actual workspace, which the session works in), »home/« (the sandbox'"'"'s »~«, created when needed), and possibly type-specific files:
        * »local«: »~/workspaces/local/<name>/« (»create« makes a new one, with »git init« in »repo/«).
        * »blinders«: a branch that the user sent with »blinders-claude --host=...«, in »~/workspaces/blinders/<repo>/<branch>/« (name »<repo>/<branch>«), with »inbox/« for »/rebase«; the session gets (in its profile) blinders'"'"' branch-mode instructions, and (from »session-start«) what differs on the server.
    Internally (state file, »--resolve«, »CLAUDE_REMOTE_ENV_WORKSPACE«), a workspace is identified as »<type>/<name>«, i.e. its dir relative to »~/workspaces/«.
    Modes:
        * »--mcp«: MCP server (stdio) with the tools »ListWorkspaces« and »SetupWorkspace«.
        * »--hook=pre-tool-use« / »--hook=stop« / »--hook=session-start«: Claude Code hooks (event JSON on stdin) that gate the tools until a workspace is selected, hold the turn open for the restart, and inject the workspace state as context.
        * »--resolve=type/name«: print the absolute path of the workspace'"'"'s dir (with »repo/« in it; for the session wrapper), or fail if it is not a valid one.
        * »--move-mcp«: MCP server with the tool »MoveSession«, for sessions on the runners of a cluster.
    Environment (set by the session wrapper):
        »CLAUDE_REMOTE_ENV_WORKSPACES« (the user'"'"'s workspaces dir), »CLAUDE_REMOTE_ENV_WORKSPACE« (the selected workspace'"'"'s »type/name«, empty before the selection), and »CLAUDE_REMOTE_ENV_STATE« (the session'"'"'s state dir, writable only before the selection).
        In a cluster also »CLAUDE_REMOTE_ENV_RUNNERS« (the runners'"'"' names, space separated), »CLAUDE_REMOTE_ENV_HOST« (this host'"'"'s), and »CLAUDE_REMOTE_ENV_NOTICE« (why the session is not on the runner it was meant for, if so).
    State files:
        »workspace« (the selection), »runner« (the runner chosen with it, for the master), and »failed« (written by the master when the workspace'"'"'s runner could not start the session: the workspace, and why).
'
argvDesc=""
declare -g -A allowedArgs=(
    [--mcp]="Run the MCP server."
    [--move-mcp]="Run the MCP server for »MoveSession«."
    [--hook=event]="Run as Claude Code hook for »event« (»pre-tool-use«, »stop«, or »session-start«)."
    [--resolve=id]="Validate and resolve a workspace »type/name«."
)
generic-arg-parse "$@" || exit
generic-arg-help "$binaryName" "$argvDesc" "$description" "" || exit
generic-arg-verify || exit

export PATH=@{pkgs.coreutils}/bin:@{pkgs.findutils}/bin:@{pkgs.git}/bin
jq=@{pkgs.jq!getExe}
workspaces=${CLAUDE_REMOTE_ENV_WORKSPACES:-} selected=${CLAUDE_REMOTE_ENV_WORKSPACE:-} state=${CLAUDE_REMOTE_ENV_STATE:-}
runners=${CLAUDE_REMOTE_ENV_RUNNERS:-} host=${CLAUDE_REMOTE_ENV_HOST:-} notice=${CLAUDE_REMOTE_ENV_NOTICE:-}
function is-runner { [[ $1 && $runners && " $runners " == *" $1 "* ]] ; }
part='[A-Za-z0-9_-][A-Za-z0-9._-]{0,99}' # (one path component of a name: no hidden or special entries)
declare -A namePatterns=( [local]="^$part\$" [blinders]="^$part/$part\$" )
types=( local blinders ) # (in the order to list them)

function valid { # 1: type, 2: name ; prints why not, if not
    [[ $1 && ${namePatterns[$1]:-} ]] || { echo "»$1« is not a workspace type (one of: ${types[*]})" ; return 1 ; }
    [[ $2 =~ ${namePatterns[$1]} ]] || { echo "»$2« is not a valid name for a »$1« workspace (letters, digits, ».«, »_«, »-«$( [[ $1 != blinders ]] || echo '; as »<repo>/<branch>«' ))" ; return 1 ; }
}
function resolve { # 1: type/name ; prints the workspace's dir's absolute (real) path, if it is an existing directory at that (symlink-free) path in »$workspaces«, with a (symlink-free) »repo/« dir
    local id=$1 root path
    valid "${id%%/*}" "${id#*/}" || return 1
    root=$( realpath -e -- "$workspaces" 2>/dev/null ) || { echo "the workspaces directory does not exist" ; return 1 ; }
    path=$root/$id
    [[ -d $path/repo && ! -L $path && ! -L $path/repo ]] || { echo "there is no »${id%%/*}« workspace »${id#*/}« (»~/workspaces/$id/repo/«)" ; return 1 ; }
    [[ $( realpath -e -- "$path/repo" ) == "$path/repo" ]] || { echo "»~/workspaces/$id/repo/« is not a plain directory" ; return 1 ; }
    printf '%s\n' "$path"
}
function describe { # 1: type, 2: name, 3: create ; prints a short description of what selecting it means
    local type=$1 name=$2 create=$3 path=$workspaces/$1/$2/repo what size why
    why=$( valid "$type" "$name" ) || { echo "(fails: $why)" ; return ; }
    if [[ $create == true ]] ; then
        if [[ $type != local ]] ; then echo "(fails: only »local« workspaces can be created)" ; return ; fi
        if [[ -e ${path%/repo} || -L ${path%/repo} ]] ; then echo "(fails: »~/workspaces/local/$name« already exists)" ; return ; fi
        echo "Create the new local workspace »$name« (»~/workspaces/local/$name/repo«, an empty git repository)" ; return
    fi
    why=$( resolve "$type/$name" ) || { echo "(fails: $why)" ; return ; }
    size=$( timeout 5 du -sh -- "$path" 2>/dev/null | cut -f1 ) || size='?'
    case $type in
        local) what=directory ; [[ -e $path/.git ]] && what="git repository" ; echo "Use the local workspace »$name« (»~/workspaces/local/$name/repo«, $what, ${size:-?})" ;;
        blinders) echo "Use the BLINDERS BRANCH »${name#*/}« of the repository »${name%%/*}« (»~/workspaces/blinders/$name/repo«, ${size:-?})" ;;
    esac
}
function branch-instructions { # (for sessions in a »blinders« workspace): what differs from the general branch-mode instructions (in the profile's »CLAUDE.md«)
    local name=${selected#*/} ; local repo=${name%%/*} branch=${name#*/}
    echo "## Branch mode on this self-hosted server

This workspace is the blinders branch »$branch« of the repository »$repo«, which the user moved here with »blinders-claude --host=<host> $branch« (instead of starting a local sandbox). Where it differs from the general branch-mode instructions, this applies:
- The user fetches your commits with »blinders-claude --pull $branch«, and offers upstream states (for »/rebase«) with »blinders-claude --rebase=<ref> $branch«, as for local branches (they know where it is). »blinders-claude --unhost $branch« moves it back to the user's machine, but only while no session uses it (this session holds it while it runs; only one session at a time can use a branch).
- Uncommitted changes are never committed automatically (there is no exit of the sandbox that would do that): commit your work before you end your turn.
- Whether permission prompts are shown depends on the session's mode in claude.ai."
}

if [[ ${args[resolve]:-} ]] ; then resolve "${args[resolve]}" ; exit ; fi


## Hooks

if [[ ${args[hook]:-} ]] ; then
    input=$( cat ) || exit
    # Right after »SetupWorkspace«, Claude Code is about to be ended (see there). Block until then, so that the turn does not end (claude.ai resumes an interrupted turn on the next runner, but waits for the user after a completed one), and so that further tool calls happen only after the restart, in the workspace:
    if [[ ! $selected && $state && -e $state/workspace && ( ${args[hook]} == pre-tool-use || ${args[hook]} == stop ) ]] ; then sleep 50 ; exit 0 ; fi
    case ${args[hook]} in
    stop) ;;
    pre-tool-use)
        [[ ! $selected ]] || exit 0 # (initialized: the sandbox has only the workspace, so no gate is needed)
        tool=$( $jq -r '.tool_name // ""' <<<"$input" )
        function decide { $jq -nc --arg d "$1" --arg r "$2" '{ hookSpecificOutput: { hookEventName: "PreToolUse", permissionDecision: $d, permissionDecisionReason: $r } }' ; exit 0 ; }
        case $tool in
            mcp__workspaces__SetupWorkspace)
                type=$( $jq -r '.tool_input.type // ""' <<<"$input" ) ; name=$( $jq -r '.tool_input.name // ""' <<<"$input" ) ; create=$( $jq -r '.tool_input.create // false' <<<"$input" ) ; runner=$( $jq -r '.tool_input.runner // ""' <<<"$input" )
                # The workspace that the master took back from a failed runner (its »failed« state; only the master and »SetupWorkspace« write that): selecting it again needs no new confirmation:
                if [[ $create != true && $state && -f $state/failed ]] && IFS= read -r previous <"$state"/failed && [[ $previous == "$type/$name" ]] ; then decide allow "This session's previous workspace" ; fi
                where= ; if [[ $runners ]] ; then where=" on the runner »${runner:-(its current one, or any)}«" ; fi
                decide ask "$( describe "$type" "$name" "$create" ) for this session: Claude Code restarts$where in a sandbox that contains only this directory (plus the Nix store and the internet), and the session stays restricted to it." ;;
            mcp__workspaces__*) decide allow "" ;;
            Read|Glob|Grep|LS|TodoWrite|TaskCreate|TaskUpdate|TaskList|TaskGet|WebSearch|WebFetch|ToolSearch|AskUserQuestion) exit 0 ;; # (only sees »~/workspaces/« anyway)
            *) decide deny "No workspace is selected yet, so »$tool« is not available. Find out which project the user wants to work on (ask if unclear; use ListWorkspaces), then call SetupWorkspace. Afterwards, all tools work in that workspace." ;;
        esac ;;
    session-start)
        if [[ $selected ]] ; then
            context="This session's workspace is the »${selected%%/*}« workspace »${selected#*/}« (at »$PWD«). It is the only directory of the user that this sandbox contains: work there. (The workspace was selected with SetupWorkspace; it can not be changed in this session. The selection restarted Claude Code, possibly on a new runner: that is intended, and a tool call reported as interrupted by it did not run.)"
            if [[ $host && $runners ]] ; then context+=$'\n\n'"This session runs on the runner »$host« (of: $runners), which the workspace is designated to. If this runner is too busy, MoveSession moves the session, and the workspace, to another one (a MoveSession call reported as interrupted means it worked)." ; fi
            if [[ $host && $notice ]] ; then context+=$'\n\n'"The session (and its workspace) is now on »$host« because other runners could not start it: $notice. If that undid a MoveSession, it did not work. Tell the user." ; fi
            if [[ ${selected%%/*} == blinders ]] ; then context+=$'\n\n'$( branch-instructions ) ; fi
        else
            context="No workspace is selected for this session yet. Before anything else, find out which project the user wants to work on (from their message, ListWorkspaces, or by asking), and call the SetupWorkspace tool with the workspace's type and name (»create« makes a new »local« one). Until then, only reading tools work, and only in »~/workspaces/«."
            if [[ $state && -f $state/failed ]] ; then
                { IFS= read -r ws ; IFS= read -r why ; } <"$state"/failed
                context="The workspace »${ws#*/}« (type »${ws%%/*}«) was selected for this session, but its runner could not start the session ($why), so the session is back to the workspace selection, on the cluster's master. Tell the user, then select a workspace again with SetupWorkspace (possibly with another »runner«; selecting the same workspace again needs no confirmation), unless they say otherwise. Until then, only reading tools work, and only in »~/workspaces/«."
            fi
        fi
        $jq -nc --arg c "$context" '{ hookSpecificOutput: { hookEventName: "SessionStart", additionalContext: $c } }' ;;
    *) echo "$binaryName: unknown hook »${args[hook]}«" >&2 ; exit 1 ;;
    esac
    exit 0
fi


## MoveSession

if [[ ${args[move-mcp]:-} ]] ; then
    moveDir=${CLAUDE_REMOTE_ENV_MOVE_DIR:-/run/claude-remote-env/move} # (the session wrapper watches it)
    mcpName=runners
    mcpInstructions="This session runs on »$host«, one of the runners ($runners) of this self-hosted server cluster. MoveSession moves it to another one."
    mcpTools=$( $jq -nc --arg runners "$runners" --arg host "$host" '{ tools: [ {
        name: "MoveSession", description: ("Move this session to another runner of the cluster (the current host is »" + $host + "«), e.g. when this one is too busy (see »uptime«, »free«). That also moves the workspace dir (»repo/«, whose sessions all run on the same runner; others move at their next start) and your shell'"'"'s home (»~«). Lost in the move: running background commands and monitors, and »/tmp« (the workspace itself is shared). The call does not return: Claude Code ends, the turn continues on the new runner, and reports this call as interrupted, which means the move worked."),
        inputSchema: { type: "object", properties: {
            runner: { type: "string", enum: ($runners | split(" ") | map(select(. != "" and . != $host))), description: "The runner to move to. Default: the cluster picks one." },
        }, additionalProperties: false },
    } ] }' )
    function mcp-tool { # 1: tool name ; (arguments in »$targs«)
        [[ $1 == MoveSession ]] || { echo "Unknown tool »$1«" ; return 1 ; }
        local runner ; runner=$( $jq -r '.runner // ""' <<<"$targs" )
        [[ ! $runner ]] || is-runner "$runner" || { echo "»$runner« is not one of the runners ($runners)." ; return 1 ; }
        [[ $runner != "$host" ]] || { echo "This session already runs on »$host«." ; return 1 ; }
        [[ -d $moveDir && -w $moveDir ]] || { echo "This session can't be moved (it is not on a runner of a cluster)." ; return 1 ; }
        printf '%s\n' "$runner" >"$moveDir"/request.tmp && mv -- "$moveDir"/request.tmp "$moveDir"/request || return 1
        sleep 120 # (Claude Code ends within seconds, interrupting this call)
        rm -f -- "$moveDir"/request ; echo "The move did not happen (Claude Code was not ended)." ; return 1
    }
    mcp-serve ; exit
fi


## MCP Server

[[ ${args[mcp]:-} ]] || { echo "$binaryName: one of --mcp, --move-mcp, --hook, or --resolve is required" >&2 ; exit 1 ; }

mcpName=workspaces # (as in the MCP config; »workspace« is reserved)
mcpInstructions='This session runs on a self-hosted server, in a sandbox. Until a workspace (of the user'"'"'s »~/workspaces/« there) is selected with »SetupWorkspace«, only reading tools work. After the selection, Claude Code restarts in a sandbox with only that workspace, and the conversation continues there.'
mcpTools=$( $jq -nc '{ tools: [ {
    name: "ListWorkspaces", description: "List the user'"'"'s workspaces on this server, by type, with whether they are git repositories, and their last commit.",
    inputSchema: { type: "object", properties: { }, additionalProperties: false },
    annotations: { readOnlyHint: true },
}, {
    name: "SetupWorkspace", description: "Select the workspace for this session (once, after the user confirms it), or create a new »local« one. Claude Code then restarts in a sandbox with only that workspace, and the current turn continues there automatically (tool calls made before the restart are interrupted; repeat them).",
    inputSchema: { type: "object", properties: {
        type: { type: "string", enum: [ "local", "blinders" ], description: "How the workspace is handled. »local«: a plain directory (»~/workspaces/local/<name>/«). »blinders«: a branch of a repository that the user sent here with »blinders-claude --host=...« (»~/workspaces/blinders/<repo>/<branch>/«); you get the branch-mode instructions, and deliver your work as commits." },
        name: { type: "string", description: "The workspace, as listed by ListWorkspaces: for »local«, a directory name (letters, digits, ».«, »_«, »-«); for »blinders«, »<repo>/<branch>«." },
        create: { type: "boolean", description: "Create a new (»local«) workspace (fails if it exists). Default: false." },
    }, required: [ "type", "name" ], additionalProperties: false },
} ] }' )
if [[ $runners ]] ; then # (in a cluster: the runner to designate the workspace to)
    mcpTools=$( $jq -c --arg runners "$runners" '.tools[1].inputSchema.properties.runner = { type: "string", enum: ($runners | split(" ") | map(select(. != ""))), description: "The runner (machine) of the server cluster to run the workspace on (all sessions of a workspace run on the same runner). Default: the one the workspace already runs on, or else one the cluster picks. Only choose one if the user asks for it, or the last one failed." }' <<<"$mcpTools" )
fi

function mcp-tool { # 1: tool name ; (arguments in »$targs«)
    case $1 in
    ListWorkspaces)
        local root type d n=0 info name
        root=$( realpath -e -- "$workspaces" 2>/dev/null ) || { echo "There are no workspaces (yet): ~/workspaces/ does not exist." ; return 0 ; }
        for type in "${types[@]}" ; do
            local -a dirs=( "$root/$type"/*/ ) ; [[ $type != blinders ]] || dirs=( "$root/$type"/*/*/ )
            local header="Type »$type«:"
            for d in "${dirs[@]}" ; do
                [[ -d $d ]] || continue ; d=${d%/} ; name=${d#"$root/$type"/}
                valid "$type" "$name" >/dev/null && [[ -d $d/repo && $( realpath -e -- "$d/repo" ) == "$d/repo" ]] || continue # (no symlinks)
                [[ ! $header ]] || { echo "$header" ; header= ; } ; n=$(( n + 1 ))
                info=directory ; if [[ -e $d/repo/.git ]] ; then # (read as data: running »git« would apply the repo's config, which sessions of that workspace can write, in this sandbox that has all workspaces)
                    local head last ; head=$( head -c 200 -- "$d/repo/.git/HEAD" 2>/dev/null ) ; last=$( tail -n 1 -- "$d/repo/.git/logs/HEAD" 2>/dev/null | cut -f 2- | head -c 200 ) # TODO: should do this (and likely other reads) with NOFOLLOW (on the entire path)
                    info="git, branch ${head#ref: refs/heads/}, last: ${last:-no commits}"
                fi
                printf '  %s (%s)\n' "$name" "$info"
            done
        done
        (( n )) || echo "There are no workspaces (yet). The user can put directories into ~/workspaces/local/<name>/repo/ or send a branch with »blinders-claude --host=...«, or SetupWorkspace can create a new local one."
        ;;
    SetupWorkspace)
        local type name create path why runner
        type=$( $jq -r '.type // ""' <<<"$targs" ) ; name=$( $jq -r '.name // ""' <<<"$targs" ) ; create=$( $jq -r '.create // false' <<<"$targs" ) ; runner=$( $jq -r '.runner // ""' <<<"$targs" )
        [[ ! $runner ]] || is-runner "$runner" || { echo "»$runner« is not one of the runners${runners:+ ($runners)}." ; return 1 ; }
        if [[ $selected ]] ; then echo "This session already uses the »${selected%%/*}« workspace »${selected#*/}«; it can't be changed (start a new session for another one)." ; return 1 ; fi
        [[ $state && -d $state && -w $state ]] || { echo "The session's state is not available (is this a session of the self-hosted environment?)." ; return 1 ; }
        [[ ! -e $state/workspace ]] || { echo "A workspace was already selected; Claude Code should restart into it momentarily." ; return 1 ; }
        why=$( valid "$type" "$name" ) || { echo "$why" ; return 1 ; }
        if [[ $create == true ]] ; then
            [[ $type == local ]] || { echo "Only »local« workspaces can be created." ; return 1 ; }
            mkdir -p -- "$workspaces/local" && mkdir -- "$workspaces/local/$name" && mkdir -- "$workspaces/local/$name/repo" || { echo "Could not create »~/workspaces/local/$name« (does it exist?)" ; return 1 ; }
            git init -q -b main -- "$workspaces/local/$name/repo" || return 1
        fi
        path=$( resolve "$type/$name" ) || { echo "$path" ; return 1 ; }
        if [[ $type == blinders && -e $path/lock ]] && ! @{pkgs.util-linux}/bin/flock -n "$path"/lock true ; then echo "The blinders branch »$name« is in use by another session (each branch can only be used by one session at a time)." ; return 1 ; fi # (the session wrapper takes the lock)
        path=$path/repo
        rm -f -- "$state/runner" "$state/failed" && if [[ $runner ]] ; then printf '%s\n' "$runner" >"$state/runner" || return 1 ; fi
        printf '%s\n' "$type/$name" >"$state/workspace.tmp" && mv -- "$state/workspace.tmp" "$state/workspace" || return 1
        # End Claude Code (the MCP server's parent) shortly after this result was delivered; the runner starts it again (in the workspace's sandbox) for the next message:
        ( sleep 3 ; kill -TERM "$PPID" ) </dev/null >/dev/null 2>&1 &
        echo "The workspace of this session is now the »$type« workspace »$name«. Claude Code restarts in a moment, in a sandbox with only $path, and this turn then continues there automatically. Carry on with the user's request: calls made before the restart don't run (they block until it, and are then reported as interrupted), so after the restart, check the workspace and repeat them."
        ;;
    *) echo "Unknown tool »$1«" ; return 1 ;;
    esac
}

mcp-serve
