
# Tests »claude-remote-env-workspace« (unsandboxed: the user's workspaces dir and the session's state dir are dirs in the work dir). See blinders' »test-lib.sh« for usage.
pkg=@{package}
runnable "$pkg" "$T"/tool || exit

W=$T/home/workspaces S=$T/session/state ; mkdir -p "$W"/local/existing/repo "$W"/local/.hidden/repo "$W"/local/norepo "$W"/stray/repo "$S" "$T"/outside/br2/repo "$T"/outside/repo ; new-repo "$W"/local/repo/repo || exit
ln -s "$T"/outside "$W"/local/link ; mkdir "$W"/local/linkedrepo && ln -s "$T"/outside/repo "$W"/local/linkedrepo/repo ; new-repo "$W"/blinders/proj/br1/repo || exit ; mkdir -p "$W"/blinders/proj/br1/inbox ; ln -s "$T"/outside "$W"/blinders/linked
export CLAUDE_REMOTE_ENV_WORKSPACES=$W CLAUDE_REMOTE_ENV_STATE=$S CLAUDE_REMOTE_ENV_WORKSPACE=
function hook { "$T"/tool --hook="$1" <<<"$2" ; } # 1: event, 2: input JSON
function decision { hook pre-tool-use "$( jq -nc --arg t "$1" --argjson i "${2:-"{}"}" '{ tool_name: $t, tool_input: $i }' )" | jq -rs '.[0].hookSpecificOutput.permissionDecision // "none"' ; } # 1: tool, 2?: input
function ask-text { hook pre-tool-use "$( jq -nc --argjson i "$1" '{ tool_name: "mcp__workspaces__SetupWorkspace", tool_input: $i }' )" | jq -r .hookSpecificOutput.permissionDecisionReason ; } # 1: SetupWorkspace input

## --resolve
check "resolve: local and blinders workspaces (their dirs)" '[[ $( "$T"/tool --resolve=local/existing ) == "$( realpath "$W" )/local/existing" && $( "$T"/tool --resolve=blinders/proj/br1 ) == "$( realpath "$W" )/blinders/proj/br1" ]]'
check "resolve: missing, symlinks, traversal, hidden, wrong depth, untyped, and unknown types fail" 'for id in local/nope local/link local/linkedrepo local/norepo local/.. local/a/b local/.hidden local/-x blinders blinders/proj blinders/proj/br1/x blinders/proj/br1/repo blinders/linked/br2 stray other/x ; do ! "$T"/tool --resolve=$id >/dev/null || { echo "resolved: $id" ; false ; } ; done'

## Hooks (uninitialized)
check "gate: Bash and Edit denied" '[[ $( decision Bash ) == deny && $( decision Edit ) == deny && $( decision mcp__other__x ) == deny ]]'
check "gate: reading tools pass through" '[[ $( decision Read ) == none && $( decision Grep ) == none && $( decision WebSearch ) == none ]]'
check "gate: ListWorkspaces allowed" '[[ $( decision mcp__workspaces__ListWorkspaces ) == allow ]]'
check "gate: SetupWorkspace asks" '[[ $( decision mcp__workspaces__SetupWorkspace "{\"type\":\"local\",\"name\":\"repo\"}" ) == ask ]]'
check "gate: ask text for an existing local repo" '[[ $( ask-text "{\"type\":\"local\",\"name\":\"repo\"}" ) == "Use the local workspace »repo« (»~/workspaces/local/repo/repo«, git repository,"* ]]'
check "gate: ask text for a new local one" '[[ $( ask-text "{\"type\":\"local\",\"name\":\"new1\",\"create\":true}" ) == "Create the new local workspace »new1«"* ]]'
check "gate: ask text for a blinders branch says so prominently" '[[ $( ask-text "{\"type\":\"blinders\",\"name\":\"proj/br1\"}" ) == "Use the BLINDERS BRANCH »br1« of the repository »proj«"* ]]'
check "gate: ask texts for invalid selections say they fail" '[[ $( ask-text "{\"type\":\"local\",\"name\":\"link\"}" ) == "(fails: "* && $( ask-text "{\"type\":\"blinders\",\"name\":\"x\",\"create\":true}" ) == "(fails: "* && $( ask-text "{\"type\":\"other\",\"name\":\"x\"}" ) == "(fails: "* && $( ask-text "{\"name\":\"repo\"}" ) == "(fails: "* ]]'
check "stop: returns at once before the selection" 'timeout 5 "$T"/tool --hook=stop <<<"{}"'
check "session-start: tells to select a workspace" '[[ $( hook session-start "{}" | jq -r .hookSpecificOutput.additionalContext ) == *SetupWorkspace* ]]'

## MCP server
cd "$W" && mcp-start "$T"/tool --mcp
mcp-call initialize >/dev/null
check "lists the 2 tools, SetupWorkspace requires the type" '[[ $( mcp-call tools/list | jq -c "[.result.tools[].name], .result.tools[1].inputSchema.required" ) == "[\"ListWorkspaces\",\"SetupWorkspace\"]"$'"'"'\n'"'"'"[\"type\",\"name\"]" ]]'
out=$( mcp-tool ListWorkspaces )
check "ListWorkspaces: lists by type, not symlinks, hidden, stray, or the inbox" '[[ $out == OK:* && $out == *"Type »local«:"*"existing (directory)"*"repo (git, branch"*"Type »blinders«:"*"proj/br1 (git, "* && $out != *link* && $out != *norepo* && $out != *hidden* && $out != *stray* && $out != *inbox* && $out != *br2* ]]'
check "SetupWorkspace: refuses a symlink, a missing dir, a missing or unknown type" '[[ $( mcp-tool SetupWorkspace "{\"type\":\"local\",\"name\":\"link\"}" ) == ERROR:* && $( mcp-tool SetupWorkspace "{\"type\":\"local\",\"name\":\"nope\"}" ) == ERROR:* && $( mcp-tool SetupWorkspace "{\"name\":\"repo\"}" ) == ERROR:* && $( mcp-tool SetupWorkspace "{\"type\":\"stray\",\"name\":\"x\"}" ) == ERROR:* ]] && none-exist "$S"/workspace'
check "SetupWorkspace: create refuses an existing dir, bad names, and non-local types" '[[ $( mcp-tool SetupWorkspace "{\"type\":\"local\",\"name\":\"repo\",\"create\":true}" ) == ERROR:* && $( mcp-tool SetupWorkspace "{\"type\":\"local\",\"name\":\"../x\",\"create\":true}" ) == ERROR:* && $( mcp-tool SetupWorkspace "{\"type\":\"blinders\",\"name\":\"p/b\",\"create\":true}" ) == ERROR:* ]] && none-exist "$S"/workspace "$W"/x "$W"/blinders/p'
mcp-stop

# (the server ends its parent after SetupWorkspace succeeded, so run it under a sacrificial parent)
function setup-in-child { # 1: arguments JSON ; prints the tool result, and whether the parent got killed
    jq -nc --argjson a "$1" '{ jsonrpc: "2.0", id: 1, method: "initialize", params: { } }, { jsonrpc: "2.0", id: 2, method: "tools/call", params: { name: "SetupWorkspace", arguments: $a } }' >"$T"/in
    bash -c '( sleep 1 ; cat "$1" ; sleep 10 ) | "$2" --mcp ; echo exited' _ "$T"/in "$T"/tool >"$T"/out 2>&1 & local pid=$!
    for i in $( seq 50 ) ; do kill -0 $pid 2>/dev/null || break ; sleep 0.2 ; done
    jq -r 'select(.id == 2) | (if .result.isError then "ERROR: " else "OK: " end) + .result.content[0].text' <"$T"/out
    if kill -0 $pid 2>/dev/null ; then kill $pid ; echo "parent alive" ; else echo "parent ended" ; fi
}
out=$( setup-in-child '{"type":"local","name":"new1","create":true}' )
check "SetupWorkspace: creates a new local repo, writes the state, and ends its parent" '[[ $out == OK:*"parent ended" && -d $W/local/new1/repo/.git && $( <"$S"/workspace ) == local/new1 ]]'
check "right after the selection, stop and pre-tool-use block (until the restart)" '! timeout 2 "$T"/tool --hook=stop <<<"{}" && ! timeout 2 "$T"/tool --hook=pre-tool-use <<<"{\"tool_name\":\"Read\"}"'
check "SetupWorkspace: only once" '[[ $( setup-in-child "{\"type\":\"local\",\"name\":\"existing\"}" ) == ERROR:*"parent alive" && $( <"$S"/workspace ) == local/new1 ]]'
rm "$S"/workspace ; flock "$W"/blinders/proj/br1/lock sleep 10 & holder=$! ; sleep 0.5 # (as the session wrapper of another session)
out=$( setup-in-child '{"type":"blinders","name":"proj/br1"}' ) ; kill $holder ; wait $holder 2>/dev/null
check "SetupWorkspace: refuses a blinders branch that another session holds" '[[ $out == ERROR:*"in use by another session"*"parent alive" && ! -e $S/workspace ]]'
out=$( setup-in-child '{"type":"blinders","name":"proj/br1"}' )
check "SetupWorkspace: selects a blinders branch" '[[ $out == OK:*"parent ended" && $( <"$S"/workspace ) == blinders/proj/br1 ]]'

## Initialized
export CLAUDE_REMOTE_ENV_WORKSPACE=local/new1
check "gate: open after the selection" '[[ $( decision Bash ) == none && $( decision Edit ) == none ]]'
check "session-start: names the workspace" '[[ $( hook session-start "{}" | jq -r .hookSpecificOutput.additionalContext ) == *"»local« workspace »new1«"* && $( hook session-start "{}" ) != *"blinders branch"* ]]'
out=$( CLAUDE_REMOTE_ENV_WORKSPACE=blinders/proj/br1 "$T"/tool --hook=session-start <<<"{}" | jq -r .hookSpecificOutput.additionalContext )
check "session-start: adds the server's branch instructions in a blinders branch" '[[ $out == *"blinders branch »br1« of the repository »proj«"* && $out == *"--pull br1"* ]]'

## Cluster
export CLAUDE_REMOTE_ENV_RUNNERS="r1 r2 r3" CLAUDE_REMOTE_ENV_HOST=r1
check "session-start (selected): names the runner and MoveSession" '[[ $( hook session-start "{}" | jq -r .hookSpecificOutput.additionalContext ) == *"runner »r1« (of: r1 r2 r3)"*MoveSession* && $( hook session-start "{}" ) != *"could not start"* ]]'
check "session-start (selected, after other runners refused): says why it is here" '[[ $( CLAUDE_REMOTE_ENV_NOTICE="»r2« could not start it: boom" hook session-start "{}" | jq -r .hookSpecificOutput.additionalContext ) == *"now on »r1« because other runners could not start it: »r2« could not start it: boom."* ]]'
export CLAUDE_REMOTE_ENV_WORKSPACE= CLAUDE_REMOTE_ENV_HOST=master ; rm -f "$S"/workspace
printf '%s\n' local/existing "its runner »r2« could not start it: boom" >"$S"/failed
check "session-start (after a failed runner): says which workspace failed, and why" '[[ $( hook session-start "{}" | jq -r .hookSpecificOutput.additionalContext ) == *"workspace »existing« (type »local«)"*"(its runner »r2« could not start it: boom)"*SetupWorkspace* ]]'
check "gate: the ask text names the runner" '[[ $( ask-text "{\"type\":\"local\",\"name\":\"repo\",\"runner\":\"r3\"}" ) == *"restarts on the runner »r3«"* ]]'
check "gate: the failed workspace again is allowed (on any runner), others and creating still ask" '[[ $( decision mcp__workspaces__SetupWorkspace "{\"type\":\"local\",\"name\":\"existing\",\"runner\":\"r3\"}" ) == allow && $( decision mcp__workspaces__SetupWorkspace "{\"type\":\"local\",\"name\":\"repo\"}" ) == ask && $( decision mcp__workspaces__SetupWorkspace "{\"type\":\"local\",\"name\":\"existing\",\"create\":true}" ) == ask ]]'
cd "$W" && mcp-start "$T"/tool --mcp ; mcp-call initialize >/dev/null
check "SetupWorkspace: offers the runners" '[[ $( mcp-call tools/list | jq -c ".result.tools[1].inputSchema.properties.runner.enum" ) == "[\"r1\",\"r2\",\"r3\"]" ]]'
check "SetupWorkspace: refuses an unknown runner" '[[ $( mcp-tool SetupWorkspace "{\"type\":\"local\",\"name\":\"existing\",\"runner\":\"r9\"}" ) == ERROR:*"not one of the runners"* ]] && none-exist "$S"/workspace "$S"/runner'
mcp-stop
out=$( setup-in-child '{"type":"local","name":"existing","runner":"r3"}' )
check "SetupWorkspace: records the chosen runner, and clears the failure" '[[ $out == OK:*"parent ended" && $( <"$S"/workspace ) == local/existing && $( <"$S"/runner ) == r3 ]] && none-exist "$S"/failed'

export CLAUDE_REMOTE_ENV_WORKSPACE=local/existing CLAUDE_REMOTE_ENV_HOST=r1 CLAUDE_REMOTE_ENV_MOVE_DIR=$T/move
mcp-start "$T"/tool --move-mcp ; mcp-call initialize >/dev/null
check "MoveSession: offers the other runners" '[[ $( mcp-call tools/list | jq -c "[.result.tools[].name], .result.tools[0].inputSchema.properties.runner.enum" ) == "[\"MoveSession\"]"$'"'"'\n'"'"'"[\"r2\",\"r3\"]" ]]'
check "MoveSession: refuses an unknown runner, this one, and without the move dir" '[[ $( mcp-tool MoveSession "{\"runner\":\"r9\"}" ) == ERROR:* && $( mcp-tool MoveSession "{\"runner\":\"r1\"}" ) == ERROR:*"already runs"* && $( mcp-tool MoveSession "{}" ) == ERROR:*"can'"'"'t be moved"* ]]'
mcp-stop ; mkdir "$T"/move
jq -nc '{ jsonrpc: "2.0", id: 1, method: "initialize", params: { } }, { jsonrpc: "2.0", id: 2, method: "tools/call", params: { name: "MoveSession", arguments: { runner: "r2" } } }' >"$T"/in
( sleep 1 ; cat "$T"/in ; sleep 10 ) | "$T"/tool --move-mcp >"$T"/out 2>&1 & mover=$! ; for i in $( seq 25 ) ; do [[ -e $T/move/request ]] && break ; sleep 0.2 ; done
check "MoveSession: requests the move, and blocks (until the wrapper ends Claude Code)" '[[ $( <"$T"/move/request ) == r2 ]] && ! jq -e "select(.id == 2)" "$T"/out >/dev/null'
kill $mover 2>/dev/null ; pkill -f -- "$T/tool --move-mcp" ; wait $mover 2>/dev/null

finish
