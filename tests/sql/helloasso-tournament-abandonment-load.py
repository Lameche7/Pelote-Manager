"""Exercise concurrent retry preparation with synthetic final abandonment."""
import concurrent.futures
import json
import subprocess
import threading

BASE = ["psql", "-X", "-qAt", "-v", "ON_ERROR_STOP=1",
        "-h", "localhost", "-U", "postgres", "-d", "postgres"]
CLUB = "00000000-0000-0000-0000-000000000002"
TOURNAMENT = "57000000-0000-0000-0000-000000000001"
ACTOR = "20000000-0000-0000-0000-000000000004"
CREDENTIAL = "77000000-0000-0000-0000-000000000001"


def checked(statement):
    result = subprocess.run(BASE + ["-c", statement], capture_output=True,
                            text=True, timeout=30)
    assert result.returncode == 0, result.stderr
    return result.stdout.strip()


checked(
    f"insert into public.tournaments(id,club_id) values('{TOURNAMENT}','{CLUB}');"
    "insert into pilotoki_payment_private.helloasso_connections"
    "(club_id,environment,organization_slug,credential_ref,verified_at,charges_enabled,cash_in_compliance) "
    f"values('{CLUB}','production','ci-retry-race','{CREDENTIAL}',now(),true,'eligible');"
    "insert into pilotoki_payment_private.helloasso_credentials"
    "(credential_ref,key_version,nonce,ciphertext,access_expires_at,refresh_expires_at) "
    f"values('{CREDENTIAL}','ci-v1',repeat('A',16),repeat('B',32),now()+interval '20 minutes',now()+interval '1 day');"
    "insert into pilotoki_payment_private.activity_preferences(club_id,environment,activity,provider) "
    f"values('{CLUB}','production','tournament','helloasso');"
)

for i in range(1, 7):
    team = f"67000000-0000-0000-0000-{i:012d}"
    intent = 990000 + i
    checked(
        "insert into public.tournament_teams(id,tournament_id,submitted_by,registration_price_cents) "
        f"values('{team}','{TOURNAMENT}','{ACTOR}',3000);"
    )
    old = checked(
        "insert into pilotoki_payment_private.helloasso_tournament_attempts "
        "(club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents,created_at) "
        f"values('{CLUB}','{TOURNAMENT}','{team}','production','ci-retry-race','{CREDENTIAL}',3000,now()-interval '1 hour') "
        "returning id;"
    )
    assert checked(
        f"select pilotoki_payment_private.save_helloasso_tournament_checkout('{old}',"
        f"'production','ci-retry-race',{intent},'https://www.helloasso.com/checkout/{intent}');"
    ) == "t"

    # Owner-only synthetic evidence; production application roles cannot release.
    barrier = threading.Barrier(8)

    def release(_):
        barrier.wait(timeout=10)
        return checked(
            "set statement_timeout='10s';"
            f"select pilotoki_payment_private.release_helloasso_abandoned_checkout('{old}','{team}','{CLUB}',"
            f"'production','ci-retry-race',{intent},clock_timestamp(),true);"
        )

    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
        releases = list(pool.map(release, range(8)))
    assert releases.count("t") == 1 and releases.count("f") == 7, releases

    barrier = threading.Barrier(8)

    def retry(_):
        barrier.wait(timeout=10)
        return json.loads(checked(
            "set statement_timeout='10s'; set role service_role;"
            f"select pilotoki_payment_private.prepare_helloasso_tournament_checkout('{ACTOR}','{team}','production');"
        ))

    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
        results = list(pool.map(retry, range(8)))
    assert sum(r["action"] == "create" for r in results) == 1, results
    assert sum(r["action"] == "reconcile" for r in results) == 7, results
    assert len({r["attempt_id"] for r in results}) == 1, results
    assert results[0]["attempt_id"] != old
    assert checked(
        "select count(*) from pilotoki_payment_private.helloasso_tournament_attempts "
        f"where team_id='{team}' and status='expired' and id='{old}';"
    ) == "1"
    assert checked(
        "select count(*) from pilotoki_payment_private.helloasso_tournament_attempts "
        f"where team_id='{team}' and status='creating';"
    ) == "1"
    print(f"Retry race {i}: one release, one replacement, seven reconciliations", flush=True)

print("All retry concurrency checks passed.", flush=True)
