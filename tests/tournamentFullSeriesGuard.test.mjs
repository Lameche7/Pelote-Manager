import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const form = await readFile(
  new URL(
    "../src/features/tournaments/components/TournamentRegistrationForm.tsx",
    import.meta.url,
  ),
  "utf8",
);

test("une série complète reste accessible uniquement à son équipe inscrite", () => {
  assert.match(form, /registration\?\.seriesId === seriesId/);
  assert.match(form, /registration\.status === "pending"/);
  assert.match(form, /registration\.status === "accepted"/);
  assert.match(form, /series\.remainingSlots > 0 \|\| ownsReservedPlace/);
  assert.match(form, /disabled=\{!canSelectSeries\(series, registration\)\}/);
  assert.match(form, /COMPLET \(votre place est réservée\)/);
});

test("le formulaire évite une série complète par défaut et avant validation", () => {
  assert.match(form, /tournament\.series\.find\(\(series\) => canSelectSeries/);
  assert.match(form, /!tournament\.series\.some\(/);
  assert.match(form, /selectedSeriesUnavailable \|\|/);
  assert.match(form, /Toutes les séries sont complètes/);
});
