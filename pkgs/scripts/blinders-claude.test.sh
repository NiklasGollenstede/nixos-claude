
# Tests »blinders-claude« (with »--dry-run«, a fake »blinders«, and, unless »--no-sandbox«, the real one), with a shimmed »claude«. See blinders' »test-lib.sh« for usage.
pkg=@{package}
shim-claude "$T"/bin
export CLAUDE_CODE_OAUTH_TOKEN=test-token
flock=$( pkg-var "$pkg" pkgs_util0linux )/bin/flock

runnable "$pkg" "$T"/bc || exit # (only used with »--dry-run«, so its real blinders never runs)
runnable "$pkg" "$T"/bc-bound "args_blindersArgs=( '--args-from-file=?rel/args' --args-from-file=/abs/args --bound )" || exit
runnable "$pkg" "$T"/bcf "pkgs_blinders=$T/fb" || exit
fb=$T/fb/bin/blinders ; fake-blinders "$fb" ; mkdir -p "$T"/mounted
# (additionally, the fake keeps copies of the files mounted to »/run/blinders/«, which »blinders-claude« deletes on exit)
cat >>"$fb" <<EOF
for a in "\$@" ; do if [[ \$a == --mount=*:!*:/run/blinders/* ]] ; then s=\${a#*:!} ; cp -- "\${s%%:*}" $T/mounted/ ; fi ; done
EOF

function ws { new-repo "$T/$1" && mkdir "$T/$1"/.blinders && W=$T/$1 && key=$( printf %s "$W" | tr -c A-Za-z0-9 - ) ; } # 1: name ; creates a workspace, sets »W« and »key«
function dry { out=$( cd "$W" && "$T"/bc --dry-run "$@" 2>"$T"/err ) ; code=$? ; err=$( <"$T"/err ) ; fargs=( ) ; eval-args "$out" ; } # 1...: args ; sets »code«, »out«, »err«, and »fargs«
function fake { rm -f "$fb".args ; ( cd "$W" && "$T"/bcf "$@" ) >"$T"/out 2>"$T"/err ; code=$? ; out=$( <"$T"/out ) err=$( <"$T"/err ) ; fargs=( ) ; [[ ! -e $fb.args ]] || read-args "$fb".args ; } # 1...: args ; like »dry«, but with the fake blinders
function script-arg { local i ; for i in "${!fargs[@]}" ; do if [[ ${fargs[i]} == -c && ${fargs[i-1]} == /bin/sh ]] ; then printf '%s\n' "${fargs[i+1]}" ; return ; fi ; done ; return 1 ; } # prints the »sh -c« script of the launch command
function fails-with { (( code != 0 )) && [[ $err == *"$1"* ]] ; } # 1: message part


## Branch mode (--dry-run)

ws ws ; dry b1
check "dry-run: exit 0" '(( code == 0 ))'
check "dry-run: --dir/--repo are the workspace" 'has-arg "--dir=$W" && has-arg "--repo=$W" && ! has-arg "--state=*"'
check "dry-run: --branch and --author" 'has-arg --branch=b1 && has-arg "--author=Claude <noreply@anthropic.com>"'
check "dry-run: claude gets --name=b/<dir>/<branch>" 'has-seq claude --name=b/ws/b1'
check "dry-run: token mounted as file" 'has-arg "--mount=ro-bind:!*/claude-token:/run/blinders/claude-token" && [[ $( script-arg ) == *"read -r CLAUDE_CODE_OAUTH_TOKEN </run/blinders/claude-token"* ]]'
check "dry-run: no claude args: continues the last session" '[[ $( script-arg ) == *"exec \"\$0\" --continue \"\$@\""* ]]'
check "dry-run: launch is »-- /bin/sh -c«" 'has-seq -- /bin/sh -c'
check "dry-run: does not store the last branch" '[[ ! -e $W/.blinders/branches/.last-branch ]]'
dry b1 -- --print hi
check "dry-run: claude args are passed (no --continue)" 'has-seq claude --name=b/ws/b1 --print hi && [[ $( script-arg ) != *--continue* ]]'

## Forwarded operations
dry -l ; check "-l forwards --branches" '(( code == 0 )) && has-arg --branches && ! has-arg "--branch=*" && ! has-arg -- --'
dry -p ; check "-p without branch forwards --pull" 'has-arg --pull'
dry -p b2 ; check "-p b2 forwards --pull=b2" 'has-arg --pull=b2'
dry -p b2:origin ; check "-p b2:origin forwards --pull=b2:origin" 'has-arg --pull=b2:origin'
dry -p b2@origin ; check "-p b2@origin forwards --pull=b2:origin" 'has-arg --pull=b2:origin'
dry -p :origin ; check "-p :origin without a last branch fails" 'fails-with "No »branch« provided"'
dry -y 'b2#abcd' --message=msg --sign=dco ; check "-y b#hash forwards --accept, --message, --sign" 'has-arg "--accept=b2#abcd" && has-arg --message=msg && has-arg --sign=dco'
dry -y b2 --no-sign ; check "--no-sign is forwarded" 'has-arg --accept=b2 && has-arg --no-sign'
dry -u b2 ; check "-u forwards --rebase=HEAD --branch" 'has-arg --rebase=HEAD && has-arg --branch=b2'
dry --rebase=main b2 ; check "--rebase=ref is forwarded" 'has-arg --rebase=main'
dry --drop=b2 ; check "--drop is forwarded" 'has-arg --drop=b2'
dry 'b2#abcd' ; check "#hash without --accept fails" 'fails-with "only allowed with »--accept«"'
dry b2:origin ; check ":remote without --pull/--accept fails" 'fails-with "only allowed with »--pull« or »--accept«"'
dry 'b/x' ; check "invalid branch name fails" 'fails-with "Invalid branch name"'
dry --drop=b2 b3 ; check "--drop with branch fails" 'fails-with "can'"'"'t be combined with »branch«"'
dry -p b2 -- --print ; check "claude args with forwarded ops fail" 'fails-with "claude arguments and »--fork-session« can'"'"'t be combined"'
dry ; check "no branch and no last one fails" 'fails-with "No »branch« provided"'

## --blinders-* forwarding, bound --args-from-file
dry --blinders-mount=a --blinders-net=none --blinders-mount=b --no-blinders-tty --blinders-nix b1
check "--blinders-* are forwarded in order, right before the command" 'has-seq --mount=a --net=none --mount=b --no-tty --nix -- /bin/sh'
out=$( cd "$W" && "$T"/bc-bound --dry-run b1 2>/dev/null ) ; eval-args "$out"
check "bound relative --args-from-file is made relative to the workspace" 'has-arg "--args-from-file=?$W/rel/args" && has-arg --args-from-file=/abs/args && has-arg --bound'

## Stateless
dry --stateless ; check "--stateless: --dir, read-only, hidden .blinders/, no branch" '(( code == 0 )) && has-arg "--dir=$W" && has-arg --read-only=. && has-arg "--hide=?./.blinders/" && ! has-arg "--branch=*" && ! has-arg "--repo=*"'
check "--stateless: session name, no --continue" 'has-seq claude --name=s/ws && [[ $( script-arg ) != *--continue* ]]'
dry --stateless -l ; check "--stateless with branch ops fails" 'fails-with "can'"'"'t be combined with »--stateless«"'
mkdir -p "$W"/subdir ; dry --stateless --repo=subdir ; check "--stateless in a sub-dir fails" 'fails-with "only works in the workspace root"'

## Sub-repo, invalid repos
new-repo "$W"/sub-a/r ; dry --repo=sub-a/r b3
check "sub-repo: --repo and --state=.blinders/repos/<key>" 'has-arg "--dir=$W" && has-arg "--repo=$W/sub-a/r" && has-arg "--state=$W/.blinders/repos/sub--a-r" && has-seq claude --name=b/r/b3'
mkdir -p "$W"/.blinders/x ; dry --repo=.blinders/x b3 ; check "repo inside .blinders/ is refused" 'fails-with "Refusing to operate on"'

## Shared agent files
ws ws2 ; mkdir -p "$W"/.claude/skills
echo '{"autoMemoryDirectory":"mem","plansDirectory":"~/plans"}' >"$W"/.claude/settings.local.json
dry b1
check "memory: untracked setting: mounted at the default target" 'has-arg "--mount=bind:!$W/mem:~/.claude/projects/$key/memory"'
check "memory: MEMORY.md bound onto itself" 'has-arg "--mount=bind:!$W/mem/MEMORY.md:~/.claude/projects/$key/memory/MEMORY.md"'
check "dry-run: memory dir not created" '[[ ! -e $W/mem ]]'
check "plans: ~/ path mounted at ~/.claude/plans" 'has-arg "--mount=bind:!$HOME/plans:~/.claude/plans"'
check "skills: ro-bind at ~/.claude/skills" 'has-arg "--mount=ro-bind:!$W/.claude/skills:~/.claude/skills"'
rm "$W"/.claude/settings.local.json ; echo '{"autoMemoryDirectory":"mem2","plansDirectory":"plans"}' >"$W"/.claude/settings.json
mkdir -p "$W"/plans "$W"/.claude/skills ; echo p >"$W"/plans/p.md ; echo s >"$W"/.claude/skills/s.md
git -C "$W" add .claude plans && git -C "$W" commit -qm settings
dry b1
check "memory: tracked setting: mounted at the configured path" 'has-arg "--mount=bind:!$W/mem2:$W/mem2"'
check "plans/skills: tracked in the repo: not mounted" '! has-arg "*:~/.claude/plans" && ! has-arg "*$W/plans*" && ! has-arg "*skills*"'
fake b1
check "non-dry: memory dir and empty MEMORY.md created" '(( code == 0 )) && [[ -d $W/mem2 && -f $W/mem2/MEMORY.md && ! -s $W/mem2/MEMORY.md ]]'
rm "$W"/mem2/MEMORY.md ; ln -s /etc/passwd "$W"/mem2/MEMORY.md ; dry b1
check "MEMORY.md symlink is refused" 'fails-with "is not a regular file"'

## Login
ws ws3 ; dry --login=bad b1 ; check "--login: invalid type fails" 'fails-with "Invalid --login"'
dry --login=token:home b1 ; check "--login=token:home fails" 'fails-with "not supported"'
dry --remote b1 ; repoCred=$XDG_STATE_HOME/blinders/repo/$key/claude/.credentials.json
check "--remote: remote control, own hostname, full:state login" 'has-seq claude --name=b/ws3/b1 --remote-control=b/ws3/b1 && has-arg --hostname=blinders-ws3 && has-arg "--mount=bind:!$repoCred:~/.claude/.credentials.json" && [[ $err == *"Not logging in for »--dry-run«"* ]]'
check "--remote: no token" '! has-arg "*claude-token*"'
mkdir -p "$XDG_STATE_HOME"/blinders/global/claude ; echo '{"t":1}' >"$XDG_STATE_HOME"/blinders/global/claude/.credentials.json ; echo '{"emailAddress":"a@b"}' >"$XDG_STATE_HOME"/blinders/global/claude/.account.json
dry --remote b1 ; check "--remote: uses an existing global login (full:blinders)" 'has-arg "--mount=bind:!$XDG_STATE_HOME/blinders/global/claude/.credentials.json:~/.claude/.credentials.json" && ! has-arg "--hostname=*"'
fake --login=full b1
check "full login: account info mounted" '(( code == 0 )) && has-arg "--mount=ro-bind:!*/claude-account.json:/run/blinders/claude-account.json" && [[ $( jq -c . "$T"/mounted/claude-account.json ) == "{\"emailAddress\":\"a@b\"}" ]]'
ln -sf /dev/null "$repoCred" 2>/dev/null || { mkdir -p "${repoCred%/*}" && ln -sf /dev/null "$repoCred" ; }
dry --login=full:state b1 ; check "full login: symlinked credentials are refused" 'fails-with "is not a regular file"'
fake b1 ; check "token: CLAUDE_CODE_OAUTH_TOKEN written to the mounted file" '[[ $( <"$T"/mounted/claude-token ) == test-token ]]'
CLAUDE_CODE_OAUTH_TOKEN= ANTHROPIC_API_KEY=api-key fake b1
check "token: ANTHROPIC_API_KEY" '[[ $( <"$T"/mounted/claude-token ) == api-key && $( script-arg ) == *"read -r ANTHROPIC_API_KEY <"* ]]'
echo cached-token >"$XDG_STATE_HOME"/blinders/global/claude/.oauth-token
CLAUDE_CODE_OAUTH_TOKEN= fake b1 ; check "token: cached one" '[[ $( <"$T"/mounted/claude-token ) == cached-token ]]'
mkdir -p "$T"/tokdir ; echo dir-token >"$T"/tokdir/.oauth-token
CLAUDE_CODE_OAUTH_TOKEN= fake --login=token:"$T"/tokdir b1 ; check "token: cached in a --login path" '[[ $( <"$T"/mounted/claude-token ) == dir-token ]]'
rm "$XDG_STATE_HOME"/blinders/global/claude/.oauth-token
CLAUDE_CODE_OAUTH_TOKEN= dry b1 ; check "token: none, dry-run: no login" '(( code == 0 )) && [[ $err == *"No Claude token found"*"Not logging in"* ]]'
check "claude shim was never run" '[[ ! -e $HOME/claude-shim.log ]]'

## Last branch (fake blinders)
ws ws4 ; fake b5
check "last branch: stored" '(( code == 0 )) && [[ $( <"$W"/.blinders/branches/.last-branch ) == b5 ]] && has-arg --branch=b5'
fake ; check "last branch: reused" 'has-arg --branch=b5'
fake --keep-last-branch b6 ; check "--keep-last-branch: not stored" 'has-arg --branch=b6 && [[ $( <"$W"/.blinders/branches/.last-branch ) == b5 ]]'
fake -p ; check "-p uses all branches, not the last one" 'has-arg --pull'
fake --drop=b5 ; check "--drop of the last branch removes .last-branch" 'has-arg --drop=b5 && [[ ! -e $W/.blinders/branches/.last-branch ]]'
rm -rf "$T"/ws5 ; new-repo "$T"/ws5 ; W=$T/ws5 ; fake b7 ; check "no .blinders/: created with .gitignore" '[[ $( <"$W"/.blinders/.gitignore ) == "*" && $( <"$W"/.blinders/branches/.last-branch ) == b7 ]]'

## --fork-session
ws ws6 ; sid=0123abcd-0000-4000-8000-0123456789ab
dry --fork-session=nope b1 ; check "--fork-session: invalid UUID fails" 'fails-with "expects a (lowercase) session UUID"'
dry --fork-session=$sid b1 ; check "--fork-session: unknown session fails" 'fails-with "No Claude session"'
mkdir -p "$CLAUDE_CONFIG_DIR"/projects/other/$sid/subagents ; echo '{}' >"$CLAUDE_CONFIG_DIR"/projects/other/$sid.jsonl ; echo s >"$CLAUDE_CONFIG_DIR"/projects/other/$sid/subagents/a.jsonl
dry --fork-session=$sid b1
check "--fork-session: --resume/--fork-session, no --continue" 'has-seq claude --name=b/ws6/b1 --resume=$sid --fork-session && [[ $( script-arg ) != *--continue* ]]'
check "--fork-session: dry-run copies nothing" '[[ ! -e $W/.blinders/branches/b1/home ]]'
dry --fork-session=$sid -l ; check "--fork-session with forwarded ops fails" 'fails-with "can'"'"'t be combined"'
fake --fork-session=$sid b1 ; dst=$W/.blinders/branches/b1/home/.claude/projects/$key
check "--fork-session: session and its dir copied into the branch's home" '(( code == 0 )) && [[ -f $dst/$sid.jsonl && -f $dst/$sid/subagents/a.jsonl ]]'
fake --fork-session=$sid b1 ; check "--fork-session: refuses an existing session" 'fails-with "already exists"'
mkdir -p "$W"/.blinders/branches/b2 ; "$flock" "$W"/.blinders/branches/b2/lock sleep 10 & lockPid=$! ; sleep 0.5
fake --fork-session=$sid b2 ; check "--fork-session: refuses a branch in use" 'fails-with "is in use"'
kill $lockPid 2>/dev/null

## --drop saves the branch's sessions
ws ws7 ; s1=11111111-0000-4000-8000-000000000001 s2=22222222-0000-4000-8000-000000000002 s3=33333333-0000-4000-8000-000000000003
hp=$W/.blinders/branches/d1/home/.claude/projects ; host=$CLAUDE_CONFIG_DIR/projects
mkdir -p "$hp"/$key/$s1/subagents "$hp"/$key/memory "$hp"/$key-sub "$hp"/foreign "$host"/$key ; : >"$W"/.blinders/branches/d1/lock
echo t1 >"$hp"/$key/$s1.jsonl ; echo a >"$hp"/$key/$s1/subagents/a.jsonl ; echo m >"$hp"/$key/memory/MEMORY.md ; echo x >"$hp"/$key/notes.txt
echo sandbox >"$hp"/$key/$s2.jsonl ; echo host >"$host"/$key/$s2.jsonl # (already on the host)
echo t3 >"$hp"/$key-sub/$s3.jsonl ; echo o >"$hp"/foreign/$s3.jsonl
dry --drop=d1 ; check "--drop: dry-run copies nothing" '[[ ! -e $host/$key/$s1.jsonl ]]'
fake --drop='../x' ; check "--drop: invalid name fails" 'fails-with "Invalid branch name"'
fake --drop=d1
check "--drop: forwarded after copying" '(( code == 0 )) && has-arg --drop=d1 && [[ $err == *"Saved 3 Claude session"* ]]'
check "--drop: transcript and session dir copied" '[[ $( <"$host"/$key/$s1.jsonl ) == t1 && $( <"$host"/$key/$s1/subagents/a.jsonl ) == a ]]'
check "--drop: sub-dir project copied, other project skipped with a warning" '[[ $( <"$host"/$key-sub/$s3.jsonl ) == t3 && ! -e $host/foreign && $err == *"Not saving Claude sessions of »foreign«"* ]]'
check "--drop: existing session, memory, and other files not copied" '[[ $( <"$host"/$key/$s2.jsonl ) == host && ! -e $host/$key/memory && ! -e $host/$key/notes.txt && ! -e $host/$key/.$s1.part ]]'
hp=$W/.blinders/branches/d2/home/.claude/projects ; mkdir -p "$hp"/$key/$s3 ; : >"$W"/.blinders/branches/d2/lock ; ln -s /etc/passwd "$hp"/$key/$s3/x
fake --drop=d2 ; check "--drop: symlink in a session dir aborts the drop" 'fails-with "is not a regular file or directory" && [[ ! -e $fb.args && ! -e $host/$key/$s3 ]]'
rm "$hp"/$key/$s3/x ; mv "$hp" "$hp".real ; ln -s "$hp".real "$hp"
fake --drop=d2 ; check "--drop: symlinked projects dir aborts the drop" 'fails-with "is not a canonical path" && [[ ! -e $fb.args ]]'
"$flock" "$W"/.blinders/branches/d2/lock sleep 10 & lockPid=$! ; sleep 0.5
fake --drop=d2 ; check "--drop: refuses a branch in use" 'fails-with "is in use"'
kill $lockPid 2>/dev/null
fake --drop=d9 ; check "--drop: unknown branch is just forwarded" '(( code == 0 )) && has-arg --drop=d9'

## forceLocalState (installed as ».blinders/bin/claude«)
mkdir -p "$W"/.blinders/bin ; runnable "$pkg" "$W"/.blinders/bin/claude args_forceLocalState=1 || exit
out=$( cd "$W" && .blinders/bin/claude --dry-run b1 2>&1 ) ; code=$? ; err=$out
check "forceLocalState: requires the local profile" 'fails-with "local blinders profile"'
runnable "$pkg" "$T"/bc-local args_forceLocalState=1 || exit
out=$( cd "$W" && "$T"/bc-local --dry-run b1 2>&1 ) ; code=$? ; err=$out
check "forceLocalState: must be in .blinders/bin/" 'fails-with "Expected to be installed in a ».blinders/« dir"'
mkdir -p "$W"/.blinders/profile/etc ; out=$( cd "$W" && .blinders/bin/claude --dry-run b1 2>"$T"/err ) ; code=$? ; err=$( <"$T"/err ) ; eval-args "$out"
check "forceLocalState: uses its profile, warns about missing claude config" '(( code == 0 )) && has-arg "--profile=!$W/.blinders/profile" && [[ $err == *"does not provide a Claude Code configuration"* ]]'
new-repo "$T"/outside ; out=$( cd "$W" && .blinders/bin/claude --dry-run --repo="$T"/outside b1 2>&1 ) ; code=$? ; err=$out
check "forceLocalState: repo outside its workspace is refused" 'fails-with "must be at or below the workspace root"'


## Real sandbox (branch mode, with the shim mounted into the sandbox)
if needs-sandbox "branch mode in a real sandbox" ; then
    runnable "$pkg" "$T"/bc-real "args_claudeBin=/run/test-bin/claude" || exit
    cat >"$T"/bin/claude.hook <<'EOF'
mkdir -p ~/.claude/projects/x && : >~/.claude/projects/x/s.jsonl
echo "$*" >>shim-ran && git add shim-ran && git commit -qm "from shim"
EOF
    ws real ; home=$W/.blinders/branches/rb/home
    ( cd "$W" && "$T"/bc-real --blinders-net=none --blinders-mount=ro-bind:"$T"/bin:/run/test-bin rb ) ; code=$?
    check "real: exit 0" '(( code == 0 ))'
    check "real: shim ran with --name and the token" 'grep -qx "arg=--name=b/real/rb" "$home"/claude-shim.log && grep -qx token=test-token "$home"/claude-shim.log'
    check "real: onboarding/trust marked in ~/.claude.json" 'jq -e ".hasCompletedOnboarding and .projects[\"$W\"].hasTrustDialogAccepted" "$home"/.claude.json >/dev/null'
    check "real: the shim's commit is pulled into blinders/rb" '[[ $( git -C "$W" log -1 --format=%s blinders/rb ) == "from shim" ]]'
    : >"$home"/claude-shim.log ; ( cd "$W" && "$T"/bc-real --blinders-net=none --blinders-mount=ro-bind:"$T"/bin:/run/test-bin ) ; code=$?
    check "real: second run (last branch) continues the session" '(( code == 0 )) && grep -qx arg=--continue "$home"/claude-shim.log'
fi

finish
