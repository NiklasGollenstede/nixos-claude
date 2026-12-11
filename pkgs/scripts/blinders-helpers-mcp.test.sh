
# Tests »blinders-helpers-mcp« (run unsandboxed in a work dir, which acts as the workspace; the agent's TMPDIR is a dir in »$TMPDIR«). See blinders' »test-lib.sh« for usage.
pkg=@{package}
runnable "$pkg" "$T"/mcp || exit

W=$T/ws ; new-repo "$W" || exit ; mkdir -p "$W"/.blinders "$W"/sub ; mkdir -p "$T"/outside
A=$T/tmp/blinders-$UID/tmp-CLAUDE_SID=t1 ; inner=/tmp/blinders-$UID/tmp-CLAUDE_SID=t1 # (the agent's TMPDIR as the server sees it, and as the agent's shells see it)
deny=( --deny-edit='//**/.git/**' --deny-edit='//**/.git' --deny-edit='//**/.claude/**' --deny-edit='//**/.vscode/**' --deny-edit='//**/.envrc' --deny-read='//**/.env' --deny-read='//**/.env.*' )
function copy { mcp-tool Copy "$( jq -nc --arg s "$1" --arg d "$2" --arg o "${3:-false}" '{ source: $s, destination: $d, overwrite: ($o == "true") }' )" ; } # 1: source, 2: destination, 3?: overwrite
function move { mcp-tool Move "$( jq -nc --arg s "$1" --arg d "$2" --arg o "${3:-false}" '{ source: $s, destination: $d, overwrite: ($o == "true") }' )" ; }
function del { mcp-tool Delete "$( jq -nc --arg p "$1" '{ path: $p }' )" ; }
function fadd { mcp-tool FlakeAdd "$( jq -nc --arg p "$1" '{ path: $p }' )" ; }
function mode { stat -c %a -- "$1" ; }
tab=$'\t' nl=$'\n'

## Without anything special
cd "$W" && CLAUDE_SID=t1 mcp-start "$T"/mcp --shared-tmp=CLAUDE_SID "${deny[@]}"
out=$( mcp-call initialize )
check "lists the 4 tools" '[[ $( mcp-call tools/list | jq -c "[.result.tools[].name]" ) == "[\"Copy\",\"Move\",\"Delete\",\"FlakeAdd\"]" ]]'
check "instructions mention FlakeAdd" '[[ $( jq -r .result.instructions <<<"$out" ) == *FlakeAdd* ]]'
check "the agent TMPDIR was created" '[[ -d $A && $( mode "$A" ) == 700 ]]'

## Copy
printf 'hello\n' >"$A"/a.txt ; chmod 755 "$A"/a.txt
out=$( copy "$inner/a.txt" new/dir/a.txt ) # (agent-side TMPDIR path, relative destination, missing parent dirs)
check "Copy: TMPDIR (agent path) -> workspace" '[[ $out == "OK: Copied "* && $( <"$W"/new/dir/a.txt ) == hello ]]'
check "Copy: mode 644 even if the source is executable" '[[ $( mode "$W"/new/dir/a.txt ) == 644 && $( mode "$A"/a.txt ) == 755 ]]'
check "Copy: existing destination refused" '[[ $( copy "$A"/a.txt "$W"/new/dir/a.txt ) == "ERROR: "*"exists"*"overwrite"* ]]'
printf 'v2' >"$A"/a.txt ; check "Copy: overwrite" '[[ $( copy "$A"/a.txt "$W"/new/dir/a.txt true ) == OK:* && $( <"$W"/new/dir/a.txt ) == v2 && $( mode "$W"/new/dir/a.txt ) == 644 ]]'
check "Copy: no temp files left behind" 'none-exist "$W"/new/dir/.blinders-helpers.*'
head -c 100000 /dev/urandom >"$A"/bin ; : >"$A"/empty ; printf 'x' >"$A"/'-dash name'
printf 'multi\n' >"$A"/$'nl\nname'
check "Copy: binary file is byte-exact" '[[ $( copy "$A"/bin "$W"/bin ) == OK:* ]] && cmp -s "$A"/bin "$W"/bin'
check "Copy: empty file" '[[ $( copy "$A"/empty "$W"/empty ) == OK:* && ! -s $W/empty && -f $W/empty ]]'
check "Copy: leading dash and newline in names" '[[ $( copy "$A/-dash name" "$W/-dash name" ) == OK:* && $( copy "$A/nl${nl}name" "$W/nl${nl}name" ) == OK:* && -f "$W/-dash name" && -f "$W/nl${nl}name" ]]'
check "Copy: workspace -> TMPDIR, and from /nix/store" '[[ $( copy "$W"/README "$A"/README ) == OK:* && -f $A/README && $( copy /nix/store/.links "$A"/x ) == ERROR:* ]]'
check "Copy: a source that does not exist" '[[ $( copy "$A"/nope "$W"/x ) == "ERROR: "*"does not exist"* ]]'

# policy
check "Copy: destinations outside the areas" '[[ $( copy "$A"/a.txt "$T"/outside/a ) == "ERROR: "*"outside"* && $( copy "$A"/a.txt ../outside/a ) == "ERROR: "*"outside"* && $( copy "$A"/a.txt "$W"/../outside/a ) == "ERROR: "*"outside"* ]] && none-exist "$T"/outside/a'
check "Copy: sources outside the areas" '[[ $( copy /etc/passwd "$W"/pw ) == "ERROR: "*"outside"* && $( copy "$T"/outside "$W"/pw ) == "ERROR: "*"outside"* ]] && none-exist "$W"/pw'
for d in .git/x .git .claude/x sub/.claude/settings.json .vscode/s.json sub/.vscode/x .envrc ; do check "Copy: protected destination $d refused" '[[ $( copy "$A"/a.txt "$W/$d" ) == "ERROR: "*"protected"* ]] && none-exist "$W/$d.new"'; done
echo secret >"$W"/.env ; echo secret >"$W"/.env.local
for s in .env .env.local ; do check "Copy: protected source $s refused" '[[ $( copy "$W/$s" "$A"/leak ) == "ERROR: "*"protected"* ]] && none-exist "$A"/leak'; done
check "Copy: a --deny-read path (.env.*) can't be a destination either" '[[ $( copy "$A"/a.txt "$W"/.env.copy ) == "ERROR: "*"not allowed"* && $( copy "$A"/a.txt "$W"/env.copy ) == OK:* ]]'

# symlinks
echo outside-secret >"$T"/outside/secret
ln -s "$T"/outside/secret "$A"/link-out ; ln -s "$W"/.env "$A"/link-env ; mkdir -p "$W"/.claude ; echo orig >"$W"/.claude/settings.json
ln -s "$W"/.claude/settings.json "$A"/link-settings ; ln -s "$W"/.claude "$A"/link-claudedir
check "Copy: symlink source to outside is refused" '[[ $( copy "$A"/link-out "$W"/x ) == "ERROR: "*"outside"* ]] && none-exist "$W"/x'
check "Copy: symlink source to a protected file is refused" '[[ $( copy "$A"/link-env "$A"/x ) == "ERROR: "*"protected"* ]]'
check "Copy: symlink destination is replaced, never followed (overwrite)" '[[ $( copy "$A"/a.txt "$A"/link-settings true ) == OK:* && $( <"$W"/.claude/settings.json ) == orig && ! -L $A/link-settings && $( <"$A"/link-settings ) == v2 ]]'
rm -f "$A"/link-settings ; ln -s "$W"/.claude/settings.json "$A"/link-settings
check "Copy: symlink destination is not followed (no overwrite)" '[[ $( copy "$A"/a.txt "$A"/link-settings ) == "ERROR: "*"exists"* && $( <"$W"/.claude/settings.json ) == orig ]]'
check "Copy: destination below a symlinked dir into a protected dir is refused" '[[ $( copy "$A"/a.txt "$A"/link-claudedir/new ) == "ERROR: "*"protected"* ]] && none-exist "$W"/.claude/new'

## Directories
mkdir -p "$A"/d/sub ; echo 1 >"$A"/d/f1 ; echo 2 >"$A"/d/sub/f2 ; chmod 755 "$A"/d/f1 ; : >"$A"/d/sub/.hidden
out=$( copy "$A"/d "$W"/dcopy )
check "Copy: directory (new destination)" '[[ $out == OK:* && $( <"$W"/dcopy/sub/f2 ) == 2 && -f $W/dcopy/sub/.hidden ]] && diff -r "$A"/d "$W"/dcopy >/dev/null'
check "Copy: directory modes are 644 / 755" '[[ $( mode "$W"/dcopy/f1 ) == 644 && $( mode "$W"/dcopy ) == 755 && $( mode "$W"/dcopy/sub ) == 755 ]]'
check "Copy: directory to an existing path refused" '[[ $( copy "$A"/d "$W"/dcopy ) == "ERROR: "*"exists"* && $( copy "$A"/d "$W"/dcopy true ) == "ERROR: "*"exists"* ]]'
check "Copy: no staging dirs left" 'none-exist "$W"/.blinders-helpers.*'
mkdir -p "$A"/d2 ; echo x >"$A"/d2/f ; ln -s /etc/passwd "$A"/d2/l
check "Copy: directory with a symlink is refused (all or nothing)" '[[ $( copy "$A"/d2 "$W"/d2copy ) == "ERROR: "*"symlink"* || $( copy "$A"/d2 "$W"/d2copy ) == "ERROR: "*"not a regular file or directory"* ]] && none-exist "$W"/d2copy "$W"/.blinders-helpers.*'
mkdir -p "$A"/d3/.git ; echo x >"$A"/d3/.git/config ; echo y >"$A"/d3/f
check "Copy: directory containing a protected path is refused" '[[ $( copy "$A"/d3 "$W"/d3copy ) == "ERROR: "*"protected"* ]] && none-exist "$W"/d3copy'
mkdir -p "$A"/d4 ; echo z >"$A"/d4/.env
check "Copy: directory containing a protected (read) file is refused" '[[ $( copy "$A"/d4 "$W"/d4copy ) == "ERROR: "*"protected"* ]] && none-exist "$W"/d4copy'
check "Copy: directory into itself refused" '[[ $( copy "$A"/d "$A"/d/inner ) == "ERROR: "*"inside"* ]]'

## Move
echo m >"$A"/m1 ; chmod 755 "$A"/m1
check "Move: file from TMPDIR to the workspace" '[[ $( move "$A"/m1 moved.txt ) == OK:* && $( <"$W"/moved.txt ) == m && ! -e $A/m1 && $( mode "$W"/moved.txt ) == 644 ]]'
check "Move: file within the workspace" '[[ $( move moved.txt sub/moved2.txt ) == OK:* && -f $W/sub/moved2.txt && ! -e $W/moved.txt ]]'
check "Move: file from the workspace to TMPDIR" '[[ $( move sub/moved2.txt "$inner"/back.txt ) == OK:* && -f $A/back.txt && ! -e $W/sub/moved2.txt ]]'
echo keep >"$W"/keep ; check "Move: destination exists: refused, source stays" '[[ $( move "$A"/back.txt keep ) == "ERROR: "*"exists"* && -f $A/back.txt && $( <"$W"/keep ) == keep ]]'
check "Move: overwrite" '[[ $( move "$A"/back.txt keep true ) == OK:* && $( <"$W"/keep ) == m && ! -e $A/back.txt ]]'
check "Move: same source and destination refused" '[[ $( move keep ./keep ) == "ERROR: "*"same"* && -f $W/keep ]]'
check "Move: a symlink source is refused" 'ln -s "$W"/keep "$A"/lk && [[ $( move "$A"/lk "$W"/x ) == "ERROR: "*"symlink"* && -L $A/lk ]] && none-exist "$W"/x'
check "Move: protected source (it would be removed) is refused" '[[ $( move .claude/settings.json "$A"/s ) == "ERROR: "*"protected"* && -f $W/.claude/settings.json ]] && none-exist "$A"/s'
check "Move: protected destination refused, source stays" 'echo q >"$A"/q && [[ $( move "$A"/q .git/q ) == "ERROR: "*"protected"* && -f $A/q ]]'
check "Move: .env source refused (read protection), stays" '[[ $( move .env "$A"/e ) == "ERROR: "*"protected"* && -f $W/.env ]]'
check "Move: outside source refused" '[[ $( move "$T"/outside/secret "$W"/s ) == "ERROR: "*"outside"* && -f $T/outside/secret ]]'
check "Move: directory (new destination)" '[[ $( move "$A"/d mdir ) == OK:* && ! -e $A/d && $( <"$W"/mdir/sub/f2 ) == 2 && $( mode "$W"/mdir/f1 ) == 644 ]]'
check "Move: directory to an existing path refused" 'mkdir -p "$A"/e1 && echo 1 >"$A"/e1/f && [[ $( move "$A"/e1 mdir ) == "ERROR: "*"exists"* && -f $A/e1/f ]]'
check "Move: directory into itself refused" '[[ $( move mdir mdir/in ) == "ERROR: "*"inside"* && -d $W/mdir ]]'
check "Move: directory with a symlink refused, nothing removed" '[[ $( move "$A"/d2 "$W"/d2m ) == "ERROR: "* && -f $A/d2/f ]] && none-exist "$W"/d2m'
check "Move: directory out of the workspace" '[[ $( move mdir "$A"/mdir-back ) == OK:* && ! -e $W/mdir && -f $A/mdir-back/sub/f2 ]]'

## Delete
echo del >"$W"/del.txt ; echo del >"$A"/del.txt
check "Delete: file in the workspace and in TMPDIR (agent path)" '[[ $( del del.txt ) == OK:* && $( del "$inner"/del.txt ) == OK:* ]] && none-exist "$W"/del.txt "$A"/del.txt'
check "Delete: missing file" '[[ $( del nothing ) == "ERROR: "*"does not exist"* ]]'
check "Delete: a directory is refused" 'mkdir -p "$W"/dd && [[ $( del dd ) == "ERROR: "*"not a regular file"* && -d $W/dd ]]'
check "Delete: a symlink is refused (and its target kept)" '[[ $( del "$A"/link-out ) == "ERROR: "*"symlink"* && -L $A/link-out && -f $T/outside/secret ]]'
check "Delete: protected and outside paths are refused" '[[ $( del .claude/settings.json ) == "ERROR: "*"protected"* && $( del .git/HEAD ) == "ERROR: "*"protected"* && $( del "$T"/outside/secret ) == "ERROR: "*"outside"* && $( del ../outside/secret ) == "ERROR: "*"outside"* ]] && [[ -f $W/.claude/settings.json && -f $W/.git/HEAD && -f $T/outside/secret ]]'
check "Delete: below a symlinked dir into a protected dir is refused" '[[ $( del "$A"/link-claudedir/settings.json ) == "ERROR: "*"protected"* && -f $W/.claude/settings.json ]]'
check "Delete: tracked files are fine (no git filter)" '[[ $( del README ) == OK:* ]] && none-exist "$W"/README ; git -C "$W" checkout -q README'

## Arguments
check "NUL in an argument is rejected" '[[ $( mcp-tool Delete "{\"path\":\"a\\u0000b\"}" ) == "ERROR: "*NUL* ]]'
check "empty and weird paths" '[[ $( del "" ) == ERROR:* && $( del / ) == ERROR:* && $( del . ) == ERROR:* && $( del "$W"/.. ) == ERROR:* && $( copy "$A"/a.txt "~/x" ) == ERROR:* ]]'
check "unknown tool" '[[ $( mcp-tool Nope ) == "ERROR: Unknown tool"* ]]'

## FlakeAdd
echo new >"$W"/newfile ; chmod 755 "$W"/newfile
out=$( fadd newfile )
check "FlakeAdd: adds an empty, non-executable intent-to-add entry" '[[ $out == "OK: Added"* && $( git -C "$W" ls-files -s newfile ) == "100644 e69de29bb2d1d6434b8b29ae775ad8c2e48c5391 0${tab}newfile" ]]'
check "FlakeAdd: Nix sees it (shows as intent-to-add in git status)" '[[ $( git -C "$W" status --porcelain newfile ) == " A newfile" ]]'
check "FlakeAdd: already tracked" '[[ $( fadd newfile ) == "OK: "*"already tracked"* && $( fadd README ) == "OK: "*"already tracked"* ]]'
check "FlakeAdd: nothing was committed" '[[ $( git -C "$W" rev-list --count HEAD ) == 1 ]]'
echo n >"$W"/sub/in-sub ; new-repo "$W"/nested ; echo n >"$W"/nested/f
check "FlakeAdd: nearest repository (nested)" '[[ $( fadd nested/f ) == *"index of »$W/nested«"* && $( git -C "$W"/nested ls-files -s f ) == 100644* && $( fadd sub/in-sub ) == *"index of »$W«"* ]]'
check "FlakeAdd: refuses directories, symlinks, missing files, outside, TMPDIR, protected" '[[ $( fadd sub ) == "ERROR: "*"not a regular file"* && $( fadd "$A"/link-out ) == ERROR:* && $( fadd nope ) == ERROR:* && $( fadd "$T"/outside/secret ) == "ERROR: "*"outside"* && $( fadd "$A"/a.txt ) == "ERROR: "*"outside the workspace"* && $( fadd .claude/settings.json ) == "ERROR: "*"protected"* && $( fadd .git/HEAD ) == "ERROR: "*"protected"* ]]'
# hostile config in a repo (as if the agent had managed to create one)
new-repo "$W"/evil ; git -C "$W"/evil config core.fsmonitor "touch $T/pwned-fsmonitor" ; git -C "$W"/evil config core.hooksPath "$T"/outside/hooks
mkdir -p "$T"/outside/hooks ; printf '#!/bin/sh\ntouch %s\n' "$T/pwned-hook" >"$T"/outside/hooks/pre-commit ; chmod +x "$T"/outside/hooks/pre-commit ; echo e >"$W"/evil/f
check "FlakeAdd: does not run fsmonitor or hooks from the repo config" '[[ $( fadd evil/f ) == OK:* ]] && none-exist "$T"/pwned-fsmonitor "$T"/pwned-hook'
check "FlakeAdd: a symlinked .git is refused" 'mkdir -p "$W"/lg && ln -s "$W"/.git "$W"/lg/.git && echo e >"$W"/lg/f && [[ $( fadd lg/f ) == "ERROR: "*"symlink"* ]]'
mcp-stop

## --repo-of (for the approval hook)
cd "$W" && out=$( "$T"/mcp --repo-of=nested/f "${deny[@]}" ) ; check "--repo-of: repo and birth time of its .git" '[[ $out == *"$W/nested" && ${out%%/*} == $( stat -c %W "$W"/nested/.git ) && ${out%%/*} -gt 0 && /${out#*/} == "$W/nested" ]]'
check "--repo-of: errors" '! "$T"/mcp --repo-of=nope "${deny[@]}" 2>/dev/null && ! "$T"/mcp --repo-of=.git/HEAD "${deny[@]}" 2>/dev/null'

## Without a git repo, no .blinders (workspace = working dir), size limit, invalid arguments
mkdir -p "$T"/plain && cd "$T"/plain && echo f >f && CLAUDE_SID=t2 mcp-start "$T"/mcp --shared-tmp=CLAUDE_SID --max-size-mib=1
check "plain dir as workspace: FlakeAdd outside a repo is refused" '[[ $( fadd f ) == "ERROR: "*"not in a git repository"* ]]'
head -c 2097152 /dev/zero >"$T"/tmp/blinders-$UID/tmp-CLAUDE_SID=t2/big
check "size limit (1 MiB): too large refused, nothing written" '[[ $( copy "$T"/tmp/blinders-$UID/tmp-CLAUDE_SID=t2/big big ) == "ERROR: "*"larger"* ]] && none-exist "$T"/plain/big "$T"/plain/.blinders-helpers.*'
mkdir -p "$T"/tmp/blinders-$UID/tmp-CLAUDE_SID=t2/bigd ; cp "$T"/tmp/blinders-$UID/tmp-CLAUDE_SID=t2/big "$T"/tmp/blinders-$UID/tmp-CLAUDE_SID=t2/bigd/
check "size limit: too large directory refused" '[[ $( copy "$T"/tmp/blinders-$UID/tmp-CLAUDE_SID=t2/bigd bigd ) == "ERROR: "*"larger"* ]] && none-exist "$T"/plain/bigd'
mcp-stop
check "invalid --deny-edit rule" '! "$T"/mcp --deny-edit=/abs/path </dev/null 2>/dev/null && ! "$T"/mcp --deny-read="//**/a/b" </dev/null 2>/dev/null'
check "invalid --max-size-mib" '! "$T"/mcp --max-size-mib=x </dev/null 2>/dev/null'
mkdir -p "$T"/outer/.blinders "$T"/outer/inner/.blinders ; cd "$T"/outer/inner && mcp-start "$T"/mcp
check "nested .blinders/: unavailable" '[[ $( mcp-call initialize | jq -r .result.instructions ) == *"nested inside"* && $( mcp-call tools/list | jq -c .result.tools ) == "[]" ]]'
mcp-stop
## --in-sandbox: the shared TMPDIR is $TMPDIR (and the agent's path is the real path)
S=/tmp/blinders-$UID/tmp-k ; mkdir -p -m 700 "$S" ; printf 's\n' >"$S"/s.txt ; cd "$W" && TMPDIR=$S mcp-start "$T"/mcp --in-sandbox --shared-tmp=NOPE_UNSET
check "--in-sandbox: TMPDIR -> workspace, and back" '[[ $( copy "$S"/s.txt from-sandbox.txt ) == OK:* && $( <"$W"/from-sandbox.txt ) == s && $( move from-sandbox.txt "$S"/back.txt ) == OK:* && -f $S/back.txt ]]'
check "--in-sandbox: other dirs are refused" '[[ $( copy "$A"/a.txt x ) == "ERROR: "*"outside"* ]]'
mcp-stop
if [[ -s $T/mcp.stderr ]] ; then echo "--- mcp stderr:" ; cat "$T"/mcp.stderr ; fi

finish
