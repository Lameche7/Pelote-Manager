import { useState, type Dispatch, type SetStateAction } from "react";
import type { TournamentPlayWindow } from "../services/tournamentAdminService";
import "./TournamentSlotGrid.css";

const days = [
  "Dimanche",
  "Lundi",
  "Mardi",
  "Mercredi",
  "Jeudi",
  "Vendredi",
  "Samedi",
];
const weekdays = [1, 2, 3, 4, 5];
const allDays = [...weekdays, 6, 0];
const time = (hour: number) => String(hour).padStart(2, "0") + ":00";
const hours = (day: number) =>
  Array.from(
    { length: day === 0 || day === 6 ? 15 : 8 },
    (_, i) => i + (day === 0 || day === 6 ? 9 : 16),
  );

export function supportsHourlyGrid(
  windows: TournamentPlayWindow[],
  duration: number,
) {
  return (
    duration === 60 &&
    windows.every(
      (w) =>
        allDays.includes(w.weekday) &&
        hours(w.weekday).includes(Number(w.opensAt.slice(0, 2))) &&
        w.opensAt === time(Number(w.opensAt.slice(0, 2))) &&
        w.closesAt === time(Number(w.closesAt.slice(0, 2))) &&
        w.closesAt > w.opensAt &&
        w.closesAt <= "24:00",
    )
  );
}

function selected(windows: TournamentPlayWindow[], day: number, hour: number) {
  return windows.some((w) => {
    const sameDay = w.weekday === day;
    const coversHour = w.opensAt <= time(hour) && w.closesAt >= time(hour + 1);
    return sameDay && coversHour;
  });
}

function replaceDay(
  windows: TournamentPlayWindow[],
  day: number,
  chosen: number[],
) {
  const next = windows.filter((w) => w.weekday !== day);
  for (const hour of chosen) {
    const last = next[next.length - 1];
    if (last?.weekday === day && last.closesAt === time(hour)) {
      last.closesAt = time(hour + 1);
    } else {
      next.push({
        weekday: day,
        opensAt: time(hour),
        closesAt: time(hour + 1),
        displayOrder: 0,
      });
    }
  }
  return next
    .sort(
      (a, b) =>
        ((a.weekday + 6) % 7) - ((b.weekday + 6) % 7) ||
        a.opensAt.localeCompare(b.opensAt),
    )
    .map((w, index) => ({ ...w, displayOrder: index }));
}

export function TournamentSlotGrid({
  windows,
  setWindows,
  disabled,
}: {
  windows: TournamentPlayWindow[];
  setWindows: Dispatch<SetStateAction<TournamentPlayWindow[]>>;
  disabled: boolean;
}) {
  const [weekendOpen, setWeekendOpen] = useState<number[]>([]);
  const count = allDays.reduce(
    (sum, day) =>
      sum + hours(day).filter((h) => selected(windows, day, h)).length,
    0,
  );
  const toggle = (day: number, hour: number) =>
    setWindows((current) =>
      replaceDay(
        current,
        day,
        hours(day).filter((h) =>
          h === hour ? !selected(current, day, h) : selected(current, day, h),
        ),
      ),
    );
  const row = (day: number) => (
    <div className="tournament-slot-grid__row" key={day}>
      <strong>{days[day]}</strong>
      <div className="tournament-slot-grid__hours">
        {hours(day).map((hour) => (
          <label key={hour} className="tournament-slot-grid__cell">
            <input
              type="checkbox"
              disabled={disabled}
              checked={selected(windows, day, hour)}
              onChange={() => toggle(day, hour)}
              aria-label={days[day] + " " + time(hour)}
            />
            <span>{hour}h</span>
          </label>
        ))}
      </div>
    </div>
  );
  return (
    <div className="tournament-slot-grid">
      <p>Chaque case correspond à une partie d’une heure.</p>
      <p>Le créneau de 23h se termine à minuit.</p>
      {weekdays.map(row)}
      <div className="tournament-slot-grid__actions">
        <button
          type="button"
          disabled={disabled}
          onClick={() =>
            setWindows((current) =>
              weekdays.reduce(
                (next, day) => replaceDay(next, day, [18, 19, 20, 21]),
                current,
              ),
            )
          }
        >
          Lun.–ven. 18h–22h
        </button>
        <button
          type="button"
          disabled={disabled}
          onClick={() => {
            setWindows([]);
            setWeekendOpen([]);
          }}
        >
          Tout effacer
        </button>
      </div>
      <div className="tournament-slot-grid__weekend">
        {[6, 0].map((day) => {
          const open =
            weekendOpen.includes(day) || windows.some((w) => w.weekday === day);
          return (
            <div key={day}>
              <label>
                <input
                  type="checkbox"
                  checked={open}
                  disabled={disabled}
                  onChange={(event) => {
                    const checked = event.target.checked;
                    setWeekendOpen((current) =>
                      checked
                        ? [...current, day]
                        : current.filter((d) => d !== day),
                    );
                    if (!checked)
                      setWindows((current) => replaceDay(current, day, []));
                  }}
                />
                Proposer des parties le {days[day].toLowerCase()}
              </label>
              {open && row(day)}
            </div>
          );
        })}
      </div>
      <p role="status">{count} créneau(x) par semaine et par terrain.</p>
    </div>
  );
}
