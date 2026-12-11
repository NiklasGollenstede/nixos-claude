set -u -o pipefail # bash
binaryName=@{args.binaryName:-blinders-helpers-mcp}
description='
    MCP server (stdio) with file helpers for agents whose shells can not write to the workspace: »Copy«, »Move«, »Delete«, and »FlakeAdd«.
    Since MCP tools bypass the permission rules of the MCP client, this server enforces them itself: all paths are resolved before they are checked (in case the agent can create symlinks), and only the workspace (the closest dir with ».blinders/«, or the working dir), the agent'"'"'s shared TMPDIR (see »--shared-tmp«), and (for reading) »/nix/store« are accessible, minus the paths matching the »--deny-edit« (for writing) and »--deny-read« (for reading) rules.
    New files get mode 0644 (no exec bit, ever). Directories can be copied and moved if the destination does not exist yet.
    »FlakeAdd« runs »git« on a repository of the workspace; the caller (see »programs.claude.blinders.helpers«) must make sure that the user approved that repository.
    (This server is meant to be launched in a blinders sandbox that has the workspace writable, see »--in-sandbox« and »programs.claude.blinders.helpers«, but it also works unsandboxed.)
'
argvDesc=""
declare -g -A allowedArgs=(
    [--shared-tmp=KEYS]="The »--shared-tmp« argument (variable names) that the agent's sandboxes use, to find their »TMPDIR«. Defaults to »PWD«."
    [--in-sandbox]="The server runs in a blinders sandbox with the agent's shared TMPDIR (as »\$TMPDIR«), instead of on the host; »--shared-tmp« is ignored."
    [--deny-edit=spec ...]="Rule specifier (»//**/NAME«, »//**/NAME/**«, or »//**/NAME*«, with NAME in »[A-Za-z0-9_.-]+«) for paths that may not be written to (or removed): no path component below the workspace/TMPDIR may match NAME."
    [--deny-read=spec ...]="Same as »--deny-edit«, for paths that may not be read (copied or moved). These may not be written to either."
    [--max-size-mib=n]="Maximum size of a copied file or directory tree. Defaults to 256."
    [--repo-of=path]="Instead of serving: print the git repository (and the birth time of its ».git«) that »FlakeAdd« would use for »path«, as »<btime><repo>« (the repo is an absolute path, so the first »/« separates them), and exit (for the approval hook)."
)
dupOptsAre=lists shortArgsAre=flags generic-arg-parse "$@" || exit
shortArgsAre=flags generic-arg-help "$binaryName" "$argvDesc" "$description" "" || exit
shortArgsAre=flags generic-arg-verify || exit

export PATH=@{pkgs.coreutils}/bin:@{pkgs.findutils}/bin:@{pkgs.diffutils}/bin
jq=@{pkgs.jq!getExe} ; git=@{pkgs.git!getExe}
maxMiB=${args[max-size-mib]:-256} ; if [[ ! $maxMiB =~ ^[0-9]+$ ]] ; then echo "$binaryName: invalid --max-size-mib" >&2 ; exit 1 ; fi ; maxBytes=$(( maxMiB * 1048576 ))
specPattern='^//\*\*/[A-Za-z0-9_.-]+(\*|/\*\*)?$'
denyEdit=( ) denyRead=( ) ; for kind in edit read ; do
    declare -n specs=argv_deny_${kind} globs=deny${kind^} ; if [[ ${args[deny-$kind]:-} ]] ; then for spec in "${specs[@]}" ; do
        if [[ ! $spec =~ $specPattern ]] ; then echo "$binaryName: unsupported --deny-$kind rule »$spec«" >&2 ; exit 1 ; fi
        glob=${spec#//\*\*/} ; globs+=( "${glob%/\*\*}" )
    done ; fi ; unset -n specs globs
done
denyEdit+=( "${denyRead[@]}" ) # what may not be read, may not be written either


## Workspace and agent TMPDIR

root=$PWD unavailable= ; if found=$( find-blinders-dir "$PWD" ) ; then
    root=$found ; why=$( disallow-nested-blinders-dir "$found" ) || unavailable=$why # (a sandbox may have created a nested ».blinders/«)
fi
if ! root=$( realpath -e -- "$root" ) ; then unavailable="The workspace »$root« does not exist." ; fi
readAreas=( "$root" /nix/store ) writeAreas=( "$root" ) agentTmp= agentTmpInner= tmpNote=
if [[ ${args[repo-of]:-} ]] ; then :
elif [[ ${args[in-sandbox]:-} ]] ; then # (the sandbox's environment is cleared, so the key can't be derived again, but blinders sets »TMPDIR« to the shared dir)
    if [[ ${TMPDIR:-} == /tmp/blinders-*/tmp-* ]] && agentTmp=$( realpath -e -- "$TMPDIR" ) ; then
        agentTmpInner=$agentTmp ; readAreas+=( "$agentTmp" ) ; writeAreas+=( "$agentTmp" )
    else agentTmp= ; fi
else
    key=$( shared-tmp-key "${args[shared-tmp]:-PWD}" ) ; case $? in
        0) if base=$( user-tmp-base 2>&1 ) ; then
            agentTmp=$base/tmp-$key ; agentTmpInner=/tmp/blinders-$UID/tmp-$key # (as »blinders --shared-tmp« creates and mounts it)
            mkdir -p -m 700 -- "$agentTmp" || agentTmp=
            if [[ $agentTmp ]] ; then agentTmp=$( realpath -e -- "$agentTmp" ) && readAreas+=( "$agentTmp" ) && writeAreas+=( "$agentTmp" ) ; fi
        fi ;;
        1) ;; # (no TMPDIR to share)
        *) exit 1 ;;
    esac
fi


## Tool Descriptions

mcpName=blinders-helpers
IFS= read -r -d '' mcpInstructions <<'EOF' || true
File helpers for your sandboxed shells, which can't write to the workspace (use `Edit`/`Write` for changes, and these to put generated files in place, or to remove or move them).
- `Copy(source, destination)` and `Move(source, destination)` (files, or directories if the destination does not exist yet): the paths may be in the workspace or in your `$TMPDIR` (the source also in `/nix/store`). Byte-exact; created files are never executable. An existing destination file is only replaced with `overwrite: true`. Relative paths are relative to the workspace root.
- `Delete(path)`: removes a file (not a directory) in the workspace or your `$TMPDIR`.
- `FlakeAdd(path)`: makes an existing new file visible to Nix by adding it to its git repository's index as an empty (intent-to-add, non-executable) entry. Use this instead of `git add`/`git add -N` in a shell: `.git` is an overlay there, so writes to it are discarded. The user is asked to approve each repository once.
- The same protected paths as for `Edit` (e.g. `.git/`, `.claude/`, `.vscode/`, `.blinders/`) and `Read` (e.g. `.env`) are refused. Directories are copied as a whole or not at all, and may not contain symlinks.
EOF

mcpTools=$( $jq -nc -f /dev/stdin <<'EOF'
    def path(d): { type: "string", description: d };
    def overwrite: { type: "boolean", description: "Replace the destination if it is an existing file (default: fail)." };
    { tools: [
        { name: "Copy", description: "Copy a file (or a directory, if the destination does not exist) to a place only this tool can write to (e.g. the read-only workspace of your shell). The new files are not executable.",
          inputSchema: { type: "object", required: [ "source", "destination" ], properties: { source: path("File or directory to read (workspace, $TMPDIR, or /nix/store)."), destination: path("New path (workspace or $TMPDIR). Missing parent directories are created."), overwrite: overwrite } } },
        { name: "Move", description: "Move a file (or a directory, if the destination does not exist): copy, verify, then remove the source. For workspace files, which your shell can't move.",
          inputSchema: { type: "object", required: [ "source", "destination" ], properties: { source: path("File or directory to move (workspace or $TMPDIR)."), destination: path("New path (workspace or $TMPDIR). Missing parent directories are created."), overwrite: overwrite } } },
        { name: "Delete", description: "Delete a file in the workspace or your $TMPDIR (which your shell can't do in the workspace).",
          inputSchema: { type: "object", required: [ "path" ], properties: { path: path("File to delete (not a directory).") } } },
        { name: "FlakeAdd", description: "Make an existing new file visible to Nix (flakes only see files known to git) by adding it to the git index of its repository as an empty, non-executable intent-to-add entry. The user is asked to approve each repository once.",
          inputSchema: { type: "object", required: [ "path" ], properties: { path: path("File inside a git repository of the workspace.") } } }
    ] }
EOF
) || exit
if [[ $unavailable ]] ; then mcpTools='{"tools":[]}' ; mcpInstructions=$unavailable ; fi


## Path handling

function jarg { # 1: name ; sets »v« to the exact string argument (or empty)
    v=$( $jq -j --arg k "$1" '(.[$k] // "") | if type == "string" then . else tostring end, "x"' <<<"$targs" ) ; v=${v%x} # (»x« preserves trailing newlines)
}
function lexical { # 1: path as given by the agent ; sets »abs« (absolute, with the agent's TMPDIR path mapped to the host's, trailing slashes removed)
    abs=$1 ; if [[ ! $abs || $abs == '~'* ]] ; then echo "Invalid path »$1«." ; return 1 ; fi
    if [[ $abs != /* ]] ; then abs=$root/$abs ; fi
    if [[ $agentTmp && ( $abs == "$agentTmpInner" || $abs == "$agentTmpInner"/* ) ]] ; then abs=$agentTmp${abs#"$agentTmpInner"} ; fi
    while [[ $abs == */ && $abs != / ]] ; do abs=${abs%/} ; done
}
function in-areas { # 1: resolved absolute path, 2...: areas ; sets »rel« (path below the area), or returns 1
    local p=$1 a ; shift ; for a in "$@" ; do
        if [[ $p == "$a" ]] ; then rel= ; return 0 ; elif [[ $p == "$a"/* ]] ; then rel=${p#"$a"/} ; return 0 ; fi
    done ; return 1
}
function denied { # 1: path below an area, 2...: globs ; whether any component matches one
    local rel=$1 c g ; shift ; while [[ $rel ]] ; do
        c=${rel%%/*} ; for g in "$@" ; do if [[ $c == $g ]] ; then return 0 ; fi ; done
        if [[ $rel == */* ]] ; then rel=${rel#*/} ; else rel= ; fi
    done ; return 1
}
function check-read { # 1: resolved path ; fails (printing why) if reading it is not allowed
    if ! in-areas "$1" "${readAreas[@]}" ; then echo "»$1« is outside the workspace and the TMPDIR, which this tool can not access (use Read/Write, which ask the user)." ; return 1 ; fi
    if denied "$rel" "${denyRead[@]}" ; then echo "Reading »$1« is not allowed (protected path)." ; return 1 ; fi
}
function check-write { # 1: resolved path ; same for writing
    if ! in-areas "$1" "${writeAreas[@]}" ; then echo "»$1« is outside the workspace and the TMPDIR, which this tool can not write to (use Write, which asks the user)." ; return 1 ; fi
    if denied "$rel" "${denyEdit[@]}" ; then echo "Writing »$1« is not allowed (protected path)." ; return 1 ; fi
}

# Opens (and thereby pins) the real parent dir of the agent's path »$1«, so that the final component is accessed relative to it, immune to symlinks swapped in later. Sets »pfd« (FD number), »pdir« (its real path), »name«, and »ent« (»/proc/self/fd/<pfd>/<name>«).
# »2«: »create« creates missing parent dirs (after checking the path). Fails (printing why) if the path is not writable, unless »3« is »read«, in which case it is only checked for reading.
function pin-parent { # 1: path, 2?: create, 3?: read
    local parent want
    lexical "$1" || return 1 ; name=${abs##*/} ; parent=${abs%/*} ; parent=${parent:-/}
    if [[ ! $name || $name == . || $name == .. ]] ; then echo "Invalid path »$1«." ; return 1 ; fi
    want=$( realpath -m -- "$parent" ) || { echo "Failed to resolve »$parent«." ; return 1 ; }
    if [[ ${3:-} == read ]] ; then check-read "$want/$name" || return 1 ; else check-write "$want/$name" || return 1 ; fi
    if [[ ${2:-} == create && ! -d $want ]] ; then mkdir -p -- "$want" || { echo "Failed to create »$want«." ; return 1 ; } ; fi
    [[ -d $want ]] || { echo "The directory »$want« does not exist." ; return 1 ; }
    exec {pfd}<"$want" || { echo "Failed to open »$want«." ; return 1 ; }
    pdir=$( realpath -e -- /proc/self/fd/$pfd ) ; if [[ $pdir != "$want" ]] ; then echo "»$want« changed while it was checked." ; return 1 ; fi
    ent=/proc/self/fd/$pfd/$name
}
# Opens the source »$1« (a file or directory, symlinks resolved) as »sfd«, and sets »sreal« (its real path) and »stype« (»f« or »d«). With »2« = »nolink«, the path itself must not be a symlink.
function open-source { # 1: path, 2?: nolink
    lexical "$1" || return 1
    if [[ ${2:-} == nolink && -L $abs ]] ; then echo "»$1« is a symlink (only regular files and directories are supported)." ; return 1 ; fi
    sreal=$( realpath -e -- "$abs" 2>/dev/null ) || { echo "»$1« does not exist." ; return 1 ; }
    check-read "$sreal" || return 1
    if [[ -d $sreal ]] ; then stype=d ; elif [[ -f $sreal ]] ; then stype=f ; else echo "»$1« is not a regular file or directory." ; return 1 ; fi
    exec {sfd}<"$sreal" || { echo "Failed to open »$sreal«." ; return 1 ; }
    [[ $( realpath -e -- /proc/self/fd/$sfd ) == "$sreal" ]] || { echo "»$sreal« changed while it was checked." ; return 1 ; }
}
function inode { stat -c %d:%i -- "$1" ; } # 1: path (symlinks are not followed)

function tree-ok { # 1: directory ; fails (printing why) unless it only contains regular files and directories, not matching any deny rule, and not too large
    local p size
    p=$( find -H "$1" -mindepth 1 ! -type f ! -type d -print -quit ) ; if [[ $p ]] ; then echo "»${p#"$1"/}« in the directory is not a regular file or directory." ; return 1 ; fi
    while IFS= read -r -d '' p ; do if denied "$p" "${denyEdit[@]}" ; then echo "»$p« in the directory is a protected path." ; return 1 ; fi ; done < <( find -H "$1" -mindepth 1 -printf '%P\0' ) # (»-H«/»-D«: »$1« may be a »/proc/self/fd/N« symlink)
    size=$( du -sbD -- "$1" | cut -f1 ) ; if (( size > maxBytes )) ; then echo "The directory is larger than the limit of $maxMiB MiB." ; return 1 ; fi
}
function rand { mktemp -u XXXXXXXXXXXXXXXX ; } # (only the random name, from the kernel's CSPRNG; nothing is created)


## Copy, Move, Delete

# Copies the opened source (»sfd«, »stype«) to »$ent« (in »pfd«). »overwrite« is »true« to replace an existing file. Removes its temporary files on failure.
function copy-into { # 1: overwrite
    local tmp=.blinders-helpers.$( rand ) tent size
    tent=/proc/self/fd/$pfd/$tmp
    if [[ -e $ent || -L $ent ]] ; then
        if [[ $stype == d ]] ; then echo "The destination »$pdir/$name« exists (directories can only be copied to new paths)." ; return 1 ; fi
        if [[ -d $ent && ! -L $ent ]] ; then echo "The destination »$pdir/$name« is a directory." ; return 1 ; fi
        if [[ $1 != true ]] ; then echo "The destination »$pdir/$name« exists. Pass »overwrite: true« to replace it." ; return 1 ; fi
    fi
    if [[ $stype == f ]] ; then
        size=$( stat -L -c %s -- /proc/self/fd/$sfd ) ; if (( size > maxBytes )) ; then echo "The file is larger than the limit of $maxMiB MiB." ; return 1 ; fi
        ( umask 022 ; set -C ; head -c "$maxBytes" <&$sfd >"$tent" ) && cmp -s -- /proc/self/fd/$sfd "$tent" || { rm -f -- "$tent" ; echo "Failed to copy the file (or it changed meanwhile)." ; return 1 ; }
        if [[ $1 == true ]] ; then mv -T -f -- "$tent" "$ent" || { rm -f -- "$tent" ; echo "Failed to replace the destination." ; return 1 ; }
        else ln -- "$tent" "$ent" 2>/dev/null ; local code=$? ; rm -f -- "$tent" ; if (( code )) ; then echo "The destination »$pdir/$name« was created meanwhile." ; return 1 ; fi ; fi
    else
        local why ; why=$( tree-ok /proc/self/fd/$sfd ) || { echo "$why" ; return 1 ; }
        ( umask 022 ; cp -r -H -T --no-preserve=all -- /proc/self/fd/$sfd "$tent" ) \
        && why=$( tree-ok "$tent" ) && diff -rq -- /proc/self/fd/$sfd "$tent" >/dev/null || { rm -rf -- "$tent" ; echo "Failed to copy the directory (or it changed meanwhile)${why:+: $why}." ; return 1 ; }
        if [[ -e $ent || -L $ent ]] || ! mv -T -- "$tent" "$ent" ; then rm -rf -- "$tent" ; echo "The destination »$pdir/$name« was created meanwhile." ; return 1 ; fi
    fi
}

function tool-copy { local v source destination overwrite sreal stype sfd pfd pdir name ent abs rel
    jarg source ; source=$v ; jarg destination ; destination=$v ; jarg overwrite ; overwrite=$v
    open-source "$source" || return 1 ; pin-parent "$destination" create || return 1
    if [[ $stype == d && ( $pdir/$name == "$sreal" || $pdir/$name == "$sreal"/* ) ]] ; then echo "The destination is inside the source." ; return 1 ; fi
    copy-into "$overwrite" || return 1
    echo "Copied »$sreal« to »$pdir/$name«."
}

function tool-move { local v source destination overwrite sreal stype sfd pfd pdir name ent abs rel
    jarg source ; source=$v ; jarg destination ; destination=$v ; jarg overwrite ; overwrite=$v
    open-source "$source" nolink || return 1 ; check-write "$sreal" || return 1
    local dfd ddir dname dent ; pin-parent "$destination" create || return 1 ; dfd=$pfd ddir=$pdir dname=$name dent=$ent
    if [[ $sreal == "$ddir/$dname" ]] ; then echo "Source and destination are the same." ; return 1 ; fi
    if [[ $stype == d && ( $ddir/$dname == "$sreal"/* ) ]] ; then echo "The destination is inside the source." ; return 1 ; fi
    local sent ; pin-parent "$source" || return 1 ; sent=$ent # (the source's own parent, to remove exactly the entry we copy)
    [[ $( inode "$sent" ) == "$( stat -L -c %d:%i -- /proc/self/fd/$sfd )" ]] || { echo "»$source« changed while it was checked." ; return 1 ; }
    pfd=$dfd pdir=$ddir name=$dname ent=$dent ; copy-into "$overwrite" || return 1
    if [[ $stype == f ]] ; then cmp -s -- /proc/self/fd/$sfd "$ent" ; else diff -rq -- /proc/self/fd/$sfd "$ent" >/dev/null ; fi || { echo "Verification failed, the source was not removed." ; return 1 ; }
    [[ $( inode "$sent" ) == "$( stat -L -c %d:%i -- /proc/self/fd/$sfd )" ]] || { echo "The source changed after copying; it was not removed (the copy is at »$ddir/$dname«)." ; return 1 ; }
    if [[ $stype == f ]] ; then rm -f -- "$sent" ; else rm -rf -- "$sent" ; fi || { echo "Copied to »$ddir/$dname«, but failed to remove the source." ; return 1 ; }
    echo "Moved »$sreal« to »$ddir/$dname«."
}

function tool-delete { local v path pfd pdir name ent abs rel
    jarg path ; path=$v
    pin-parent "$path" || return 1
    if [[ -L $ent ]] ; then echo "»$pdir/$name« is a symlink (only regular files can be deleted)." ; return 1 ; fi
    if [[ ! -e $ent ]] ; then echo "»$pdir/$name« does not exist." ; return 1 ; fi
    if [[ ! -f $ent ]] ; then echo "»$pdir/$name« is not a regular file." ; return 1 ; fi
    rm -f -- "$ent" || { echo "Failed to delete »$pdir/$name«." ; return 1 ; }
    echo "Deleted »$pdir/$name«."
}


## FlakeAdd

# Finds the repository of »$1«: sets »real« (the file's real path), »repo« (the nearest dir at or below the workspace root with a ».git« dir or file), and »rel« (the path of the file in it).
function flake-repo { # 1: path
    lexical "$1" || return 1 ; if [[ -L $abs ]] ; then echo "»$1« is a symlink." ; return 1 ; fi
    real=$( realpath -e -- "$abs" 2>/dev/null ) || { echo "»$1« does not exist." ; return 1 ; }
    if [[ ! -f $real ]] ; then echo "»$1« is not a regular file." ; return 1 ; fi
    if ! in-areas "$real" "$root" ; then echo "»$real« is outside the workspace." ; return 1 ; fi
    if denied "$rel" "${denyEdit[@]}" ; then echo "»$real« is a protected path." ; return 1 ; fi
    repo=${real%/*} ; while [[ ! -e $repo/.git ]] ; do
        if [[ $repo == "$root" || ! $repo ]] ; then echo "»$real« is not in a git repository (inside the workspace)." ; return 1 ; fi
        repo=${repo%/*}
    done
    if [[ -L $repo/.git ]] ; then echo "».git« of »$repo« is a symlink." ; return 1 ; fi
    rel=${real#"$repo"/}
}
function tool-flake-add { local v path real repo rel
    jarg path ; path=$v ; flake-repo "$path" || return 1
    local -a gitc=( -c core.fileMode=false -c core.fsmonitor=false -c core.hooksPath=/dev/null -c core.pager=cat -c core.attributesFile=/dev/null ) # (the agent can't write ».git«, but this runs the host's »git« in a repo it influenced)
    export GIT_LITERAL_PATHSPECS=1 GIT_TERMINAL_PROMPT=0 GIT_OPTIONAL_LOCKS=0
    if $git -C "$repo" "${gitc[@]}" ls-files --error-unmatch -- "$rel" >/dev/null 2>&1 ; then echo "»$rel« is already tracked in »$repo« (index entry: $( $git -C "$repo" "${gitc[@]}" ls-files -s -- "$rel" 2>&1 ))." ; return 0 ; fi
    $git -C "$repo" "${gitc[@]}" add --intent-to-add -- "$rel" 2>&1 || return 1
    local entry ; entry=$( $git -C "$repo" "${gitc[@]}" ls-files -s -- "$rel" ) ; if [[ $entry != 100644\ * ]] ; then echo "Unexpected index entry: $entry" ; return 1 ; fi
    echo "Added »$rel« to the index of »$repo« (intent-to-add, 100644)."
}


## Server (see blinders' »mcp-lib.sh«)

if [[ ${args[repo-of]:-} ]] ; then # (for the approval hook)
    [[ ! $unavailable ]] || { echo "$unavailable" >&2 ; exit 1 ; }
    flake-repo "${args[repo-of]}" >&2 || exit 1 ; printf '%s%s\n' "$( stat -c %W -- "$repo/.git" )" "$repo" ; exit
fi

function mcp-tool { # 1: name ; (arguments JSON in »$targs«)
    if [[ $unavailable ]] ; then echo "$unavailable" ; return 1 ; fi
    if $jq -e '[.. | strings | contains("\u0000")] | any' <<<"$targs" >/dev/null ; then echo "Arguments must not contain NUL." ; return 1 ; fi
    case $1 in
        Copy) ( tool-copy ) ;; Move) ( tool-move ) ;; Delete) ( tool-delete ) ;; FlakeAdd) ( tool-flake-add ) ;; # (in subshells, which close their FDs on exit)
        *) echo "Unknown tool »$1«." ; return 1 ;;
    esac
}
mcp-serve
