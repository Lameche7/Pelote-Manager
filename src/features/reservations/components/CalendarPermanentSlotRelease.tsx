import { useState } from "react";
import { adminPermanentSlotService } from "@/features/admin/reservations/services/adminPermanentSlotService";
import {
  formatTime,
  type CalendarSlot,
} from "@/features/reservations/domain/calendar";

type Props = {
  slot: CalendarSlot;
  calendarSlots: CalendarSlot[];
  timezone: string;
  onReleased: () => Promise<void>;
};

export function CalendarPermanentSlotRelease({
  slot,
  calendarSlots,
  timezone,
  onReleased,
}: Props) {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const dateFormatter = new Intl.DateTimeFormat("fr-FR", {
    dateStyle: "full",
    timeZone: timezone,
  });
  const date = dateFormatter.format(new Date(slot.startsAt));
  const dayOccurrences = calendarSlots
    .filter(
      (candidate) =>
        candidate.status === "occupied" &&
        candidate.occupationType === "permanent_slot" &&
        candidate.resourceId === slot.resourceId &&
        candidate.bookedByName === slot.bookedByName &&
        dateFormatter.format(new Date(candidate.startsAt)) === date &&
        new Date(candidate.startsAt).getTime() > Date.now(),
    )
    .sort((a, b) => a.startsAt.localeCompare(b.startsAt));

  async function release(occurrences: CalendarSlot[]) {
    if (busy) return;
    const times = occurrences
      .map(
        (item) =>
          `${formatTime(item.startsAt, timezone)} – ${formatTime(item.endsAt, timezone)}`,
      )
      .join(", ");
    if (
      !window.confirm(
        `Libérer « ${slot.bookedByName} » le ${date} : ${times} ?\nSeule cette date sera libérée. Les prochaines occurrences resteront réservées.`,
      )
    )
      return;

    setBusy(true);
    setError("");
    try {
      await adminPermanentSlotService.releaseCalendarOccurrences(
        slot,
        occurrences,
      );
      await onReleased();
    } catch (cause) {
      setError(
        cause instanceof Error ? cause.message : "Libération impossible.",
      );
    } finally {
      setBusy(false);
    }
  }

  if (
    slot.status !== "occupied" ||
    slot.occupationType !== "permanent_slot" ||
    !slot.bookedByName ||
    new Date(slot.startsAt).getTime() <= Date.now()
  )
    return null;

  return (
    <>
      <button
        className="reservation-slot-actions__button"
        type="button"
        disabled={busy}
        onClick={() => void release([slot])}
      >
        {busy ? "Libération…" : "Libérer ce créneau pour cette date"}
      </button>
      {dayOccurrences.length > 1 && (
        <button
          className="reservation-slot-actions__button"
          type="button"
          disabled={busy}
          onClick={() => void release(dayOccurrences)}
        >
          Libérer les {dayOccurrences.length} créneaux « {slot.bookedByName} »
          de cette journée
        </button>
      )}
      <p>Les créneaux permanents des autres dates restent inchangés.</p>
      {error && <p role="alert">{error}</p>}
    </>
  );
}
