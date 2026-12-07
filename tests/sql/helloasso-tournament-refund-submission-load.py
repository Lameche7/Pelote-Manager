"""Concurrent refund preparation and one-shot submission against CI PostgreSQL."""
import concurrent.futures
import json
import subprocess
import threading

BASE = ["psql", "-X", "-qAt", "-v", "ON_ERROR_STOP=1",
        "-h", "localhost", "-U", "postgres", "-d", "postgres"]
CLUB = "00000000-0000-0000-0000-000000000001"
TOUR = "5c000000-0000-0000-0000-000000000001"
ACTOR = "20000000-0000-0000-0000-000000000001"
CRED = "71000000-0000-0000-0000-000000000001"


def checked(statement):
    result = subprocess.run(BASE + ["-c", statement], capture_output=True,
                            text=True, timeout=30)
    assert result.returncode == 0, result.stderr
    return result.stdout.strip()


checked(
    "insert into public.club_role_permissions(role_id,permission_key) "
    "values('10000000-0000-0000-0000-000000000001','payments.manage') on conflict do nothing;"
    f"insert into public.tournaments(id,club_id) values('{TOUR}','{CLUB}');"
    "insert into pilotoki_payment_private.helloasso_credentials"
    "(credential_ref,key_version,nonce,ciphertext,access_expires_at,refresh_expires_at) "
    f"values('{CRED}','ci-v1',repeat('A',16),repeat('B',32),now()+interval '20 minutes',now()+interval '1 day');"
    "insert into public.club_payment_policies(club_id,tournament_confirmation) "
    f"values('{CLUB}','payment_required') on conflict(club_id) do update set tournament_confirmation='payment_required';"
    f"update pilotoki_payment_private.helloasso_connections set refunds_enabled=true where credential_ref='{CRED}';"
)

for i in range(1, 7):
    team = f"6c000000-0000-0000-0000-{i:012d}"
    intent = 999000 + i
    checked(
        "insert into public.tournament_teams(id,tournament_id,submitted_by,registration_price_cents) "
        f"values('{team}','{TOUR}','{ACTOR}',3000);"
    )
    attempt = checked(
        "insert into pilotoki_payment_private.helloasso_tournament_attempts "
        "(club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents) "
        f"values('{CLUB}','{TOUR}','{team}','production','ci-race','{CRED}',3000) returning id;"
    )
    assert checked(
        f"select pilotoki_payment_private.save_helloasso_tournament_checkout('{attempt}',"
        f"'production','ci-race',{intent},'https://www.helloasso.com/checkout/{intent}');"
    ) == "t"
    checked(
        "update pilotoki_payment_private.helloasso_tournament_attempts "
        f"set status='paid',order_id={intent+100},payment_id={intent+200},paid_at=clock_timestamp() where id='{attempt}';"
    )
    barrier = threading.Barrier(8)

    def prepare(_):
        barrier.wait(timeout=10)
        return json.loads(checked(
            "set statement_timeout='10s';"
            f"select pilotoki_payment_private.prepare_helloasso_tournament_refund('{ACTOR}','{attempt}','{CLUB}','production');"
        ))

    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
        results = list(pool.map(prepare, range(8)))
    assert sum(r["action"] == "prepared" for r in results) == 1, results
    assert sum(r["action"] == "reconcile" for r in results) == 7, results
    assert len({r["refund_id"] for r in results}) == 1, results
    refund = results[0]["refund_id"]
    barrier = threading.Barrier(8)

    def claim(_):
        barrier.wait(timeout=10)
        return checked(
            "set statement_timeout='10s';"
            f"select pilotoki_payment_private.claim_helloasso_refund_submission('{refund}','{ACTOR}','{CLUB}','production');"
        )

    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
        submissions = [json.loads(v) for v in pool.map(claim, range(8)) if v]
    assert len(submissions) == 1, submissions
    assert submissions[0]["payment_id"] == intent + 200
    assert submissions[0]["amount_cents"] == 3000
    assert checked(
        f"select count(*) from pilotoki_payment_private.helloasso_tournament_refunds where attempt_id='{attempt}' and status='submitting';"
    ) == "1"
    assert checked(
        f"select pilotoki_payment_private.claim_helloasso_refund_submission('{refund}','{ACTOR}','{CLUB}','production');"
    ) == ""
    submission = submissions[0]["submission_id"]
    wrong = "00000000-0000-0000-0000-000000000099"
    load = "pilotoki_payment_private.load_helloasso_refund_submission_credential"
    save = "pilotoki_payment_private.save_helloasso_refund_submission_outcome"
    credential = json.loads(checked(
        f"select {load}('{refund}','{submission}','{ACTOR}','{CLUB}','production');"
    ))
    assert credential == {"key_version": "ci-v1", "nonce": "A"*16, "ciphertext": "B"*32}
    for ref, claim_id, actor, club, env in [
        (wrong, submission, ACTOR, CLUB, "production"),
        (refund, wrong, ACTOR, CLUB, "production"),
        (refund, submission, wrong, CLUB, "production"),
        (refund, submission, ACTOR, wrong, "production"),
        (refund, submission, ACTOR, CLUB, "sandbox"),
    ]:
        assert checked(f"select {load}('{ref}','{claim_id}','{actor}','{club}','{env}');") == ""
    checked(f"update pilotoki_payment_private.helloasso_connections set refunds_enabled=false where credential_ref='{CRED}';")
    assert checked(f"select {load}('{refund}','{submission}','{ACTOR}','{CLUB}','production');") == ""
    checked(f"update pilotoki_payment_private.helloasso_connections set refunds_enabled=true where credential_ref='{CRED}';")
    for ref, claim_id, club, env, state in [
        (wrong, submission, CLUB, "production", "pending"),
        (refund, wrong, CLUB, "production", "pending"),
        (refund, submission, wrong, "production", "pending"),
        (refund, submission, CLUB, "sandbox", "pending"),
        (refund, submission, CLUB, "production", "succeeded"),
    ]:
        assert checked(f"select {save}('{ref}','{claim_id}','{club}','{env}','{state}');") == "f"
    outcome = "pending" if i % 2 else "uncertain"
    alternate = "uncertain" if outcome == "pending" else "pending"
    for _ in range(2):
        assert checked(f"select {save}('{refund}','{submission}','{CLUB}','production','{outcome}');") == "t"
    assert checked(f"select {save}('{refund}','{submission}','{CLUB}','production','{alternate}');") == "f"
    assert checked(f"select {load}('{refund}','{submission}','{ACTOR}','{CLUB}','production');") == ""
    assert checked(f"select status from pilotoki_payment_private.helloasso_tournament_attempts where id='{attempt}';") == "paid"
    assert checked(f"select status from pilotoki_payment_private.helloasso_tournament_refunds where id='{refund}';") == outcome
    print(f"Refund race {i}: one request, one submission, no retry", flush=True)
