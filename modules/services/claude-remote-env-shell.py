# Runs the agent's shell commands of a »claude-remote-env« session in the session's shell sandbox, which is separate from the sandbox Claude Code runs in (see »sessionWrapper« in »claude-remote-env.nix«, which prepends »BASH = ...« and »INIT = ...«).
# * Client (»CLAUDE_CODE_SHELL_PREFIX« in Claude Code's sandbox, called as »prefix <command> [args...]«): sends the command, its cwd, and its stdin/stdout/stderr (as file descriptors) to the server, and exits with the command's exit code. When the client ends early (Claude Code kills it on timeouts and interrupts), the server kills the command's process group.
# * Server (»--serve«, in the shell sandbox): runs each command as »bash -c <command> [args...]«, with its own environment (not the client's: Claude Code's has the runner's credentials). Processes a command leaves behind keep running (the sandbox lives as long as the session's runner).
# The socket is only reachable from Claude Code's sandbox: whatever is in the shell sandbox is untrusted, so the server is too (at worst, it misreports its own commands).
import json, os, re, select, signal, socket, struct, subprocess, sys

SOCK = "/run/claude-remote-env/shell/sock"


def recv_exactly(c, n):
    data = b""
    while len(data) < n:
        chunk = c.recv(n - len(data))
        if not chunk: raise EOFError("short request")
        data += chunk
    return data


def client(argv):
    if os.environ.pop("CLAUDE_REMOTE_ENV_MCP", ""): # Claude Code also starts stdio MCP servers through the prefix. This is set (in the managed config) for those that have to run in Claude Code's sandbox; the agent's commands can't set the prefix' environment (only its arguments).
        os.execv(BASH, [BASH, "-c", *argv])
    signal.signal(signal.SIGINT, signal.SIG_DFL) # (any death of the client closes the socket, which ends the command)
    c = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    try: c.connect(SOCK)
    except OSError as e: sys.exit(f"claude-remote-env: can't reach the shell sandbox: {e}")
    req = json.dumps({"argv": argv, "cwd": os.getcwd()}).encode()
    socket.send_fds(c, [struct.pack("!I", len(req))], [0, 1, 2]) ; c.sendall(req)
    data = b""
    while chunk := c.recv(16): data += chunk
    sys.exit(int(data) if data.isdigit() else 1)


# Claude Code's commands start with »source <its shell snapshot> ...«. The snapshot is made in Claude Code's sandbox (and sets its »PATH«, where »git« refuses to work), so source »INIT« instead (see »claude-shell-init.sh«):
SNAP = re.compile(r"source /[^\s'\"\\]+/shell-snapshots/snapshot-[\w.-]+\.sh ")
def with_init(cmd):
    m = SNAP.match(cmd)
    return f"source {INIT} " + cmd[m.end():] if m else cmd


def handle(c):
    head, fds, _, _ = socket.recv_fds(c, 4, 3)
    if len(fds) != 3: raise EOFError("no stdio")
    head += recv_exactly(c, 4 - len(head))
    req = json.loads(recv_exactly(c, struct.unpack("!I", head)[0]))
    argv = req["argv"] ; argv = [with_init(argv[0]), *argv[1:]] if argv else argv
    try: p = subprocess.Popen([BASH, "-c", *argv], stdin=fds[0], stdout=fds[1], stderr=fds[2], cwd=req["cwd"], start_new_session=True)
    except OSError as e:
        os.write(fds[2], f"claude-remote-env: can't run the command in the shell sandbox: {e}\n".encode()) ; c.sendall(b"126") ; return
    for fd in fds: os.close(fd)
    pidfd = os.pidfd_open(p.pid)
    if pidfd not in select.select([c, pidfd], [], [])[0]: # the client ended (or misbehaves) before the command
        for sig, wait in ((signal.SIGTERM, 5), (signal.SIGKILL, None)):
            try: os.killpg(p.pid, sig)
            except ProcessLookupError: pass
            if select.select([pidfd], [], [], wait)[0]: break
    code = p.wait()
    try: c.sendall(str(128 - code if code < 0 else code).encode())
    except OSError: pass


def serve():
    # The agent's commands can see (and signal) the server and its handlers (e.g. »pkill -f claude-remote-env«), and the server's end would end the sandbox. The server is the sandbox's PID 1 (»blinders --as-pid-1«), so the kernel drops »SIGKILL« and »SIGSTOP« from within it, and the server and its handlers ignore all other signals they can, except those that faults raise. (A no-op handler, not »SIG_IGN«, which the commands would inherit.) It ends with the sandbox, which the session wrapper kills from outside.
    # As PID 1, it also gets the sandbox's orphans, which »SIGCHLD« being ignored reaps.
    for sig in signal.valid_signals() - {signal.SIGKILL, signal.SIGSTOP, signal.SIGCHLD, signal.SIGSEGV, signal.SIGBUS, signal.SIGFPE, signal.SIGILL, signal.SIGTRAP, signal.SIGSYS}:
        try: signal.signal(sig, lambda *_: None)
        except (OSError, ValueError): pass
    signal.signal(signal.SIGCHLD, signal.SIG_IGN) # (reaps the per-connection handlers)
    try: os.unlink(SOCK)
    except FileNotFoundError: pass
    srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) ; srv.bind(SOCK) ; srv.listen(64)
    while True:
        c, _ = srv.accept()
        if os.fork() == 0:
            srv.close() ; signal.signal(signal.SIGCHLD, signal.SIG_DFL)
            try: handle(c)
            except Exception as e: print(f"claude-remote-env-shell: {e!r}", file=sys.stderr)
            os._exit(0)
        c.close()


if sys.argv[1:] == ["--serve"]: serve()
else: client(sys.argv[1:])
