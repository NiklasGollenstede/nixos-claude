set -u -o pipefail
binaryName=@{args.binaryName:-blinders-claude}
description='
    Launch »claude« (Claude Code) in a blinders sandbox, by default in branch mode.
'
argvDesc="[branch [claude-args...]] | --stateless [claude-args...] | --hosted=dir [claude-args...]"
declare -g -A allowedArgs=(
    [--repo=path]="Path to the repository root (or, with »--stateless«, to the directory to work in). Defaults to »./«. In branch mode, this may be a (sub-)repository below the workspace root (the parent of the ».blinders/« dir), which stays blinders' »--dir« (relative to which argument paths are resolved), see blinders' »--repo«. With »--stateless«, it must be the workspace root itself."
    [--stateless]="Instead of branch mode, run Claude directly in »--repo« (which need not be a git repository), mounted read-only (except for shared memory and plans, see below). This writes no state, and needs no ».blinders/« directory (but its profile and env are still used if they exist). Claude's session data does not persist (so there is nothing to »--continue«). Only the »--remote« and »--login« options can be combined with this."
    [-r, --remote]="Enable Remote Control for the session (»claude --remote-control«), so that it can be used from claude.ai/code or the Claude apps. This requires a full login, so this defaults »--login« to »full:state« (or to »full:blinders« if only that already exists)."
    [--login=[type]:[storage]]="How »claude« authenticates in the sandbox. »type« is either »token« (the default): a model-requests-only OAuth token, namely the host's »CLAUDE_CODE_OAUTH_TOKEN« or »ANTHROPIC_API_KEY«, or else one cached in »storage«, or else one obtained via »claude setup-token« (and then cached); or »full«: a full login (as with »claude auth login«, e.g. required for Remote Control) cached in »storage« (or created there via »claude auth login«), whose credentials file is bound read-write into the sandbox, so that token refreshes are persisted. »storage« is one of »blinders« (the default; »\${XDG_STATE_HOME:-~/.local/state}/blinders/global/claude/«, shared by all blinders sandboxes), »state« (»\${XDG_STATE_HOME:-~/.local/state}/blinders/repo/\$key/claude/«, specific to the repository, with »\$key« being its path with all characters other than »[A-Za-z0-9]« replaced by »-«), »home« (only for »full«: the user's own Claude login in »\${CLAUDE_CONFIG_DIR:-~/.claude}/«), or a path beginning with one of »/«, ».«, or »~/«. Note that the sandbox can read the credentials (and, with »full«, replace them), so they should be revocable. (Claude Code does not allow to name the created credentials.)"
    [--history]="When launching »claude« in branch mode, pass »--history« to blinders."
    [--fork-session=uuid]="In branch mode, fork the host's Claude session »uuid« (from any project in »\${CLAUDE_CONFIG_DIR:-~/.claude}/projects/«). Note that the sandbox only sees committed files, and that the whole conversation becomes visible to the sandbox."
    [--ssh=host ...]="Allow the sandboxed claude to connect via SSH to this target (an alias from your SSH config, optionally »user@alias«; repeat the option for more hosts). Connections can be (re-)initiated by the agent using the »connect« tool, which resolves your SSH config and uses your credentials from the host, but establishes the connection inside the sandbox. The agent can then use normal »ssh«, »scp«, »rsync« and »git« commands with that user/host, without needing access to the credentials. There is no further approval of connections on use -- each connection gives the agent everything the remote account can do. Uses »blinders-ssh-mcp«."

    [--run]="Launch claude. This is the default if no other action is given, which in branch mode implies »--commit --pull« as well (so that the branch is pulled when claude exits, with its uncommitted changes if claude exited successfully). Otherwise, it is needed explicitly to launch claude together with other actions (e.g. »--rebase --run --commit --pull«)."
    [--host=target]="Instead of launching claude locally, move the branch to an SSH remote, where sessions can then work on it. This is meant for self-hosted claude-runner environments, see »services.claude-remote-env«. This moves it with blinders' »--host« to »\$target:~/workspaces/blinders/<repo>/<branch>/« (where blinders also builds the local ».blinders/env«, if it is a Nix store path), and copies the branch's Claude session transcripts to the matching project dir there. With »services.claude-remote-env«, you can then start a session in that environment on claude.ai, and tell it to work in the »blinders« workspace »<repo>/<branch>«. Afterwards, »--pull«, »--rebase« (which sends the inbox there), »--branches«, and »--drop« (which first copies the transcripts back) work for the branch as usual. Needs »rsync«, »blinders« (and, for the env, »nix«) on the target, and non-interactive SSH access to it. Can't be combined with other actions."
    [--unhost[=force]]="Move the »branch« that was moved with »--host« back here (so that local sessions can continue it), with blinders' »--unhost«, and copy its Claude session transcripts (new and grown ones) back. Fails while a session there uses the branch (they hold its lock there, as local sandboxes do here). With »force«, end the sessions (and anything else) holding the lock there instead (as by a SIGTERM, which ends their Claude Code; uncommitted changes are moved back as well, but the turn they are working on is cut short). This is a separate blinders call before the other actions (if any), so that e.g. »--unhost --rebase --run« continues the branch here, after offering it the current HEAD to rebase onto."
    [--hosted=dir]="On the host a branch was moved to (with »--host«): run claude in the branch's state in »dir« (e.g. »~/workspaces/blinders/<repo>/<branch>«), with blinders' »--hosted«. As with »--stateless«, only »--remote«, »--login« and »--ssh« can be combined with this. The sandbox writes »dir/repo« (and »dir/home«), so no ».blinders/« dir (profile, env) or agent memory, plans or skills are taken from there: the profile has to come from the bound arguments (or »--blinders-profile«), and the env is »dir/env«, if »--host« built it there."

    [-u, --rebase[=ref]]="Forwarded to blinders (»ref« defaults to »HEAD«)."
    [-p, --pull[=remote]]="Forwarded to blinders."
    [--pull-all]="Forwarded to blinders (needs no »branch«)."
    [--commit[=message]]="Forwarded to blinders."
    [-y, --accept[=hash]]="Forwarded to blinders."
    [-s, --sign[=mode]]="Forwarded to blinders."
    [--drop]="Forwarded to blinders, as a separate call after the other actions (if they succeeded). Before that, the Claude sessions (transcripts and session dirs) created in the sandbox are copied to the host's »\${CLAUDE_CONFIG_DIR:-~/.claude}/projects/«. The copying aborts if file types looks funny, but the log contents could be manipulated, to be careful about »--resume«ing the sessions on the host."
    [-l, --branches]="Forwarded to blinders (needs no »branch«)."

    [--keep-last-branch]="Don't store an explicitly provided »branch« as the last used one (for automated calls, e.g. by »blinders-subagent-mcp«)."
    [--dry-run]="Instead of launching blinders, print the shell-quoted launch command to stdout."
)
details='' ; if [[ @{args.blindersArgs:-} ]] ; then
    details+=$'\nBound blinders arguments:\n    '"$( printf ' %q' "@{args.blindersArgs[@]}" )"$'\n'
fi ; details+='
Details:
    Any arguments »--blinders-name[=value]« (or »--no-blinders-name«) are forwarded to the »blinders« call as »--name[=value]« (or »--no-name«), in their original order and after all arguments generated by '"$binaryName"' (e.g.: »--blinders-mount=ro-bind:~/data:~/data«). This is not checked for being sensible. See »'"$binaryName"' --blinders-help« for options.
    The branch-mode actions (»--run«, »--host«, »--unhost«, »--rebase«, »--pull«, »--pull-all«, »--commit«, »--accept«, »--drop«, »--branches«; see »blinders --help«) are forwarded to blinders, with »branch« (if they need one). If »branch« is omitted, the last used (locally stored) branch name is used.
    »claude-args«, »--fork-session«, »--ssh«, »--remote«, and »--login« need »--run«.
    Without »claude-args«, branch mode continues the branch'"'"'s last session (if any).

    The project'"'"'s agent memory and plans (»autoMemoryDirectory« and »plansDirectory« in ».claude/settings{.local,}.json«) are bound writable into the sandbox, and in branch mode also ».claude/skills« (read-only), unless the sandbox has them anyway (in branch mode: as tracked files of the repository). For a repository below the workspace root, the workspace'"'"'s settings and skills are used if the repository has none.
    The Claude Code configuration inside the sandbox is expected to be provided by the blinders »--profile« (see »profiles.blinders.claude«, which »mkBlindersClaudeInitApp« and »programs.claude« enable in the profiles they configure).

    The closest ».blinders/« dir at or above »--repo« (or, if installed as ».blinders/bin/claude« by »mkBlindersClaudeInitApp«, only and necessarily that one) provides the blinders »--profile« and »--env« (if they exist in it), and holds the branch-mode state (in »branches/« for its own repository, and in »repos/« for ones below it).
'
shortArgsAre=flags dupOptsAre=lists generic-arg-parse "$@" || exit # (»lists«, so that repeated »--blinders-*« options can all be forwarded; for own options, the last one still wins)
shortArgsAre=flags generic-arg-help "$binaryName" "$argvDesc" "$description" "$details" || exit
shortArgsAre=flags allowedUndeclaredArgs='^blinders-.' dupEmptyResets=1 generic-arg-verify || exit # (an empty »--ssh=« clears the previous ones, e.g. bound ones)

function fail { echo "$binaryName: $1" >&2 ; exit "${2:-1}" ; }

blinders-forward-args || exit # sets »blindersFwd« (see »lib.sh«)
jq=@{pkgs.jq!getExe} ; git=@{pkgs.git!getExe}
blinders=( @{pkgs.blinders}/bin/blinders @{args.blindersArgs:+"@{args.blindersArgs[@]}"} )

dryRun= ; if [[ ${args[dry-run]:-} || ${args[blinders-help]:-} ]] ; then dryRun=1 ; fi
function exec-blinders { # (exec)s, or with »--dry-run« prints, »cmd«
    if [[ ${args[dry-run]:-} ]] ; then
        printf '%q ' "${cmd[@]}" ; echo ; exit
    else
        exec "${cmd[@]}"
    fi
}

repo=$( realpath "${args[repo]:-./}" ) || exit
stateless=${args[stateless]:-}
hosted= ; if [[ ${args[hosted]:-} ]] ; then # (blinders checks the dir itself)
    if [[ ${args[repo]:-} || $stateless ]] ; then fail "»--hosted« can't be combined with »--repo« or »--stateless«" ; fi
    hosted=$( realpath -e -- "${args[hosted]}" ) || fail "»--hosted=${args[hosted]}« does not exist"
    repo=$hosted/repo
fi

gitDir=$repo/.git ; if [[ -f $gitDir && ! -L $gitDir ]] ; then
    IFS= read -r line <"$gitDir" || true ; line=${line#gitdir: } ; if [[ $line != /* ]] ; then line=$repo/$line ; fi ; gitDir=$line
fi ; gitDir=$( realpath -m -- "$gitDir" ) || exit
if [[ /$repo/ == */.blinders/* || /$gitDir/ == */.blinders/* ]] ; then
    fail "Refusing to operate on »$repo«, since it is (or uses a git dir) inside a ».blinders/« dir, which may be written by sandboxes"
fi

# The local ».blinders/« dir, which provides the profile, env, and branch-mode state:
if [[ @{args.forceLocalState:-} ]] ; then # installed as ».blinders/bin/claude« (e.g. by »mkBlindersClaudeInitApp«), so use (only) that
    blindersDir=$( realpath -- "$( dirname -- "$( dirname -- "$0" )" )" ) || exit
    if [[ ${blindersDir##*/} != .blinders || ! -d $blindersDir/ ]] ; then fail "Expected to be installed in a ».blinders/« dir (as ».blinders/bin/claude«), but am in »$blindersDir«" ; fi
    if [[ ! -e $blindersDir/profile && ! -v args[blinders-profile] && ! ${args[blinders-help]:-} ]] ; then
        fail "The local blinders profile »$blindersDir/profile« is missing. Re-run the blinders »init« app?"
    fi
elif [[ ! $hosted ]] ; then # use the closest one (if any)
    blindersDir=$( find-blinders-dir "$repo" ) && blindersDir=$blindersDir/.blinders || blindersDir=
else blindersDir= ; fi # (a hosted branch's dir is written by its sandboxes)
if [[ $blindersDir ]] ; then for i in "${!blinders[@]}" ; do # relative »--args-from-file« paths in the bound arguments (see »mkBlindersInitApp«'s »argsFromFile«) are relative to the workspace root, not the CWD
    if [[ ${blinders[i]} =~ ^--args-from-file=([!#?]?)([^/].*)$ ]] ; then blinders[i]=--args-from-file=${BASH_REMATCH[1]}${blindersDir%/*}/${BASH_REMATCH[2]} ; fi
done ; fi

# The workspace root, which the bound arguments (relative paths in them) were written for:
workspace=$repo ; if [[ $blindersDir ]] ; then workspace=${blindersDir%/*} ; fi
if [[ $hosted ]] ; then
    blinders+=( --hosted="$hosted" ) # (blinders uses its »env«, if »--host« built it there)
elif [[ $stateless ]] ; then
    # the bound arguments' relative paths would resolve against the wrong dir, so only the workspace root itself is supported; mapping them would need something like blinders' »--repo« without branch mode
    if [[ $repo != "$workspace" ]] ; then fail "»--stateless« only works in the workspace root (»$workspace«), not in »$repo«" ; fi
    blinders+=( --dir="$repo" )
else
    if [[ $repo != "$workspace" && $repo != "$workspace"/* ]] ; then fail "»--repo« (»$repo«) must be at or below the workspace root (»$workspace«) of the ».blinders/« dir" ; fi
    blinders+=( --dir="$workspace" --repo="$repo" )
fi
if [[ $blindersDir ]] ; then
    if [[ -e $blindersDir/profile ]] ; then blinders+=( --profile='!'"$blindersDir/profile" ) ; fi
    if [[ -e $blindersDir/env ]] ; then blinders+=( --env='!'"$blindersDir/env" ) ; fi
fi


## Branch Selection and Actions

# blinders' branch-mode actions are forwarded as given, in up to three calls, since there are claude-specific steps in between: »--unhost« (then the transcripts are fetched), the others (with »--run«: the launch), and »--drop« (after saving the branch's sessions; with »--branches« after it).
pre=( ) mid=( ) post=( )
for name in unhost rebase pull pull-all commit accept sign drop branches ; do
    if [[ ! -v args[$name] ]] ; then continue ; fi ; value=${args[$name]}
    if [[ $name == rebase && $value == 1 ]] ; then value=HEAD ; fi
    if [[ $name == sign && ! $value ]] ; then arg=--no-sign ; elif [[ $value == 1 ]] ; then arg=--$name ; elif [[ $value ]] ; then arg=--$name=$value ; else continue ; fi
    case $name in unhost) pre+=( "$arg" ) ;; drop) post+=( "$arg" ) ;; branches) if (( ${#post[@]} )) ; then post+=( "$arg" ) ; else mid+=( "$arg" ) ; fi ;; *) mid+=( "$arg" ) ;; esac
done
host=${args[host]:-} run=${args[run]:-} implicitRun= ; if [[ ! $host ]] && (( ${#pre[@]} + ${#mid[@]} + ${#post[@]} == 0 )) ; then run=1 implicitRun=1 ; fi
function blinders-call { # 1...: blinders arguments (actions) ; runs blinders with them, or with »--dry-run«, prints the command
    local -a cmd=( "${blinders[@]}" "$@" ${blindersFwd[@]+"${blindersFwd[@]}"} )
    if [[ $dryRun ]] ; then printf '%q ' "${cmd[@]}" ; echo ; else "${cmd[@]}" ; fi
}
function drop-actions { exit "$1" ; } # 1: exit code of the previous actions ; (see below)

stateDir= ; branch= ; if [[ $stateless || $hosted ]] ; then
    for name in history fork-session keep-last-branch host unhost rebase pull pull-all commit accept sign drop branches ; do
        if [[ -v args[$name] ]] ; then fail "»--$name« can't be combined with »--${hosted:+hosted}${stateless:+stateless}«" ; fi
    done
else
    stateDir=$workspace/.blinders/branches ; if [[ $repo != "$workspace" ]] ; then # (blinders' default, but passed explicitly for sub-repos, since it is used here too (and in that case, ».blinders/« exists already))
        rel=${repo#"$workspace"/} ; rel=${rel//-/--} ; rel=${rel//\//-} ; stateDir=$workspace/.blinders/repos/$rel
        blinders+=( --state="$stateDir" )
    fi

    function mkdir-state { # 1: dir below »stateDir« (or itself) ; creates it, and like blinders, ».blinders/.gitignore« when creating the default ».blinders/«
        if [[ ! -e $workspace/.blinders ]] ; then mkdir -- "$workspace"/.blinders && printf '*\n' >"$workspace"/.blinders/.gitignore || exit ; fi
        mkdir -p -- "$1" || exit
    }
    lastFile=$stateDir/.last-branch # (branch names can't start with ».«)
    if (( ${#argv[@]} )) ; then
        branch=${argv[0]} ; argv=( "${argv[@]:1}" )
        if [[ ! $branch =~ ^[A-Za-z0-9_-][A-Za-z0-9._-]*$ ]] ; then fail "Invalid branch name »$branch«" ; fi
        if [[ ! ${args[drop]:-} && ! ${args[keep-last-branch]:-} && ! $dryRun ]] ; then mkdir-state "$stateDir" && printf '%s\n' "$branch" >"$lastFile" || exit ; fi
    fi
    if [[ ! $run ]] ; then
        if (( ${#argv[@]} )) || [[ ${args[fork-session]:-} || ${args[ssh]:-} || ${args[remote]:-} || -v args[login] ]] ; then fail "claude arguments, »--fork-session«, »--ssh«, »--remote«, and »--login« need »--run«" ; fi
    fi
    function use-last-branch { # sets »branch« to the last used one, if it was not provided explicitly ; if there is none, fails, or (with »--blinders-help«) returns false
        if [[ $branch ]] ; then return ; fi
        if [[ -f $lastFile ]] ; then read -r branch <"$lastFile" || true ; fi
        if [[ ! $branch ]] ; then
            if [[ ${args[blinders-help]:-} ]] ; then return 1 ; fi
            fail "No »branch« provided, and no branch was used before"
        fi
    }

    # Branches moved to an SSH remote (»--host«): blinders itself moves, pulls, rebases, lists, drops, and moves them back (see its »--host«). This only adds their Claude session transcripts.
    function moved-to { [[ -f $stateDir/$1/repo && ! -L $stateDir/$1/repo ]] && head -c 256 -- "$stateDir/$1/repo" ; } # 1: branch ; prints »target:dir«, if it was moved
    function lock-branch { # 1: branch ; takes its lock (in »$lock«), so that no local sandbox (or other operation) uses it meanwhile
        mkdir-state "$stateDir/$1" && exec {lock}>>"$stateDir/$1"/lock || exit
        @{pkgs.util-linux}/bin/flock -n $lock || fail "Branch-mode branch »$1« is in use"
    }
    function copy-transcripts { # 1: source dir, 2: destination dir (each may be »target:path«) ; copies the Claude session transcripts and session dirs (only regular files and dirs) that are new or newer, never deleting anything
        @{pkgs.rsync}/bin/rsync -rt --update --no-links --no-specials --no-devices --ignore-missing-args --mkpath --chmod=Du=rwx,Dgo=,Fu=rw,Fgo= \
            --include='/????????-????-????-????-????????????.jsonl' --include='/????????-????-????-????-????????????/***' --exclude='*' -e ssh -- "$1" "$2" \
        || fail "Copying the Claude session transcripts of »$branch« from »$1« to »$2« failed"
    }
    function transcripts-dirs { # 1: target:dir (where the branch is) ; sets »localTranscripts« (in the branch's home, which its sandboxes control, so only use it while holding the lock) and »remoteTranscripts« (»target:path«: the project dir there, see »services.claude-remote-env«)
        local home ; home=$( ssh -- "${1%%:*}" 'cd && pwd -P' ) && [[ $home == /* ]] || fail "Connecting to »${1%%:*}« failed"
        localTranscripts=$stateDir/$branch/home/.claude/projects/$( printf %s "$repo" | tr -c A-Za-z0-9 - ) # shortcut: only the sessions started in the repo's root (as local and remote sessions are), not ones in its sub-dirs
        remoteTranscripts=${1%%:*}:$home/.claude/projects/$( printf %s "$home/${1#*:}/repo" | tr -c A-Za-z0-9 - )
        if [[ $( realpath -m -- "$localTranscripts" ) != "$localTranscripts" ]] ; then fail "»$localTranscripts« is not a canonical path (contains symlinks?)" ; fi
    }
    function fetch-transcripts { # 1: target:dir ; copies them from there into the branch's home
        lock-branch "$branch" ; transcripts-dirs "$1" ; copy-transcripts "$remoteTranscripts/" "$localTranscripts/" ; exec {lock}>&-
    }
    function send-transcripts { # 1: target:dir ; copies them from the branch's home to there
        lock-branch "$branch" ; transcripts-dirs "$1" ; copy-transcripts "$localTranscripts/" "$remoteTranscripts/" ; exec {lock}>&-
    }
    function save-sessions { # 1: branch ; copies the Claude sessions from the (about to be dropped) branch's home into the host's, as new files only
        # This reads from the sandbox-controlled home (as an exception), but only while holding the branch's lock (no sandbox processes can then exist), through a symlink-free path, and only copies (never parses) transcripts. Those are untrusted data: don't »--resume« them on the host.
        local state=$stateDir/$1 lock src key f name dst count=0 bad
        local projects=$state/home/.claude/projects hostProjects=${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects
        local wsKey ; wsKey=$( printf %s "$workspace" | tr -c A-Za-z0-9 - )
        local uuid='[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}'
        if [[ ! -e $state/lock ]] ; then return 0 ; fi # (no such branch, or nothing ever ran)
        exec {lock}>>"$state"/lock || exit
        @{pkgs.util-linux}/bin/flock -n $lock || fail "Branch-mode branch »$1« is in use"
        if [[ ! -e $projects && ! -L $projects ]] ; then exec {lock}>&- ; return 0 ; fi
        if [[ $( realpath -m -- "$projects" ) != "$projects" || ! -d $projects ]] ; then fail "»$projects« is not a canonical path to a directory (contains symlinks?). Not dropping »$1«" ; fi
        for src in "$projects"/* ; do
            key=${src##*/} ; if [[ ! -e $src && ! -L $src ]] ; then continue ; fi
            if [[ $key != "$wsKey" && $key != "$wsKey"-* ]] ; then echo "$binaryName: Warning: Not saving Claude sessions of »$key« (not of the workspace)" >&2 ; continue ; fi
            if [[ -L $src || ! -d $src ]] ; then fail "»$src« is not a directory. Not dropping »$1«" ; fi
            dst=$hostProjects/$key
            for f in "$src"/* ; do
                name=${f##*/} ; if [[ ! $name =~ ^$uuid(\.jsonl)?$ ]] ; then continue ; fi # (only transcripts and session dirs, notably not »memory/«)
                if [[ -e $dst/$name || -L $dst/$name ]] ; then continue ; fi
                if [[ -L $f ]] || { [[ $name == *.jsonl ]] && [[ ! -f $f ]] ; } || { [[ $name != *.jsonl ]] && [[ ! -d $f ]] ; } ; then fail "»$f« has an unexpected type. Not dropping »$1«" ; fi
                bad=$( @{pkgs.findutils}/bin/find -P "$f" ! -type f ! -type d -print -quit ) || exit
                if [[ $bad ]] ; then fail "»$bad« is not a regular file or directory. Not dropping »$1«" ; fi
                mkdir -p -- "$dst" && rm -rf -- "$dst/.$name.part" || exit
                cp -R -P -- "$f" "$dst/.$name.part" && mv -T -- "$dst/.$name.part" "$dst/$name" || { rm -rf -- "$dst/.$name.part" ; fail "Failed to copy »$f«. Not dropping »$1«" ; }
                count=$(( count + 1 ))
            done
        done
        exec {lock}>&- # (blinders takes the lock itself)
        if (( count )) ; then echo "$binaryName: Saved $count Claude session transcript(s)/dir(s) of »$1« to »$hostProjects/«." >&2 ; fi
    }

    if [[ $run || $host ]] || [[ ${args[unhost]:-}${args[rebase]:-}${args[pull]:-}${args[commit]:-}${args[accept]:-}${args[drop]:-} ]] ; then
        use-last-branch || branch='<missing>' # (for »--blinders-help«)
        blinders+=( --branch="$branch" )
    fi
    if [[ $implicitRun ]] ; then mid=( --commit --pull ) ; fi
    moved= ; if [[ $branch ]] ; then moved=$( moved-to "$branch" ) || moved= ; fi

    if (( ${#pre[@]} )) ; then # move the branch back, then fetch the transcripts its sessions there wrote (afterwards, none there can write them anymore)
        if [[ ! $moved ]] ; then fail "Branch-mode branch »$branch« was not moved anywhere (with »--host«)" ; fi
        blinders-call "${pre[@]}" || exit
        if [[ ! $dryRun ]] ; then fetch-transcripts "$moved" ; fi ; moved=
        if [[ ! $run ]] && (( ${#mid[@]} + ${#post[@]} == 0 )) ; then echo "Continue it here with: $binaryName $branch" >&2 ; exit 0 ; fi
    fi

    if [[ $host ]] ; then # move the branch to the host
        if [[ $run ]] || (( ${#mid[@]} + ${#post[@]} )) ; then fail "»--host« can't be combined with other actions" ; fi
        if [[ ! $host =~ ^[A-Za-z0-9_][A-Za-z0-9_.@-]*$ ]] ; then fail "Invalid »--host=$host«" ; fi
        if [[ $moved ]] ; then fail "Branch-mode branch »$branch« was moved to »$moved« already$( [[ ${moved%%:*} == "$host" ]] || echo " (move it back with »--unhost« first)" )" ; fi
        repoName=${repo##*/} ; if [[ ! $repoName =~ ^[A-Za-z0-9_-][A-Za-z0-9._-]*$ ]] ; then fail "The repository's directory name »$repoName« is not usable as a workspace name on the host" ; fi
        remoteDir=workspaces/blinders/$repoName/$branch # (relative to the remote home; the layout of »services.claude-remote-env«)
        blinders-call --host="$host:$remoteDir" || exit # (creates (or updates) the branch's repository as for a local session, and moves it there)
        if [[ $dryRun ]] ; then exit 0 ; fi
        send-transcripts "$host:$remoteDir"
        echo "Start a session in its self-hosted environment on claude.ai, and ask it to work in the »blinders« workspace »$repoName/$branch«. Fetch its commits with: $binaryName --pull $branch" >&2
        exit 0
    fi

    function drop-actions { # 1: exit code of the previous actions ; runs »post« (»--drop«), after saving the branch's sessions
        if (( ${#post[@]} == 0 )) ; then exit "$1" ; fi
        if [[ $1 != 0 ]] ; then echo "$binaryName: Not dropping »$branch«, since a previous step failed" >&2 ; exit "$1" ; fi
        if [[ ! $dryRun ]] ; then
            if moved=$( moved-to "$branch" ) ; then fetch-transcripts "$moved" ; fi # (to be saved like local ones; blinders then removes it there)
            save-sessions "$branch"
        fi
        blinders-call "${post[@]}" ; local code=$?
        if [[ ! $dryRun && $code == 0 && -f $lastFile && $( head -n1 -- "$lastFile" ) == "$branch" ]] ; then rm -f -- "$lastFile" ; fi
        exit $code
    }
    if [[ $run && $moved ]] ; then fail "Branch-mode branch »$branch« was moved to »$moved« (with »--host«). Continue it there, or move it back with »--unhost«" ; fi
fi
if [[ ! $run ]] ; then
    code=0 ; if (( ${#mid[@]} )) ; then blinders-call "${mid[@]}" || code=$? ; fi
    drop-actions $code
fi
if [[ ${args[history]:-} ]] ; then blinders+=( --history ) ; fi


## Sandbox Setup

# Files passed into the sandbox. They have to exist until the sandbox ends, so blinders is not »exec«ed.
tmp=$( mktemp -d ) || exit
function cleanup { # (the SSH servers (in the listener's process group) end their masters on their own, and cope with »$tmp« being removed)
    if [[ ${SSH_LISTENER_PID:-} ]] ; then kill -TERM -- -"$SSH_LISTENER_PID" 2>/dev/null ; fi
    rm -rf -- "$tmp"
} ; trap cleanup EXIT
function add-mount { # 1: type, 2: source (absolute), 3: target
    if [[ $2 == *:* ]] ; then fail "Can't mount »$2« into the sandbox, since its path contains a »:«" ; fi
    blinders+=( --mount="$1:!$2:$3" )
}
setup= # shell code to run in the sandbox (after its environment is set up), before starting claude

if [[ $stateless ]] ; then
    sessionName=s/${repo##*/}
    blinders+=( --read-only=. --overlay-glob=!**/.git/ )
elif [[ $hosted ]] ; then
    sessionName=b/${hosted%/*} ; sessionName=b/${sessionName##*/}/${hosted##*/} # (as in branch mode, for »~/workspaces/blinders/<repo>/<branch>«)
else
    sessionName=b/${repo##*/}/$branch
fi

claudeBin=@{args.claudeBin:-claude}
hostClaude=$( type -P "$claudeBin" 2>/dev/null ) && hostClaude=$( realpath -- "$hostClaude" ) || hostClaude= # (for logging in, and to be provided to the sandbox)
if [[ $hostClaude == /nix/store/* ]] ; then setup+="PATH=$( printf %q "${hostClaude%/*}" ):\$PATH ; " ; fi
claudeArgs=( --name="$sessionName" )
projectKey=$( printf %s "$repo" | tr -c A-Za-z0-9 - ) # (claude's escaping of the project path)


## Shared Agent Files

# Share the project's local agent memory, plans and skills, unless the sandbox has them anyway (in branch mode: tracked in the repo; stateless: in the (read-only) directory, which is fine for the skills only).
# Mount them where the sandbox's claude looks for them: the configured path if the setting is in a settings file the sandbox sees (stateless: any; branch mode: tracked ones), the default location in ~ otherwise.
function claude-setting { # 1: key ; prints the setting's value (as absolute path) and (if the sandbox sees it) the file defining it, from the project's (local) settings, or else the workspace's
    local root file value ; for root in "$repo" ${workspace:+"$workspace"} ; do
        for file in "$root"/.claude/settings.local.json "$root"/.claude/settings.json ; do
            if [[ -f $file ]] && value=$( $jq -er --arg k "$1" '.[$k] | strings' "$file" 2>/dev/null ) ; then
                value=${value/#\~\//$HOME/} ; if [[ $value != /* ]] ; then value=$root/$value ; fi ; printf '%s\n' "$value"
                if [[ $root == "$repo" ]] && { [[ $stateless ]] || $git -C "$repo" ls-files --error-unmatch -- "$file" &>/dev/null ; } ; then echo "$file" ; fi ; return
            fi
        done
    done ; return 1
}
function share-dir { # 1: path (relative to the repo), 2: mount type, 3: default target in the sandbox, 4?: the (visible) file that configured the path ; sets »sharedPath« and »sharedTarget« (if mounted)
    local path ; path=$( cd "$repo" && realpath -s -m -- "${1/#\~\//$HOME/}" ) || exit ; sharedPath= sharedTarget=
    if [[ $path == "$repo" || $path == "$repo"/* ]] ; then
        if [[ $stateless ]] ; then if [[ $2 == ro-bind ]] ; then return ; fi
        elif [[ $( $git -C "$repo" ls-files -- "$path" ) ]] ; then return ; fi
    fi
    if [[ ! -e $path ]] ; then if [[ $2 == ro-bind ]] ; then return ; fi ; [[ $dryRun ]] || mkdir -p -- "$path" || exit ; fi
    sharedPath=$path ; if [[ ${4:-} ]] ; then sharedTarget=$path ; else sharedTarget=$3 ; fi
    add-mount "$2" "$sharedPath" "$sharedTarget"
}
claudeHome='~/.claude'
if [[ $hosted ]] ; then : # (its repo is written by its sandboxes, so its settings can't decide what gets mounted)
elif setting=$( claude-setting autoMemoryDirectory ) ; then
    { read -r value ; read -r from ; } <<<"$setting"
    share-dir "$value" bind "$claudeHome/projects/$projectKey/memory" "$from"
fi
if [[ ${sharedTarget:-} ]] ; then # claude (also on the host) reads the memory index without permission checks, following symlinks. Bind it onto itself, so that the sandbox can't replace it (with a symlink):
    if [[ -L $sharedPath/MEMORY.md || ( -e $sharedPath/MEMORY.md && ! -f $sharedPath/MEMORY.md ) ]] ; then fail "»$sharedPath/MEMORY.md« is not a regular file" ; fi
    [[ -e $sharedPath/MEMORY.md || $dryRun ]] || : >"$sharedPath"/MEMORY.md || exit
    add-mount bind "$sharedPath"/MEMORY.md "$sharedTarget"/MEMORY.md
fi
if [[ ! $hosted ]] ; then
    if setting=$( claude-setting plansDirectory ) ; then { read -r value ; read -r from ; } <<<"$setting" ; share-dir "$value" bind "$claudeHome/plans" "$from" ; fi
    skills=$repo/.claude/skills ; if [[ ! -e $skills ]] ; then skills=$workspace/.claude/skills ; fi # (the workspace's, for sub-repos without their own)
    share-dir "$skills" ro-bind "$claudeHome/skills" # (read-only: skills can grant tools and define hooks, which the host's claude would run unsandboxed)
fi

if [[ $blindersDir && -e $blindersDir/profile && ! -e $blindersDir/profile/etc/claude-code/managed-settings.json ]] ; then
    echo "$binaryName: Warning: The blinders profile does not provide a Claude Code configuration (/etc/claude-code/). Consider enabling »profiles.blinders.claude« in it (or using »mkBlindersClaudeInitApp«)." >&2
fi

if [[ ${args[blinders-help]:-} ]] ; then rm -rf -- "$tmp" ; cmd=( "${blinders[@]}" "${blindersFwd[@]}" ) ; exec-blinders ; fi # (all non-login arguments are collected, and blinders won't launch anything anyway)


## Login

# Logins are stored outside of any ».blinders/« dir (which sandboxes can read), shared by all sandboxes or per repository (with the same key as claude uses for projects):
loginsDir=${XDG_STATE_HOME:-$HOME/.local/state}/blinders
globalLoginDir=$loginsDir/global/claude
repoLoginDir=$loginsDir/repo/$projectKey/claude
login=${args[login]:-}
if [[ ${args[remote]:-} ]] ; then
    claudeArgs+=( --remote-control="$sessionName" )
    if [[ ! $login ]] ; then
        if [[ -s $globalLoginDir/.credentials.json && ! -s $repoLoginDir/.credentials.json ]] ; then
            login=full:blinders
        else # (the login is specific to this repo, and claude.ai names logins after the host that last used them)
            hostname=blinders-${repo##*/} ; hostname=${hostname//[^A-Za-z0-9._-]/-} ; hostname=${hostname:0:64} ; while [[ $hostname == *[._-] ]] ; do hostname=${hostname%?} ; done
            login=full:state ; blinders+=( --hostname="$hostname" )
        fi
    fi
fi
loginType=${login%%:*} ; loginStorage= ; if [[ $login == *:* ]] ; then loginStorage=${login#*:} ; fi
loginType=${loginType:-token} ; loginStorage=${loginStorage:-blinders}
if [[ ! $loginType =~ ^(token|full)$ || ! $loginStorage =~ ^(home|blinders|state|/.*|\..*|~/.*)$ ]] ; then fail "Invalid --login=»$login«" ; fi
if [[ $loginType == token && $loginStorage == home ]] ; then fail "»--login=token:home« is not supported (the user's Claude login is not a token)" ; fi
case $loginStorage in
    home) storageDir=${CLAUDE_CONFIG_DIR:-$HOME/.claude} ;;
    blinders) storageDir=$globalLoginDir ;;
    state) storageDir=$repoLoginDir ;;
    *) storageDir=$( cd "$repo" && realpath -s -m -- "${loginStorage/#\~\//$HOME/}" ) || exit ;;
esac

if [[ $loginType == full ]] ; then
    credFile=$storageDir/.credentials.json
    if [[ $loginStorage == home ]] ; then
        accountFile=${CLAUDE_CONFIG_DIR:-$HOME}/.claude.json
    else
        accountFile=$storageDir/.account.json
    fi
    if [[ -L $credFile || ( -e $credFile && ! -f $credFile ) ]] ; then fail "»$credFile« exists but is not a regular file" ; fi
    if [[ ! -s $credFile && $dryRun ]] ; then echo "$binaryName: No Claude login found in »$credFile«. Not logging in for »--dry-run«." >&2 ; fi
    if [[ ! -s $credFile && ! $dryRun ]] ; then
        echo "$binaryName: No Claude login found in »$credFile«. Running »claude auth login« to create one ..." >&2
        if [[ ! $hostClaude ]] ; then fail "»claude« not found in PATH, provide it for login." ; fi
        { : </dev/tty ; } 2>/dev/null || fail "No terminal to log in with (e.g. when started by »blinders-subagent-mcp«). Run (e.g.) »blinders-claude« interactively once to log in."
        if [[ $loginStorage == home ]] ; then
            "$hostClaude" auth login </dev/tty >/dev/tty || fail "»claude auth login« failed"
        else # (log in with a fresh config dir, and keep only the credentials and account info)
            mkdir -m 700 -- "$tmp"/login || exit
            CLAUDE_CONFIG_DIR=$tmp/login "$hostClaude" auth login </dev/tty >/dev/tty || fail "»claude auth login« failed"
            if [[ ! -s $tmp/login/.credentials.json ]] ; then fail "»claude auth login« did not create »$tmp/login/.credentials.json«" ; fi
            mkdir -p -m 700 -- "${credFile%/*}" && ( umask 077
                $jq '.oauthAccount // null' "$tmp"/login/.claude.json >"$accountFile" 2>/dev/null || echo null >"$accountFile"
                cp -- "$tmp"/login/.credentials.json "$credFile"
            ) || exit
        fi
        if [[ ! -s $credFile ]] ; then fail "Claude login did not create »$credFile«" ; fi
    fi
    # The account info (normally in »~/.claude.json«) is (only) written by the host, so copy it into the sandbox:
    if [[ $loginStorage == home ]] ; then filter='.oauthAccount // null' ; else filter=. ; fi
    $jq "$filter" -- "$accountFile" >"$tmp"/claude-account.json 2>/dev/null || echo null >"$tmp"/claude-account.json
    add-mount ro-bind "$tmp"/claude-account.json /run/blinders/claude-account.json
    add-mount bind "$credFile" '~/.claude/.credentials.json'
    setup+="$jq -e --slurpfile a /run/blinders/claude-account.json '\$a[0] == null or .oauthAccount == \$a[0]' ~/.claude.json >/dev/null 2>&1 || {
        @{pkgs.coreutils}/bin/cat -- ~/.claude.json 2>/dev/null | $jq -n --slurpfile a /run/blinders/claude-account.json '(try input catch {}) | .oauthAccount = \$a[0]' >~/.claude.json.new && @{pkgs.coreutils}/bin/mv -f -- ~/.claude.json.new ~/.claude.json
    } ; "
else
    # Pass the credential as (ro) file instead of as environment variable (which would be visible in the process list):
    if [[ ${CLAUDE_CODE_OAUTH_TOKEN:-} ]] ; then tokenName=CLAUDE_CODE_OAUTH_TOKEN ; token=$CLAUDE_CODE_OAUTH_TOKEN
    elif [[ ${ANTHROPIC_API_KEY:-} ]] ; then tokenName=ANTHROPIC_API_KEY ; token=$ANTHROPIC_API_KEY
    else
        tokenFile=$storageDir/.oauth-token
        token= ; tokenName=CLAUDE_CODE_OAUTH_TOKEN
        if [[ -f $tokenFile && ! -L $tokenFile ]] ; then token=$( head -n 1 -- "$tokenFile" ) ; fi
        if [[ ! $token && $dryRun ]] ; then echo "$binaryName: No Claude token found in »$tokenFile«. Not logging in for »--dry-run«." >&2 ; fi
        if [[ ! $token && ! $dryRun ]] ; then
            echo "$binaryName: No Claude token found. Running »claude setup-token« to obtain one (it will be cached in $tokenFile) ..." >&2
            if [[ ! $hostClaude ]] ; then fail "»claude« not found in PATH, provide it for login or populate the token cache manually." ; fi
            { : </dev/tty ; } 2>/dev/null || fail "No terminal to log in with (e.g. when started by »blinders-subagent-mcp«). Run (e.g.) »blinders-claude« interactively once to log in."
            @{pkgs.util-linux}/bin/script -q -e -c "$( printf %q "$hostClaude" ) setup-token" "$tmp"/setup-token.log </dev/tty >/dev/tty || fail "»claude setup-token« failed"
            # (escape sequences (e.g. cursor movements) may separate the token from the following text, so replace them with spaces; the token may be wrapped onto multiple lines, so append following lines that look like token continuations)
            token=$( tr -d '\r' <"$tmp"/setup-token.log | @{pkgs.gnused}/bin/sed -E 's/\x1b\[[0-9;?]*[A-Za-z]/ /g' | @{pkgs.gawk}/bin/awk '
                function end() { if (t != "") last = t ; t = "" }
                { sub(/[ \t]+$/, "") }
                t != "" { s = $0 ; sub(/^[ \t]+/, "", s) ; if (s ~ /^[A-Za-z0-9_-]+$/) { t = t s ; next } ; end() }
                match($0, /sk-ant-oat[0-9]*-[A-Za-z0-9_-]+/) { t = substr($0, RSTART, RLENGTH) ; if (RSTART + RLENGTH - 1 < length($0)) end() }
                END { end() ; print last }
            ' ) || token=
            if [[ $token ]] ; then echo "$binaryName: Got token ${token:0:14}...${token: -4} (${#token} characters)." >&2 ; fi
            if [[ ! $token ]] ; then read -rsp "Could not find the token in the output. Paste it here: " token </dev/tty ; echo >&2 ; fi
            if [[ ! $token =~ ^sk-ant-[A-Za-z0-9_-]+$ ]] ; then fail "Did not get a valid Claude token" ; fi
            mkdir -p -m 700 -- "${tokenFile%/*}" && ( umask 077 ; printf '%s\n' "$token" >"$tokenFile" ) || exit
        fi
    fi
    ( umask 077 ; printf '%s\n' "$token" >"$tmp"/claude-token ) || exit ; unset token
    add-mount ro-bind "$tmp"/claude-token /run/blinders/claude-token
    setup+="read -r $tokenName </run/blinders/claude-token && export $tokenName ; "
fi
setup+="$jq -e --arg d \"\$PWD\" '.hasCompletedOnboarding and .projects[\$d].hasTrustDialogAccepted' ~/.claude.json >/dev/null 2>&1 || {
    @{pkgs.coreutils}/bin/cat -- ~/.claude.json 2>/dev/null | $jq -n --arg d \"\$PWD\" '(try input catch {}) | .hasCompletedOnboarding = true | .projects[\$d].hasTrustDialogAccepted = true' >~/.claude.json.new && @{pkgs.coreutils}/bin/mv -f -- ~/.claude.json.new ~/.claude.json
} ; "


## Fork Session

if [[ ${args[fork-session]:-} ]] ; then
    sid=${args[fork-session]} ; if [[ ! $sid =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] ; then fail "»--fork-session« expects a (lowercase) session UUID, not »$sid«" ; fi
    srcFile= ; for f in "${CLAUDE_CONFIG_DIR:-$HOME/.claude}"/projects/*/"$sid".jsonl ; do if [[ -f $f && ! -L $f ]] ; then srcFile=$f ; break ; fi ; done
    if [[ ! $srcFile ]] ; then fail "No Claude session »$sid« found in »${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects/«" ; fi
    if [[ ! $dryRun ]] ; then
        # The branch's home is controlled by its sandbox, so only write to it while holding the branch's lock (no sandbox processes can then exist), through a symlink-free path, and only as new files:
        forkState=$stateDir/$branch ; forkTarget=$forkState/home/.claude/projects/$projectKey
        mkdir-state "$forkState" && exec {forkLock}>>"$forkState"/lock || exit
        @{pkgs.util-linux}/bin/flock -n $forkLock || fail "Branch-mode branch »$branch« is in use"
        if [[ $( realpath -m -- "$forkTarget" ) != "$forkTarget" ]] ; then fail "»$forkTarget« is not a canonical path (contains symlinks?)" ; fi
        mkdir -p -- "$forkTarget" || exit
        if [[ -e $forkTarget/$sid.jsonl || -L $forkTarget/$sid.jsonl || -e $forkTarget/$sid || -L $forkTarget/$sid ]] ; then fail "Session »$sid« already exists in the branch's home" ; fi
        cp -- "$srcFile" "$forkTarget"/ || exit
        if [[ -d ${srcFile%.jsonl} && ! -L ${srcFile%.jsonl} ]] ; then cp -r -- "${srcFile%.jsonl}" "$forkTarget"/ || exit ; fi # (subagent transcripts, large tool results)
        exec {forkLock}>&- # (blinders takes the lock itself)
    fi
    claudeArgs+=( --resume="$sid" --fork-session )
fi


## SSH Connections

# The profile's instructions are the same for all launches, so what is specific to this one is appended to the system prompt:
extraInstructions=( ) ; mcpConfigs=( )
if [[ ${args[ssh]:-} ]] ; then
    # The SSH MCP server (see »blinders-ssh-mcp«) runs on the host, where the credentials are, and is served on a Unix socket to the sandbox, where claude reaches it with »--connect« (a stdio bridge). It only accepts the hosts listed here:
    sshServer=@{pkgs.blinders-ssh-mcp}/bin/blinders-ssh-mcp ; sshDir=/run/blinders/ssh # (where the socket and the connection sockets are in the sandbox, at »$sshDir/mcp.sock« and »$sshDir/ssh/«)
    if [[ $tmp == *[[:space:],:\'\"\\]* ]] ; then fail "The temp dir »$tmp« contains characters that can't be used here." ; fi
    sshHosts=( "${argv_ssh[@]}" ) ; for h in "${sshHosts[@]}" ; do if [[ ! $h =~ ^[A-Za-z0-9_][A-Za-z0-9_.@-]*$ ]] ; then fail "Invalid »--ssh=$h« (expected »[user@]alias«)" ; fi ; done
    sshRegex=$( IFS='|' ; echo "${sshHosts[*]//./\\.}" ) ; sshList=$( printf '%s, ' "${sshHosts[@]}" ) ; sshList=${sshList%, }
    mkdir -m 700 -- "$tmp"/ssh-tmp "$tmp"/ssh-cwd || exit
    # Makes »ssh« (and scp/rsync/git) in the sandbox use the connections (see »agent-ssh-config« in »programs.claude«, which this mirrors):
    cat >"$tmp"/ssh_config <<EOS || exit
Host *
    User -
    ControlMaster no
    ControlPath $sshDir/ssh/%r@%n
    ProxyCommand sh -c 'h=%r@%n ; [ "%r" = - ] && h=%n ; echo "No SSH connection to \$h. Ask for one with the MCP tool connect(host=\$h)." >&2 ; exit 1'
EOS
    add-mount bind "$tmp"/ssh-tmp "$sshDir" ; add-mount ro-cat "$tmp"/ssh_config '~/.ssh/config'
    mcpConfigs+=( "{\"mcpServers\":{\"blinders-ssh\":{\"type\":\"stdio\",\"command\":\"$sshServer\",\"args\":[\"--connect=$sshDir/mcp.sock\"]}}}" )
    extraInstructions+=( "SSH connections: Use the MCP tool \`connect(host)\` to get an SSH connection, but only to these hosts (the user pre-approved them at launch, so there is no further confirmation): $sshList. Pass the host exactly as listed (with \`user@\`, if listed). Any other host is refused." )
    if [[ ! ${args[dry-run]:-} ]] ; then # (one server per client connection, so a restarted MCP connection works; they end when the connection closes)
        ( cd "$tmp"/ssh-cwd && exec @{pkgs.util-linux}/bin/setsid "$sshServer" --listen="$tmp"/ssh-tmp/mcp.sock --agent-tmp="$tmp/ssh-tmp:$sshDir" --hosts="($sshRegex)" ) </dev/null & SSH_LISTENER_PID=$!
        for (( i = 0 ; i < 50 ; i++ )) ; do [[ -S $tmp/ssh-tmp/mcp.sock ]] && break ; sleep 0.1 ; done
        [[ -S $tmp/ssh-tmp/mcp.sock ]] || fail "Failed to start the SSH server."
    fi
fi
if (( ${#extraInstructions[@]} )) ; then # (»--mcp-config« takes a list, so the next option must end it)
    claudeArgs+=( ${mcpConfigs[@]+"${mcpConfigs[@]/#/--mcp-config=}"} --append-system-prompt="$( printf '%s\n\n' "${extraInstructions[@]}" )" )
fi


## Launch

if [[ ! $stateless && ! ${args[fork-session]:-} ]] && (( ${#argv[@]} == 0 )) ; then # continue the branch's previous session, if any
    launch='for f in ~/.claude/projects/*/*.jsonl ; do if [ -e "$f" ] ; then exec "$0" --continue "$@" ; fi ; done ; exec "$0" "$@"'
else
    launch='exec "$0" "$@"'
fi
cmd=( "${blinders[@]}" --run ${mid[@]+"${mid[@]}"} ${blindersFwd[@]+"${blindersFwd[@]}"} -- /bin/sh -c "$setup$launch" "$claudeBin" "${claudeArgs[@]}" "${argv[@]}" )
if [[ ${args[dry-run]:-} ]] ; then
    printf '%q ' "${cmd[@]}" ; echo
else
    "${cmd[@]}"
fi
drop-actions $?
