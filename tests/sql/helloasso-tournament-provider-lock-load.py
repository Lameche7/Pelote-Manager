"""Check shared checkout locks and exclusive provider changes in disposable CI."""
import subprocess

BASE = ["psql", "-X", "-qAt", "-v", "ON_ERROR_STOP=1",
        "-h", "localhost", "-U", "postgres", "-d", "postgres"]
A = "00000000-0000-0000-0000-000000000001"
B = "00000000-0000-0000-0000-000000000002"


def key(club):
    return f"pg_catalog.hashtextextended('pilotoki:sandbox:tournament:{club}',0)"


def checked(statement):
    result = subprocess.run(BASE + ["-c", statement], capture_output=True,
                            text=True, timeout=15)
    assert result.returncode == 0, result.stderr
    return result.stdout.strip()


def holder(shared):
    proc = subprocess.Popen(BASE, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                            stderr=subprocess.PIPE, text=True, bufsize=1)
    fn = "pg_advisory_xact_lock_shared" if shared else "pg_advisory_xact_lock"
    proc.stdin.write(
        f"begin; select {fn}({key(A)}); select 'locked';\n"
    )
    proc.stdin.flush()
    # psql emits an empty line for the void-valued lock function.
    for line in proc.stdout:
        if line.strip() == "locked":
            return proc
    raise AssertionError("Lock holder failed to start")


def release(proc):
    proc.stdin.write("rollback;\n")
    proc.stdin.close()
    assert proc.wait(timeout=10) == 0, proc.stderr.read()


def probe(club, shared):
    fn = "pg_try_advisory_xact_lock_shared" if shared else "pg_try_advisory_xact_lock"
    return checked(f"select {fn}({key(club)});")


# Shared checkout preparations may overlap, but configuration cannot change.
proc = holder(True)
try:
    assert probe(A, True) == "t"
    assert probe(A, False) == "f"
    assert probe(B, False) == "t"
finally:
    release(proc)

# A configuration change excludes all checkout preparations in its own club.
proc = holder(False)
try:
    assert probe(A, True) == "f"
    assert probe(A, False) == "f"
    assert probe(B, True) == "t"
    assert probe(B, False) == "t"
finally:
    release(proc)

assert probe(A, True) == "t"
assert probe(A, False) == "t"
print("Shared/exclusive provider locks and cross-club isolation passed.", flush=True)
