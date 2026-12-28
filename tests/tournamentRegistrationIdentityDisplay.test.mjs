import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const read = (file) => readFileSync(new URL(file, import.meta.url), "utf8");
const form = read(
  "../src/features/tournaments/components/TournamentRegistrationForm.tsx",
);
const service = read(
  "../src/features/tournaments/services/tournamentService.ts",
);
const finals = read(
  "../src/features/tournaments/components/TournamentFinalsAvailabilityEditor.tsx",
);
const identity = read(
  "../supabase/migrations/20261210131500_tournament_registration_identity_display.sql",
);
const display = read(
  "../supabase/migrations/20261210132000_tournament_nickname_display_and_finals.sql",
);

const finalsMigration = read(
  "../supabase/migrations/20261210132500_tournament_finals_availability_edit_guard.sql",
);

test("Real names and optional per-player aliases are separate registration fields", () => {
  assert.match(form, /Votre pseudo \(facultatif\)/);
  assert.match(form, /Pseudo du partenaire \(facultatif\)/);
  assert.match(form, /maxLength=\{40\}/);
  assert.match(
    service,
    /submitter_first_name: draft.submitterFirstName.trim\(\)/,
  );
  assert.match(service, /submitter_nickname: draft.submitterNickname.trim\(\)/);
  assert.match(service, /partner_profile_id: draft.partnerProfileId/);
  assert.match(service, /partner_nickname: draft.partnerNickname.trim\(\)/);
  assert.match(
    identity,
    /save_my_tournament_registration_v4\(target_tournament_id, payload\)/,
  );
  assert.match(identity, /set nickname = case/);
  assert.match(display, /previous_players/);
  assert.match(display, /nickname = ''/);
});

test("Partner autocomplete does not share raw contacts or use pseudonyms for account matching", () => {
  assert.match(form, /partnerQuery.trim\(\).length < 2/);
  assert.match(form, /partnerSearchCompleted/);
  assert.match(form, /Confirmez son adresse e-mail de connexion/);
  assert.match(identity, /email_confirmed_at is not null/);
  assert.match(identity, /t.audience = 'external'/);
  assert.match(
    identity,
    /lower\(btrim\(u.email\)\) = lower\(btrim\(supplied_email\)\)/,
  );
  assert.match(identity, /require_tournament_registration_access/);
  assert.match(identity, /limit 15/);
});

test("Final-stage editing keeps the original fixed minimum and unique slot validation", () => {
  assert.match(
    finals,
    /selectedCount >= tournament.minimumFinalsAvailabilitySlots/,
  );
  assert.match(finals, /Enregistrer mon brouillon/);
  assert.match(finals, /new Set\(/);
  assert.match(finalsMigration, /count\(distinct row\(/);
  assert.match(finalsMigration, /'planning_published','in_progress'/);
  assert.match(
    finalsMigration,
    /update_my_tournament_team_finals_availability/,
  );
  assert.doesNotMatch(finalsMigration, /set minimum_finals_availability_slots/);
});
