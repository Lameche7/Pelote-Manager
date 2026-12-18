// Synthetic browser-print fixture; no real volunteer or club data.
import { writeFileSync } from "node:fs";
import { buildVolunteerPrintHtml } from "../src/features/volunteers/volunteerPrint.ts";

const shifts = Array.from({ length: 10 }, (_, i) => {
  const day = i < 5 ? "05" : "06";
  return {
    id: String(i),
    post: [
      "Arbitrage",
      "Bar / buvette",
      "Cuisine",
      "Accueil",
      "Installation",
    ][i % 5],
    starts_at: `2027-06-${day}T08:00:00Z`,
    ends_at: `2027-06-${day}T11:00:00Z`,
    team_name: i < 5 ? "Équipe A" : "Équipe B",
    required_count: 3,
    members:
      i === 3
        ? ["Camille Démonstration"]
        : ["Camille Démonstration", "Alex Exemple", "Louise Exemple"],
    calendar_changed: i === 4,
    needs_review: i === 3,
  };
});
const snapshot = {
  club_name: "Club de démonstration",
  event_title: "Tournoi de démonstration",
  generated_at: "2027-06-04T10:00:00Z",
  published_at: "2027-06-03T11:00:00Z",
  shifts,
  gaps: [
    {
      starts_at: "2027-06-06T14:00:00Z",
      ends_at: "2027-06-06T15:00:00Z",
      match_count: 1,
    },
  ],
  official_referees: [
    {
      match_id: "match-1",
      resource_id: "resource-1",
      resource_name: "Trinquet",
      starts_at: "2027-06-05T08:00:00Z",
      ends_at: "2027-06-05T09:00:00Z",
      referee_name: "Alex Exemple",
      status: "covered",
    },
    {
      match_id: "match-2",
      resource_id: "resource-2",
      resource_name: "Mur à gauche",
      starts_at: "2027-06-05T08:00:00Z",
      ends_at: "2027-06-05T09:00:00Z",
      referee_name: null,
      status: "uncovered",
    },
  ],
};
writeFileSync(
  process.argv[2],
  buildVolunteerPrintHtml(snapshot, {
    day: "",
    post: "",
    includeFinished: false,
    official: true,
  }),
);
