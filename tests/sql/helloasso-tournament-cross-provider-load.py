"""Exercise the cross-provider lock against the disposable CI database."""
import concurrent.futures
import subprocess
import threading

BASE = ["psql", "-X", "-qAt", "-v", "ON_ERROR_STOP=1",
        "-h", "localhost", "-U", "postgres", "-d", "postgres"]

CLUB = "00000000-0000-0000-0000-000000000001"
TOURNAMENT = "51000000-0000-0000-0000-000000000001"
ACTOR = "20000000-0000-0000-0000-000000000003"
CREDENTIAL = "71000000-0000-0000-0000-000000000001"


def sql(statement):
    return subprocess.run(BASE + ["-c", statement], capture_output=True,
                          text=True, timeout=30)


def checked(statement):
    result = sql(statement)
    assert result.returncode == 0, result.stderr
    return result.stdout.strip()


def stripe(team):
    return (
        "insert into public.tournament_stripe_payment_attempts "
        "(club_id,tournament_id,team_id,stripe_account_id,livemode,amount_cents) "
        f"values('{CLUB}','{TOURNAMENT}','{team}','acct_CIRace',true,3000);"
    )


def helloasso(team):
    return (
        "insert into pilotoki_payment_private.helloasso_tournament_attempts "
        "(club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents) "
        f"values('{CLUB}','{TOURNAMENT}','{team}','production','ci-race','{CREDENTIAL}',3000);"
    )


def manual(team):
    return (
        "insert into public.tournament_manual_receipts "
        "(club_id,tournament_id,team_id,amount_cents) "
        f"values('{CLUB}','{TOURNAMENT}','{team}',3000);"
    )


checked(
    f"insert into public.tournaments(id,club_id) values('{TOURNAMENT}','{CLUB}');"
    "insert into public.club_stripe_connections"
    "(club_id,stripe_account_id,livemode,charges_enabled,verified_at) "
    f"values('{CLUB}','acct_CIRace',true,true,now());"
    "insert into pilotoki_payment_private.helloasso_connections"
    "(club_id,environment,organization_slug,credential_ref,verified_at,charges_enabled,cash_in_compliance) "
    f"values('{CLUB}','production','ci-race','{CREDENTIAL}',now(),true,'eligible');"
)

for i in range(1, 13):
    team = f"61000000-0000-0000-0000-{i:012d}"
    checked(
        "insert into public.tournament_teams"
        "(id,tournament_id,submitted_by,registration_price_cents) "
        f"values('{team}','{TOURNAMENT}','{ACTOR}',3000);"
    )
    pair = [(stripe, helloasso), (helloasso, manual), (manual, stripe)][i % 3]
    barrier = threading.Barrier(2)

    def compete(writer):
        barrier.wait(timeout=10)
        return sql(
            "begin isolation level read committed; "
            "set local role service_role; set local statement_timeout='10s'; "
            + writer(team) + " select pg_sleep(0.1); commit;"
        )

    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
        results = list(pool.map(compete, pair))
    assert sum(r.returncode == 0 for r in results) == 1, [r.stderr for r in results]
    assert all(
        "Existing payment requires reconciliation" in r.stderr
        or "Invalid outstanding payment amount" in r.stderr
        for r in results if r.returncode != 0
    ), [r.stderr for r in results]
    assert checked(
        "select (select count(*) from public.tournament_stripe_payment_attempts "
        f"where team_id='{team}') + "
        "(select count(*) from pilotoki_payment_private.helloasso_tournament_attempts "
        f"where team_id='{team}') + "
        f"(select count(*) from public.tournament_manual_receipts where team_id='{team}');"
    ) == "1"
    print(f"Race {i}: exactly one payment writer accepted", flush=True)

print("All cross-provider concurrency checks passed.", flush=True)
