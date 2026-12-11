# Sourced by Claude Code's sandboxed »Bash« commands instead of its shell snapshot (see »use-blinders-for-shells« in »claude.nix«, and »claude-remote-env-shell.py«). The snapshot is made in Claude Code's own environment, so it would set that environment's »PATH« (and functions and aliases of its shell).
# Of the snapshot, this keeps what Claude Code adds to it (as of 2.1.332): with its »EMBEDDED_SEARCH_TOOLS« (the default, which also removes its »Glob«/»Grep« tools), »find« and »grep« are »bfs« and »ugrep« (with these options), and a missing »rg« is provided. Instead of running the copies embedded in Claude Code's binary (as »argv0« of a multi-call binary), this uses nixpkgs' (filled in by »replaceVars«). (Its »pkill«/»pgrep« guards are not needed, since the sandboxes can't see Claude Code's process.)
unalias find grep 2>/dev/null || true
function find { @bfs@ -S dfs -regextype findutils-default ${1+"$@"} ; }
function grep {
    local _cc_a ; for _cc_a in ${1+"$@"} ; do # (options that ugrep does not have, or that would read config or run programs: GNU grep)
        case "$_cc_a" in -*-filter*|-*-pager*|-*-view*|-*-format-open*|-*-config*|---*|-@*|-*-save-config*|-[Zz]*|-[!-]*[Zz]*|--null|--null-data) command grep ${1+"$@"} ; return ;; esac
    done
    @ugrep@ -G --ignore-files --hidden -I --encoding=UTF-8 --exclude-dir=.git --exclude-dir=.svn --exclude-dir=.hg --exclude-dir=.bzr --exclude-dir=.jj --exclude-dir=.sl ${1+"$@"}
}
if ! hash rg 2>/dev/null && ! typeset -f rg >/dev/null 2>&1 ; then function rg { @rg@ ${1+"$@"} ; } ; fi
