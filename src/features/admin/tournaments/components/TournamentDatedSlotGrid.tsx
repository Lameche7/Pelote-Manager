import { useState } from "react";
import type {
  TournamentPlayWindow,
  TournamentSlotExclusion,
} from "../services/tournamentAdminService";
import "./TournamentSlotGrid.css";

type Phase = TournamentSlotExclusion["phase"];
type Period = { phase: Phase; start: string; end: string };
type Slot = TournamentSlotExclusion;
const dateKey = (date: Date) => date.toISOString().slice(0, 10);
const minute = (value: string) => {
  const [h, m] = value.split(":").map(Number);
  return h * 60 + m;
};
const clock = (value: number) =>
  String(Math.floor(value / 60)).padStart(2, "0") +
  ":" +
  String(value % 60).padStart(2, "0");
const key = (slot: Slot) =>
  [slot.phase, slot.play_date, slot.starts_at].join("|");

export function datedSlots(
  periods: Period[],
  windows: TournamentPlayWindow[],
  duration: number,
): Slot[] {
  if (!Number.isFinite(duration) || duration < 15) return [];
  const result = new Map<string, Slot>();
  for (const period of periods) {
    if (!period.start || !period.end) continue;
    const date = new Date(period.start + "T00:00:00Z");
    const end = new Date(period.end + "T00:00:00Z");
    for (
      let day = 0;
      date <= end && day < 730;
      day++, date.setUTCDate(date.getUTCDate() + 1)
    ) {
      for (const window of windows) {
        if (window.weekday !== date.getUTCDay()) continue;
        for (
          let start = minute(window.opensAt);
          start + duration <= minute(window.closesAt);
          start += duration
        ) {
          const slot = {
            phase: period.phase,
            play_date: dateKey(date),
            starts_at: clock(start),
          };
          result.set(key(slot), slot);
        }
      }
    }
  }
  return [...result.values()].sort((a, b) => key(a).localeCompare(key(b)));
}

const monday = (value: string) => {
  const date = new Date(value + "T00:00:00Z");
  date.setUTCDate(date.getUTCDate() - ((date.getUTCDay() + 6) % 7));
  return dateKey(date);
};
const formatDate = (value: string) =>
  new Date(value + "T00:00:00Z").toLocaleDateString("fr-FR", {
    weekday: "long",
    day: "numeric",
    month: "short",
    timeZone: "UTC",
  });

export function TournamentDatedSlotGrid({
  slots,
  exclusions,
  onChange,
  disabled,
}: {
  slots: Slot[];
  exclusions: Slot[];
  onChange: (value: Slot[]) => void;
  disabled: boolean;
}) {
  const [phase, setPhase] = useState<Phase>("pools");
  const [week, setWeek] = useState(0);
  const excluded = new Set(exclusions.map(key));
  const phaseSlots = slots.filter((slot) => slot.phase === phase);
  const weeks = [...new Set(phaseSlots.map((slot) => monday(slot.play_date)))];
  const index = Math.min(week, Math.max(0, weeks.length - 1));
  const shown = phaseSlots.filter(
    (slot) => monday(slot.play_date) === weeks[index],
  );
  const days = [...new Set(shown.map((slot) => slot.play_date))];
  const change = (group: Slot[], available: boolean) => {
    const keys = new Set(group.map(key));
    const remaining = exclusions.filter((slot) => !keys.has(key(slot)));
    onChange(available ? remaining : [...remaining, ...group]);
  };
  const count = (group: Slot[]) =>
    group.filter((slot) => !excluded.has(key(slot))).length;
  return (
    <div className="tournament-slot-grid">
      <div className="tournament-slot-grid__actions">
        {(["pools", "finals"] as const).map((item) => (
          <button
            key={item}
            type="button"
            aria-pressed={phase === item}
            onClick={() => {
              setPhase(item);
              setWeek(0);
            }}
          >
            {item === "pools" ? "Poules" : "Phases finales"} (
            {count(slots.filter((slot) => slot.phase === item))})
          </button>
        ))}
      </div>
      {weeks.length > 0 ? (
        <>
          <div className="tournament-slot-grid__actions">
            <button
              type="button"
              disabled={index === 0}
              onClick={() => setWeek(index - 1)}
            >
              Précédente
            </button>
            <strong>
              Semaine du {formatDate(weeks[index])} ({index + 1}/{weeks.length})
            </strong>
            <button
              type="button"
              disabled={index === weeks.length - 1}
              onClick={() => setWeek(index + 1)}
            >
              Suivante
            </button>
          </div>
          {days.map((day) => {
            const group = shown.filter((slot) => slot.play_date === day);
            return (
              <div key={day} className="tournament-slot-grid__row">
                <strong>{formatDate(day)}</strong>
                <div className="tournament-slot-grid__hours">
                  {group.map((slot) => (
                    <label
                      key={key(slot)}
                      className="tournament-slot-grid__cell"
                    >
                      <input
                        type="checkbox"
                        disabled={disabled}
                        checked={!excluded.has(key(slot))}
                        onChange={(event) =>
                          change([slot], event.target.checked)
                        }
                        aria-label={formatDate(day) + " " + slot.starts_at}
                      />
                      <span>{slot.starts_at}</span>
                    </label>
                  ))}
                </div>
              </div>
            );
          })}
          <div className="tournament-slot-grid__actions">
            <button
              type="button"
              disabled={disabled}
              onClick={() => change(shown, true)}
            >
              Tout réactiver cette semaine
            </button>
            <button
              type="button"
              disabled={disabled}
              onClick={() => change(shown, false)}
            >
              Tout exclure cette semaine
            </button>
          </div>
          <p role="status">
            {count(shown)} / {shown.length} créneaux proposés cette semaine.
          </p>
        </>
      ) : (
        <p>
          Aucun créneau type dans cette phase. Vérifiez les dates et horaires.
        </p>
      )}
    </div>
  );
}
