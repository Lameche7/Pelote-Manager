"""Run only against the disposable CI PostgreSQL service."""
import concurrent.futures
import subprocess
import threading
import time

BASE = ["psql", "-X", "-qAt", "-v", "ON_ERROR_STOP=1",
        "-h", "localhost", "-U", "postgres", "-d", "postgres"]


def sql(statement):
    return subprocess.run(BASE + ["-c", statement], capture_output=True,
                          text=True, timeout=60)


def checked(statement):
    result = sql(statement)
    assert result.returncode == 0, result.stderr
    return result.stdout.strip()


def series(i):
    return f"00000000-0000-0000-0000-{i:012d}"


def tournament(i):
    return f"10000000-0000-0000-0000-{2 if i == 2 else 1:012d}"


def insert(i, actor):
    return (
        "insert into public.tournament_teams "
        "(tournament_id,series_id,submitted_by,status) values "
        f"('{tournament(i)}','{series(i)}','{actor}','pending');"
    )


def actor(i):
    return f"20000000-0000-0000-0000-{i:012d}"


def wave(assignments):
    barrier = threading.Barrier(len(assignments))

    def worker(item):
        i, user = item
        barrier.wait(timeout=30)
        start = time.monotonic()
        result = sql("set statement_timeout='30s'; " + insert(i, user))
        return result, time.monotonic() - start

    with concurrent.futures.ThreadPoolExecutor(max_workers=len(assignments)) as pool:
        results = list(pool.map(worker, assignments))
    successes = sum(r.returncode == 0 for r, _ in results)
    failures = [r.stderr for r, _ in results if r.returncode != 0]
    timings = sorted(t for _, t in results)
    print(f"n={len(results)} success={successes} rejected={len(failures)} "
          f"p95={timings[max(0, (95*len(timings)+99)//100-1)]:.3f}s "
          f"max={timings[-1]:.3f}s", flush=True)
    return successes, failures


for n in (10, 25, 50, 100):
    checked("truncate public.tournament_teams; update public.tournament_series set capacity=1;")
    successes, failures = wave([(1, actor(i)) for i in range(1, n+1)])
    assert successes == 1, (n, successes)
    assert all("Tournament series is full" in e for e in failures), failures
    assert checked("select count(*) from public.tournament_teams") == "1"
    checked("truncate public.tournament_teams; update public.tournament_series set capacity=200;")
    successes, failures = wave([(1, actor(i)) for i in range(1, n+1)])
    assert successes == n and not failures, failures

# Distinct series and tournaments remain independently available.
checked("truncate public.tournament_teams; update public.tournament_series set capacity=10;")
successes, failures = wave([(1 + i % 3, actor(i)) for i in range(30)])
assert successes == 30 and not failures, failures

# Two devices, same account, same tournament: the existing unique index wins.
checked("truncate public.tournament_teams; update public.tournament_series set capacity=10;")
successes, failures = wave([(1, actor(1)), (3, actor(1))])
assert successes == 1 and len(failures) == 1, failures
assert "tournament_team_submitter_active_unique" in failures[0]

# Confirmation of an already reserved place works when the series is full.
checked("update public.tournament_series set capacity=1;")
checked("update public.tournament_teams set status='accepted';")
assert checked("select count(*) from public.tournament_teams where status='accepted'") == "1"
checked("update public.tournament_teams set status='withdrawn';")
checked(insert(1, actor(99)))
print("All synthetic concurrency tests passed.")

# Competing moves into the last available place, including a reactivation.
checked("truncate public.tournament_teams; update public.tournament_series set capacity=1;")
checked(insert(1, actor(1)))
checked(insert(3, actor(2)))
checked("update public.tournament_teams set status='withdrawn' where submitted_by='" + actor(1) + "';")
checked(insert(1, actor(3)))
checked("update public.tournament_teams set status='withdrawn' where submitted_by='" + actor(3) + "';")
barrier = threading.Barrier(2)
def compete(statement):
    barrier.wait(timeout=10)
    return sql("set statement_timeout='10s'; " + statement)
with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
    results = list(pool.map(compete, [
        "update public.tournament_teams set status='pending' where submitted_by='" + actor(1) + "';",
        "update public.tournament_teams set series_id='" + series(1) + "' where submitted_by='" + actor(2) + "';",
    ]))
assert sum(r.returncode == 0 for r in results) == 1
assert all("Tournament series is full" in r.stderr for r in results if r.returncode != 0)
assert checked("select public.tournament_series_reserved_count('" + series(1) + "',null)") == "1"
# Opposite moves in full series must fail without deadlocking.
checked("truncate public.tournament_teams;")
checked(insert(1, actor(1)))
checked(insert(3, actor(2)))
barrier = threading.Barrier(2)
with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
    results = list(pool.map(compete, [
        "update public.tournament_teams set series_id='" + series(3) + "' where submitted_by='" + actor(1) + "';",
        "update public.tournament_teams set series_id='" + series(1) + "' where submitted_by='" + actor(2) + "';",
    ]))
assert all(r.returncode != 0 and "Tournament series is full" in r.stderr for r in results)
print("Concurrent moves and reactivation tests passed.", flush=True)
