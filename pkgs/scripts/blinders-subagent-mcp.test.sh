
# Tests »blinders-subagent-mcp« with a fake launcher (».blinders/bin/claude«), and (unless »--no-sandbox«) once with the real »blinders-claude« and a »claude« shim. See blinders' »test-lib.sh« for usage.
pkg=@{package}
runnable "$pkg" "$T"/mcp || exit
flock=$( pkg-var "$pkg" pkgs_util0linux )/bin/flock

# Fake launcher: logs each call's args (NUL-separated) to »$T/launcher.N« (»N« in »$T/launcher.n«).
# »--print« runs: wait while »$T/hold« exists, commit on »blinders/<branch>«, print a result (or garbage if »$T/nonjson« exists), exit with »$T/exitcode« (default 0).
# »--accept ... b#hash«: fast-forwards to »hash« if it is the head of »blinders/b«. Others: exit with »$T/opcode« (default 0).
W=$T/ws ; new-repo "$W" || exit ; mkdir -p "$W"/.blinders/bin
cat >"$W"/.blinders/bin/claude <<EOF
#!$BASH
T=${T@Q}
EOF
cat >>"$W"/.blinders/bin/claude <<'EOF'
n=$(( $( cat "$T"/launcher.n 2>/dev/null || echo 0 ) + 1 )) ; echo $n >"$T"/launcher.n ; printf '%s\0' "$@" >"$T"/launcher.$n
repo=${2#--repo=} ; mode= ; for a in "$@" ; do case $a in --print|--pull|--accept) mode=$a ;; --rebase=*) mode=--rebase ;; esac ; done
case $mode in
    --print)
        branch=$3 ; for (( i = 0 ; i < 600 ; i++ )) ; do [[ -e $T/hold ]] || break ; sleep 0.1 ; done
        base=$( git -C "$repo" rev-parse -q --verify "refs/heads/blinders/$branch" ) || base=$( git -C "$repo" rev-parse HEAD )
        c=$( git -C "$repo" commit-tree -p "$base" -m "agent work on $branch" "$base^{tree}" ) && git -C "$repo" update-ref "refs/heads/blinders/$branch" "$c"
        echo "fake stderr of $branch" >&2
        if [[ -e $T/nonjson ]] ; then echo 'not json output' ; else echo '{"type":"result","result":"fake result","num_turns":3,"total_cost_usd":0.5,"is_error":false,"session_id":"s1"}' ; fi
        exit "$( cat "$T"/exitcode 2>/dev/null || echo 0 )" ;;
    --accept)
        spec=${@: -1} ; b=${spec%%#*} ; h=${spec#*#} ; tip=$( git -C "$repo" rev-parse "refs/heads/blinders/$b" )
        if [[ $tip != "$h" ]] ; then echo "The head of »blinders/$b« is »$tip«, which does not match the expected »$h«" ; exit 2 ; fi
        git -C "$repo" merge -q --ff-only "$h" ; exit ;;
    *) echo "fake ${mode#--}" ; exit "$( cat "$T"/opcode 2>/dev/null || echo 0 )" ;;
esac
EOF
chmod +x "$W"/.blinders/bin/claude

function last-call { read-args "$T"/launcher."$( <"$T"/launcher.n )" ; }
function wait-file { local i ; for i in {1..50} ; do [[ -e $1 ]] && return ; sleep 0.1 ; done ; return 1 ; } # 1: path
agents=$W/.blinders/agents

## Without (usable) workspace
mkdir -p "$T"/none ; cd "$T"/none && mcp-start "$T"/mcp
out=$( mcp-call initialize ) ; tools=$( mcp-call tools/list | jq -c .result.tools )
check "no .blinders/: no tools, instructions explain" '[[ $tools == "[]" && $( jq -r .result.instructions <<<"$out" ) == *"No blinders workspace"* ]]'
check "no .blinders/: tool calls fail" '[[ $( mcp-tool status ) == "ERROR: No blinders workspace"* ]]'
mcp-stop
mkdir -p "$T"/outer/.blinders "$T"/outer/inner/.blinders ; cd "$T"/outer/inner && mcp-start "$T"/mcp
check "nested .blinders/: unavailable" '[[ $( mcp-call initialize | jq -r .result.instructions ) == *"nested inside"* && $( mcp-call tools/list | jq -c .result.tools ) == "[]" ]]'
mcp-stop

## Main server
cd "$W" && mcp-start "$T"/mcp
mcp-call initialize >/dev/null
check "lists the 7 tools" '[[ $( mcp-call tools/list | jq -c "[.result.tools[].name]" ) == "[\"start\",\"wait\",\"status\",\"result\",\"pull\",\"rebase\",\"accept\"]" ]]'
check "status: none started" '[[ $( mcp-tool status ) == "OK: No branch-mode agents have been started"* ]]'
check "wait without branch: no agents" '[[ $( mcp-tool wait ) == "OK: There are no agents started by you"* ]]'

mkdir -p "$W"/notgit "$T"/outside
for bad in '{"branch":"-x","prompt":"p"}:Invalid »branch«' '{"branch":".x","prompt":"p"}:Invalid »branch«' '{"branch":"a/b","prompt":"p"}:Invalid »branch«' \
    '{"branch":"b","prompt":""}:must not be empty' '{"branch":"b","prompt":"p","model":"a b"}:Invalid »model«' \
    '{"branch":"b","prompt":"p","repo":"/abs"}:must be relative' '{"branch":"b","prompt":"p","repo":"nope"}:does not exist' \
    '{"branch":"b","prompt":"p","repo":"../outside"}:outside the workspace' '{"branch":"b","prompt":"p","repo":"notgit"}:not the root of a git repository' \
    '{"branch":"b","prompt":"p","timeout":0}:»timeout« must be' '{"branch":"b","prompt":"p","timeout":99999}:»timeout« must be' ; do
    json=${bad%\}:*}} want=${bad##*\}:} # (»<json>:<expected error>«)
    out=$( mcp-tool start "$json" ) ; check "start rejects $json" '[[ $out == ERROR:*"$want"* ]]'
done
check "start: nothing launched for invalid input" '[[ ! -e $T/launcher.n ]]'

touch "$T"/hold
out=$( mcp-tool start '{"branch":"b1","prompt":"-dash prompt","model":"haiku","continue":true}' )
check "start: OK" '[[ $out == "OK: Started a branch-mode agent on »blinders/b1« in the workspace root."* ]]'
wait-file "$agents"/-/b1/pid ; wait-file "$T"/launcher.n ; last-call
check "start: launcher args" '[[ ${fargs[*]} == "--keep-last-branch --repo=$W b1 -- --print --output-format=json --model=haiku --continue -- -dash prompt" ]] && (( ${#fargs[@]} == 10 ))'
check "start: run dir files" '[[ $( <"$agents"/-/b1/prompt ) == "-dash prompt" && $( <"$agents"/-/b1/repo ) == "$W" && -s $agents/-/b1/server && -s $agents/-/b1/started && -s $agents/-/b1/pid ]]'
check "status: running" '[[ $( mcp-tool status ) == *"-/b1: running"*"prompt: -dash prompt"* ]]'
check "result: still running" '[[ $( mcp-tool result "{\"branch\":\"b1\"}" ) == "OK: The agent on »b1« is still running." ]]'
check "result: none started" '[[ $( mcp-tool result "{\"branch\":\"zz\"}" ) == "ERROR: No agent was started on »zz«." ]]'
check "start on busy branch fails" '[[ $( mcp-tool start "{\"branch\":\"b1\",\"prompt\":\"p\"}" ) == "ERROR: Branch »b1« is in use"*"wait: true"* ]]'
check "wait: times out" '[[ $( mcp-tool wait "{\"branch\":\"b1\",\"timeout\":1}" ) == "OK: Timed out after 1s"* ]]'

# cancelled background »wait«: no response
id=$( mcp-request tools/call '{"name":"wait","arguments":{"branch":"b1"}}' )
mcp-send "$( jq -nc --argjson id "$id" '{ jsonrpc: "2.0", method: "notifications/cancelled", params: { requestId: $id } }' )"
sleep 0.5 ; rm "$T"/hold ; sleep 3
check "cancelled wait: no response" '[[ $( mcp-call ping | jq -r .id ) == $(( id + 1 )) ]]'

out=$( mcp-tool wait '{"branch":"b1"}' )
check "wait (branch): result" '[[ $out == "OK: Agent on »blinders/b1« finished with exit code 0."* && $out == *"Turns: 3, cost: 0.5 USD, error: false, session: s1"* && $out == *"fake result"* && $out == *"agent work on b1"* && $out == *"fake stderr of b1"* ]]'
check "status: finished" '[[ $( mcp-tool status "{\"branch\":\"b1\"}" ) == *"-/b1: finished"*"exit code 0"* ]]'

# »wait« with »wait: true« on a busy branch
touch "$T"/hold ; mcp-tool start '{"branch":"b2","prompt":"one"}' >/dev/null ; wait-file "$agents"/-/b2/pid
id=$( mcp-request tools/call '{"name":"start","arguments":{"branch":"b2","prompt":"two","wait":true}}' ) ; sleep 1 ; rm "$T"/hold
out=$( mcp-read 30 ) ; text=$( mcp-text <<<"$out" )
check "start with wait: starts after the branch is free" '[[ $( jq -r .id <<<"$out" ) == "$id" && $text == OK:* && $text == *"(Waited "* && $text == *"Started a branch-mode agent"* ]]'
check "start with wait: includes the unreported previous result" '[[ $text == *"The previous agent on this branch finished"*"agent work on b2"* ]]'
out=$( mcp-tool wait ) ; check "wait (no branch): next unreported agent of this server" '[[ $out == "OK: Agent on »blinders/b2« finished"* ]]'
check "wait (no branch): then none left" '[[ $( mcp-tool wait ) == "OK: There are no agents started by you"* ]]'

touch "$T"/nonjson ; echo 7 >"$T"/exitcode ; mcp-tool start '{"branch":"b3","prompt":"p"}' >/dev/null
out=$( mcp-tool wait '{"branch":"b3"}' ) ; rm "$T"/nonjson "$T"/exitcode
check "non-JSON output and exit code" '[[ $out == *"exit code 7."* && $out == *"No valid JSON result. Start of its stdout:"*"not json output"* ]]'
check "result: finished" '[[ $( mcp-tool result "{\"branch\":\"b3\"}" ) == "OK: Agent on »blinders/b3« finished with exit code 7."* ]]'

# branches locked by another blinders session
mkdir -p "$W"/.blinders/branches/lk ; new-repo "$W"/a-b/c ; mkdir -p "$W"/.blinders/repos/a--b-c/lk
( exec 8>>"$W"/.blinders/branches/lk/lock 9>>"$W"/.blinders/repos/a--b-c/lk/lock ; $flock 8 ; $flock 9 ; touch "$T"/locked ; sleep 30 ) & lockPid=$!
wait-file "$T"/locked
check "start on a locked branch fails (root)" '[[ $( mcp-tool start "{\"branch\":\"lk\",\"prompt\":\"p\"}" ) == "ERROR: Branch »lk« is in use"* ]]'
check "start on a locked branch fails (sub-repo)" '[[ $( mcp-tool start "{\"branch\":\"lk\",\"prompt\":\"p\",\"repo\":\"a-b/c\"}" ) == "ERROR: Branch »lk« is in use"* ]]'
kill $lockPid ; wait $lockPid 2>/dev/null
out=$( mcp-tool start '{"branch":"s","prompt":"p","repo":"a-b/c"}' ) ; wait-file "$agents"/a--b-c/s/exit
check "sub-repo: start" '[[ $out == *"in »a-b/c«"* ]] && last-call && [[ ${fargs[1]} == "--repo=$W/a-b/c" ]]'
check "sub-repo: status key a--b-c" '[[ $( mcp-tool status "{\"repo\":\"a-b/c\"}" ) == *"a--b-c/s: finished"* && $( mcp-tool status "{\"repo\":\"a-b/c\"}" ) != *"-/b1"* ]]'
check "sub-repo: result mentions the repo" '[[ $( mcp-tool result "{\"branch\":\"s\",\"repo\":\"a-b/c\"}" ) == *"(in »a-b/c«)"*"agent work on s"* ]]'

## pull / rebase / accept
out=$( mcp-tool pull '{"branch":"b1"}' ) ; last-call
check "pull: launcher args and exit code" '[[ ${fargs[*]} == "--keep-last-branch --repo=$W --pull b1" && $out == "OK: fake pull"*"(exit code 0)" ]]'
echo 3 >"$T"/opcode ; out=$( mcp-tool rebase '{"branch":"b1"}' ) ; last-call ; rm "$T"/opcode
check "rebase: launcher args, failure" '[[ ${fargs[*]} == "--keep-last-branch --repo=$W --rebase=HEAD b1" && $out == "ERROR: fake rebase"*"(exit code 3)" ]]'
check "accept: requires a full hash" '[[ $( mcp-tool accept "{\"branch\":\"b1\",\"commit\":\"abc123\"}" ) == "ERROR: »commit« must be a full"* ]]'
calls=$( <"$T"/launcher.n ) ; check "accept: invalid hash launches nothing" '[[ $( <"$T"/launcher.n ) == "$calls" ]]'
out=$( mcp-tool accept "{\"branch\":\"b1\",\"commit\":\"$( printf '0%.0s' {1..40} )\"}" )
check "accept: mismatch adds review hint" '[[ $out == ERROR:*"does not match the expected"*"Review the changes up to the branch"* ]]'
tip=$( git -C "$W" rev-parse blinders/b1 )
out=$( mcp-tool accept "{\"branch\":\"b1\",\"commit\":\"$tip\",\"message\":\"new msg\"}" ) ; last-call
check "accept: launcher args" '[[ ${fargs[*]} == "--keep-last-branch --repo=$W --accept --message=new msg b1#$tip" ]]'
check "accept: reports accepted commits" '[[ $out == "OK: Accepted these commits:"*"agent work on b1"*"(exit code 0)" && $( git -C "$W" rev-parse HEAD ) == "$tip" ]]'
mcp-stop

## --max-agents
cd "$W" && mcp-start "$T"/mcp --max-agents=1 ; mcp-call initialize >/dev/null
touch "$T"/hold ; mcp-tool start '{"branch":"m1","prompt":"p"}' >/dev/null ; wait-file "$agents"/-/m1/pid
check "--max-agents=1: second agent refused" '[[ $( mcp-tool start "{\"branch\":\"m2\",\"prompt\":\"p\"}" ) == "ERROR: There are already 1 agents running"* ]]'
rm "$T"/hold ; wait-file "$agents"/-/m1/exit
check "--max-agents=1: allowed again after it finished" '[[ $( mcp-tool start "{\"branch\":\"m2\",\"prompt\":\"p\"}" ) == OK:* ]]'
wait-file "$agents"/-/m2/exit ; mcp-stop
check "invalid --max-agents" '! "$T"/mcp --max-agents=x </dev/null 2>/dev/null'
if [[ -s $T/mcp.stderr ]] ; then echo "--- mcp stderr:" ; cat "$T"/mcp.stderr ; fi

## Real sandbox: blinders-claude as launcher, with the claude shim
if needs-sandbox "end to end with blinders-claude in a sandbox" ; then
    R=$T/rws ; new-repo "$R" && mkdir -p "$R"/.blinders/bin || exit
    shim-claude "$T"/bin ; echo 'echo from-shim >shim-file' >"$T"/bin/claude.hook # (blinders commits it on exit)
    runnable @{pkgs.blinders-claude} "$R"/.blinders/bin/claude "args_claudeBin=/run/test-bin/claude" "args_blindersArgs=( --net=none --mount=ro-bind:$T/bin:/run/test-bin )" || exit
    cd "$R" && CLAUDE_CODE_OAUTH_TOKEN=sk-ant-test mcp-start "$T"/mcp ; mcp-call initialize >/dev/null
    mcp-tool start '{"branch":"e2e","prompt":"do it"}' >/dev/null ; out=$( mcp-tool wait '{"branch":"e2e","timeout":300}' )
    echo "$out" | sed 's/^/  /'
    check "e2e: shim result and auto-commit on blinders/e2e" '[[ $out == *"exit code 0."* && $out == *"shim result"* && $out == *"blinders: uncommitted changes on exit"* ]]'
    check "e2e: shim got the token and the prompt" 'grep -qx "token=sk-ant-test" "$R"/.blinders/branches/e2e/home/claude-shim.log && grep -qx "arg=do it" "$R"/.blinders/branches/e2e/home/claude-shim.log'
    mcp-stop
fi

finish
