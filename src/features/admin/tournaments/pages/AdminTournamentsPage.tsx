import { useEffect, useMemo, useState, type FormEvent } from "react";
import { TournamentRegistrationAccessPanel } from "@/features/admin/tournaments/components/TournamentRegistrationAccessPanel";
import { TournamentAudiencePanel } from "../components/TournamentAudiencePanel";
import { supabase } from "@/infrastructure/supabase/client";
import { TournamentSportingRulesSection } from "@/features/admin/tournaments/components/TournamentSportingRulesSection";
import {
  tournamentAdminService,
  createPlatformTournamentAdminService,
  type TournamentDetail,
  type TournamentDraft,
  type TournamentOptions,
  type TournamentPlayWindow,
  type TournamentSlotMode,
  type TournamentSlotExclusion,
  type TournamentSeries,
  type TournamentSportingRules,
  type TournamentStatus,
  type TournamentSummary,
} from "@/features/admin/tournaments/services/tournamentAdminService";
import {
  TournamentSlotGrid,
  supportsHourlyGrid,
} from "../components/TournamentSlotGrid";
import {
  TournamentDatedSlotGrid,
  datedSlots,
} from "../components/TournamentDatedSlotGrid";
import "./AdminTournamentsPage.css";

const CLUB_TIME_ZONE = "Europe/Paris";

const statusLabels: Record<TournamentStatus, string> = {
  preparation: "Préparation",
  configuration: "Configuration",
  registrations_open: "Inscriptions ouvertes",
  registrations_closed: "Inscriptions fermées",
  pools_generated: "Poules générées",
  pools_validated: "Poules validées",
  planning_generated: "Planning généré",
  planning_published: "Planning publié",
  in_progress: "En cours",
  completed: "Terminé",
  archived: "Archivé",
  cancelled: "Annulé",
};

const lifecycleStatuses: TournamentStatus[] = [
  "preparation",
  "configuration",
  "registrations_open",
  "registrations_closed",
  "pools_generated",
  "pools_validated",
  "planning_generated",
  "planning_published",
  "in_progress",
  "completed",
  "archived",
];

const weekdays = [
  { value: 1, label: "Lundi" },
  { value: 2, label: "Mardi" },
  { value: 3, label: "Mercredi" },
  { value: 4, label: "Jeudi" },
  { value: 5, label: "Vendredi" },
  { value: 6, label: "Samedi" },
  { value: 0, label: "Dimanche" },
];

type TournamentForm = {
  seasonId: string;
  name: string;
  description: string;
  rules: string;
  poolStartsOn: string;
  poolEndsOn: string;
  finalsStartsOn: string;
  finalsEndsOn: string;
  registrationOpensAt: string;
  registrationClosesAt: string;
  registrationFeeEuros: number;
  minimumAvailabilitySlots: number;
  minimumWeekendAvailabilitySlots: number;
  minimumFinalsAvailabilitySlots: number;
  slotDurationMinutes: number;
};

type DateTimeParts = {
  year: number;
  month: number;
  day: number;
  hour: number;
  minute: number;
  second: number;
};

const emptyOptions: TournamentOptions = { seasons: [], resources: [] };

const clubDateTimeFormatter = new Intl.DateTimeFormat("fr-CA", {
  timeZone: CLUB_TIME_ZONE,
  year: "numeric",
  month: "2-digit",
  day: "2-digit",
  hour: "2-digit",
  minute: "2-digit",
  second: "2-digit",
  hourCycle: "h23",
});

const pad = (value: number) => String(value).padStart(2, "0");

const partsAt = (date: Date): DateTimeParts => {
  const parts = Object.fromEntries(
    clubDateTimeFormatter
      .formatToParts(date)
      .filter((part) => part.type !== "literal")
      .map((part) => [part.type, Number(part.value)]),
  );
  return parts as DateTimeParts;
};

const toLocalInput = (value: string) => {
  if (!value) return "";
  const date = new Date(value);
  if (Number.isNaN(date.getTime()))
    throw new Error("Date de tournoi invalide.");
  const parts = partsAt(date);
  return `${parts.year}-${pad(parts.month)}-${pad(parts.day)}T${pad(parts.hour)}:${pad(parts.minute)}`;
};

const toStoredDateTime = (value: string) => {
  const match = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})$/.exec(value);
  if (!match) throw new Error("Date et heure incomplètes.");

  const [, year, month, day, hour, minute] = match.map(Number);
  const wallClockUtc = Date.UTC(year, month - 1, day, hour, minute);
  let instant = wallClockUtc;

  for (let pass = 0; pass < 2; pass += 1) {
    const local = partsAt(new Date(instant));
    const representedAsUtc = Date.UTC(
      local.year,
      local.month - 1,
      local.day,
      local.hour,
      local.minute,
      local.second,
    );
    instant = wallClockUtc - (representedAsUtc - instant);
  }

  const result = new Date(instant);
  if (toLocalInput(result.toISOString()) !== value) {
    throw new Error("Cette heure locale n’existe pas en Europe/Paris.");
  }
  return result.toISOString();
};

const blankForm = (seasonId = ""): TournamentForm => ({
  seasonId,
  name: "",
  description: "",
  rules: "",
  poolStartsOn: "",
  poolEndsOn: "",
  finalsStartsOn: "",
  finalsEndsOn: "",
  registrationOpensAt: "",
  registrationClosesAt: "",
  registrationFeeEuros: 0,
  minimumAvailabilitySlots: 65,
  minimumWeekendAvailabilitySlots: 0,
  minimumFinalsAvailabilitySlots: 35,
  slotDurationMinutes: 60,
});

const blankSportingRules = (): TournamentSportingRules => ({
  tournamentId: "",
  matchFormat: "best_of_three_sets",
  singleGamePoints: 35,
  mainSetPoints: 20,
  decidingSetPoints: 10,
  baseWinPoints: 3,
  baseLossPoints: 1,
  offensiveBonusPoints: 1,
  defensiveBonusPoints: 1,
  offensiveBonusMargin: 10,
  defensiveBonusMargin: 5,
  rankingMode: "points_per_match",
  goalAverageMode: "point_difference_per_match",
  updatedAt: "",
});

const detailToForm = (detail: TournamentDetail): TournamentForm => ({
  seasonId: detail.seasonId,
  name: detail.name,
  description: detail.description,
  rules: detail.rules,
  poolStartsOn: detail.poolStartsOn,
  poolEndsOn: detail.poolEndsOn,
  finalsStartsOn: detail.finalsStartsOn ?? "",
  finalsEndsOn: detail.finalsEndsOn ?? "",
  registrationOpensAt: toLocalInput(detail.registrationOpensAt),
  registrationClosesAt: toLocalInput(detail.registrationClosesAt),
  registrationFeeEuros: detail.registrationFeeCents / 100,
  minimumAvailabilitySlots: detail.minimumAvailabilitySlots,
  minimumWeekendAvailabilitySlots: detail.minimumWeekendAvailabilitySlots,
  minimumFinalsAvailabilitySlots: detail.minimumFinalsAvailabilitySlots,
  slotDurationMinutes: detail.slotDurationMinutes,
});

const toDraft = (form: TournamentForm): TournamentDraft => {
  if (!form.registrationOpensAt || !form.registrationClosesAt) {
    throw new Error(
      "Renseignez les dates d’ouverture et de fermeture des inscriptions.",
    );
  }
  if (!form.poolStartsOn || !form.poolEndsOn) {
    throw new Error("Renseignez les dates de la phase de poules.");
  }
  if (Boolean(form.finalsStartsOn) !== Boolean(form.finalsEndsOn)) {
    throw new Error(
      "Renseignez les deux dates de la phase finale ou laissez les deux champs vides.",
    );
  }
  if (
    !Number.isFinite(form.registrationFeeEuros) ||
    form.registrationFeeEuros < 0
  ) {
    throw new Error("Le tarif d’inscription doit être positif ou nul.");
  }
  if (
    form.minimumAvailabilitySlots < 0 ||
    form.minimumWeekendAvailabilitySlots < 0 ||
    form.minimumWeekendAvailabilitySlots > form.minimumAvailabilitySlots ||
    form.minimumFinalsAvailabilitySlots < 0
  ) {
    throw new Error("Vérifiez les minima de disponibilités.");
  }
  if (form.slotDurationMinutes < 15 || form.slotDurationMinutes > 240) {
    throw new Error(
      "La durée d’un créneau doit être comprise entre 15 et 240 minutes.",
    );
  }

  const finalsStartsOn = form.finalsStartsOn || null;
  const finalsEndsOn = form.finalsEndsOn || null;
  return {
    seasonId: form.seasonId,
    name: form.name,
    description: form.description,
    rules: form.rules,
    startsOn: form.poolStartsOn,
    endsOn: finalsEndsOn ?? form.poolEndsOn,
    poolStartsOn: form.poolStartsOn,
    poolEndsOn: form.poolEndsOn,
    finalsStartsOn,
    finalsEndsOn,
    registrationOpensAt: toStoredDateTime(form.registrationOpensAt),
    registrationClosesAt: toStoredDateTime(form.registrationClosesAt),
    registrationFeeCents: Math.round(form.registrationFeeEuros * 100),
    minimumAvailabilitySlots: form.minimumAvailabilitySlots,
    minimumWeekendAvailabilitySlots: form.minimumWeekendAvailabilitySlots,
    minimumFinalsAvailabilitySlots: form.minimumFinalsAvailabilitySlots,
    slotDurationMinutes: form.slotDurationMinutes,
  };
};

const formatDate = (value: string | null) =>
  value ? new Date(`${value}T12:00:00`).toLocaleDateString("fr-FR") : "—";

const formatDateTime = (value: string) =>
  value
    ? new Date(value).toLocaleString("fr-FR", {
        dateStyle: "short",
        timeStyle: "short",
        timeZone: CLUB_TIME_ZONE,
      })
    : "—";

export function AdminTournamentsPage() {
  return <TournamentManagementPage key="local" />;
}

export function PlatformTournamentsPage({ clubId }: { clubId: string }) {
  return <TournamentManagementPage key={clubId} clubId={clubId} />;
}

function TournamentManagementPage({ clubId }: { clubId?: string }) {
  const platformService = useMemo(
    () => (clubId ? createPlatformTournamentAdminService(clubId) : null),
    [clubId],
  );
  const service = platformService ?? tournamentAdminService;
  const [tournaments, setTournaments] = useState<TournamentSummary[]>([]);
  const [options, setOptions] = useState<TournamentOptions>(emptyOptions);
  const [detail, setDetail] = useState<TournamentDetail | null>(null);
  const [form, setForm] = useState<TournamentForm | null>(null);
  const [resourceIds, setResourceIds] = useState<string[]>([]);
  const [series, setSeries] = useState<TournamentSeries[]>([]);
  const [playWindows, setPlayWindows] = useState<TournamentPlayWindow[]>([]);
  const [slotMode, setSlotMode] = useState<TournamentSlotMode>("type");
  const [slotExclusions, setSlotExclusions] = useState<
    TournamentSlotExclusion[]
  >([]);
  const [sportingRules, setSportingRules] =
    useState<TournamentSportingRules | null>(null);
  const [refereeingEnabled, setRefereeingEnabled] = useState(false);
  const [networkSpecialty, setNetworkSpecialty] = useState("");
  const [creationAudience, setCreationAudience] = useState<
    "external" | "internal"
  >("external");
  const [creationNetworkNotification, setCreationNetworkNotification] =
    useState(true);
  const [creationAccessMode, setCreationAccessMode] = useState<
    "free" | "locked" | "temporary"
  >("free");
  const [creationAccessCode, setCreationAccessCode] = useState("");
  const [creationPublicAt, setCreationPublicAt] = useState("");
  const [createdDraftId, setCreatedDraftId] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");

  const loadList = async () => {
    setTournaments(await service.list());
    window.dispatchEvent(new Event("pilotoki:tournament-navigation-changed"));
  };

  const openTournament = async (id: string) => {
    setSaving(true);
    setError("");
    try {
      const [loaded, loadedSportingRules, loadedRefereeingEnabled] =
        await Promise.all([
          service.get(id),
          service.getSportingRules(id),
          service.getRefereeingEnabled(id),
        ]);
      setDetail(loaded);
      setForm(detailToForm(loaded));
      setResourceIds(loaded.resources.map((resource) => resource.id));
      setSeries(loaded.series);
      setPlayWindows(loaded.playWindows);
      setSlotMode(loaded.slotMode);
      setSlotExclusions(loaded.slotExclusions);
      setSportingRules(loadedSportingRules);
      setRefereeingEnabled(loadedRefereeingEnabled);
      if (platformService) {
        setNetworkSpecialty(await platformService.getNetworkSpecialty(id));
      } else {
        const { data: networkProfile } = await supabase
          .from("network_tournament_profiles")
          .select("specialty")
          .eq("tournament_id", id)
          .maybeSingle();
        setNetworkSpecialty(networkProfile?.specialty ?? "");
      }
    } catch (openError) {
      setError(
        openError instanceof Error
          ? openError.message
          : "Chargement impossible.",
      );
    } finally {
      setSaving(false);
    }
  };

  useEffect(() => {
    Promise.all([service.list(), service.getOptions()])
      .then(([items, loadedOptions]) => {
        setTournaments(items);
        setOptions(loadedOptions);
      })
      .catch((loadError: unknown) =>
        setError(
          loadError instanceof Error
            ? loadError.message
            : "Chargement impossible.",
        ),
      )
      .finally(() => setLoading(false));
  }, [service]);

  const activeSeasonId = useMemo(
    () =>
      options.seasons.find((season) => season.isActive)?.id ??
      options.seasons[0]?.id ??
      "",
    [options.seasons],
  );

  const editable =
    detail === null ||
    [
      "preparation",
      "configuration",
      "registrations_open",
      "registrations_closed",
    ].includes(detail.status);

  const registrationFeeEditable =
    detail === null || ["preparation", "configuration"].includes(detail.status);

  const sportingRulesEditable =
    detail !== null &&
    [
      "preparation",
      "configuration",
      "registrations_open",
      "registrations_closed",
      "pools_generated",
    ].includes(detail.status);

  const registrationWindowIsOpen = detail
    ? new Date(detail.registrationOpensAt) <= new Date() &&
      new Date(detail.registrationClosesAt) > new Date()
    : false;

  const beginCreate = () => {
    setCreationAudience("external");
    setCreationNetworkNotification(true);
    setCreationAccessMode("free");
    setCreationAccessCode("");
    setCreationPublicAt("");
    setCreatedDraftId(null);
    setDetail(null);
    setForm(blankForm(activeSeasonId));
    setResourceIds([]);
    setSeries([]);
    setPlayWindows([]);
    setSlotMode("type");
    setSlotExclusions([]);
    setSportingRules(blankSportingRules());
    setRefereeingEnabled(false);
    setNetworkSpecialty("");
    setError("");
    setMessage("");
  };

  const closeEditor = () => {
    setDetail(null);
    setForm(null);
    setResourceIds([]);
    setSeries([]);
    setPlayWindows([]);
    setSlotMode("type");
    setSlotExclusions([]);
    setSportingRules(null);
    setRefereeingEnabled(false);
    setError("");
    setMessage("");
  };

  const globalSupported = !detail || detail.slotGlobalSupported;
  const calendarSlots = form
    ? datedSlots(
        [
          { phase: "pools", start: form.poolStartsOn, end: form.poolEndsOn },
          {
            phase: "finals",
            start: form.finalsStartsOn,
            end: form.finalsEndsOn,
          },
        ],
        playWindows,
        form.slotDurationMinutes,
      )
    : [];
  const exclusionKey = (slot: TournamentSlotExclusion) =>
    [slot.phase, slot.play_date, slot.starts_at].join("|");
  const calendarKeys = new Set(calendarSlots.map(exclusionKey));
  const activeExclusions =
    slotMode === "global"
      ? slotExclusions.filter((slot) => calendarKeys.has(exclusionKey(slot)))
      : [];
  const slotConfiguration = globalSupported
    ? { slotMode, slotExclusions: activeExclusions }
    : {};

  const excludedKeys = new Set(activeExclusions.map(exclusionKey));
  const offeredSlots = calendarSlots.filter(
    (slot) => !excludedKeys.has(exclusionKey(slot)),
  );
  const poolCount = offeredSlots.filter(
    (slot) => slot.phase === "pools",
  ).length;
  const weekendCount = offeredSlots.filter((slot) => {
    const day = new Date(slot.play_date + "T00:00:00Z").getUTCDay();
    return slot.phase === "pools" && (day === 0 || day === 6);
  }).length;
  const finalsCount = offeredSlots.filter(
    (slot) => slot.phase === "finals",
  ).length;
  const minimumError =
    form &&
    globalSupported &&
    slotMode === "global" &&
    (poolCount < form.minimumAvailabilitySlots ||
      weekendCount < form.minimumWeekendAvailabilitySlots ||
      finalsCount < form.minimumFinalsAvailabilitySlots)
      ? "Le nombre de créneaux proposés est inférieur aux minimums demandés."
      : "";
  const scheduleRules =
    slotMode === "global"
      ? [
          "Planning personnalisé par date : seules les disponibilités affichées dans le formulaire d’inscription sont proposées.",
          `Créneaux proposés : ${poolCount} en poules (dont ${weekendCount} le week-end), ${finalsCount} en phases finales.`,
          ...activeExclusions.map(
            (slot) =>
              `• Exclusion ${slot.phase === "pools" ? "poules" : "finales"} : ${slot.play_date} à ${slot.starts_at}.`,
          ),
        ]
      : [];

  const scheduleBlock = [
    "[Calendrier des disponibilités — Pilotoki]",
    slotMode === "global"
      ? "Planning global personnalisé."
      : "Semaine type répétée sur les périodes du tournoi.",
    ...playWindows.map(
      (w) =>
        `• ${weekdays.find((d) => d.value === w.weekday)?.label ?? ""} : ${w.opensAt}–${w.closesAt}.`,
    ),
    ...scheduleRules,
    "[Fin du calendrier des disponibilités]",
  ].join("\n");

  const refreshScheduleRules = (rules: string) => {
    const marker =
      /\[Calendrier des disponibilités — Pilotoki\][\s\S]*?\[Fin du calendrier des disponibilités\]/;
    return marker.test(rules)
      ? rules.replace(marker, () => scheduleBlock)
      : [rules.trim(), scheduleBlock].filter(Boolean).join("\n\n");
  };

  const generatedRules = form
    ? [
        `RÈGLEMENT — ${form.name.trim() || "Tournoi"}`,
        "1. Inscriptions",
        creationAudience === "internal"
          ? "Tournoi interne : les deux joueurs doivent être licenciés au club organisateur."
          : "Tournoi externe : ouvert aux joueurs extérieurs au club.",
        `Inscriptions du ${form.registrationOpensAt.replace("T", " ")} au ${form.registrationClosesAt.replace("T", " ")} (heure de Paris).`,
        `Tarif par équipe : ${form.registrationFeeEuros.toLocaleString("fr-FR", { style: "currency", currency: "EUR" })}.`,
        creationAccessMode === "temporary"
          ? `Accès prioritaire sur code jusqu’au ${creationPublicAt.replace("T", " ")} (heure de Paris).`
          : creationAccessMode === "locked"
            ? "Inscription sur code d’accès."
            : "Inscriptions libres, sous réserve des conditions d’éligibilité.",
        "",
        "2. Organisation et disponibilités",
        `Poules : du ${form.poolStartsOn} au ${form.poolEndsOn}.`,
        form.finalsStartsOn && form.finalsEndsOn
          ? `Phase finale : du ${form.finalsStartsOn} au ${form.finalsEndsOn}.`
          : "",
        `Créneaux : ${form.slotDurationMinutes} minutes. Minimum poules : ${form.minimumAvailabilitySlots}, dont ${form.minimumWeekendAvailabilitySlots} le week-end.`,
        `Minimum phase finale : ${form.minimumFinalsAvailabilitySlots} créneaux.`,
        `Terrains : ${options.resources
          .filter((r) => resourceIds.includes(r.id))
          .map((r) => r.name)
          .join(", ")}.`,
        ...series
          .filter((s) => s.enabled && s.name.trim())
          .map((s) => `• ${s.name} : ${s.capacity} équipes maximum.`),
        scheduleBlock,
        "",
        "3. Format des parties et classement",
        ...(sportingRules
          ? [
              sportingRules.matchFormat === "best_of_three_sets"
                ? `Deux manches gagnantes de ${sportingRules.mainSetPoints} points ; manche décisive de ${sportingRules.decidingSetPoints} points.`
                : `Une partie en ${sportingRules.singleGamePoints} points.`,
              sportingRules.matchFormat === "best_of_three_sets"
                ? `Barème : victoire 2–0 = ${sportingRules.baseWinPoints + sportingRules.offensiveBonusPoints} pts ; victoire 2–1 = ${sportingRules.baseWinPoints} pts ; défaite 1–2 = ${sportingRules.baseLossPoints + sportingRules.defensiveBonusPoints} pts ; défaite 0–2 = ${sportingRules.baseLossPoints} pts.`
                : `Barème : victoire ${sportingRules.baseWinPoints} pts, bonus offensif +${sportingRules.offensiveBonusPoints} si écart ≥ ${sportingRules.offensiveBonusMargin} ; défaite ${sportingRules.baseLossPoints} pts, bonus défensif +${sportingRules.defensiveBonusPoints} si écart ≤ ${sportingRules.defensiveBonusMargin}.`,
              sportingRules.rankingMode === "points_per_match"
                ? "Classement : points de classement par partie."
                : "Classement : total des points de classement.",
              sportingRules.goalAverageMode === "point_difference_per_match"
                ? "Goal-average : différence de points par partie."
                : "Goal-average : différence totale de points.",
            ]
          : []),
      ].join("\n")
    : "";

  const submitGeneral = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    if (!form) return;
    if (!detail && minimumError) {
      setError(minimumError);
      return;
    }
    setSaving(true);
    setError("");
    setMessage("");
    try {
      const draft = toDraft(
        detail
          ? form
          : {
              ...form,
              rules: [
                generatedRules,
                form.rules.trim()
                  ? `4. Dispositions complémentaires\n${form.rules.trim()}`
                  : "",
              ]
                .filter(Boolean)
                .join("\n\n"),
            },
      );
      if (detail) {
        await service.update(detail.id, draft);
        await openTournament(detail.id);
        setMessage("Les paramètres du tournoi ont été enregistrés.");
      } else {
        if (!sportingRules) {
          throw new Error("Configurez les règles sportives du tournoi.");
        }
        if (resourceIds.length === 0) {
          throw new Error("Sélectionnez au moins un terrain.");
        }
        const activeSeries = series.filter((item) => item.enabled);
        if (
          activeSeries.length === 0 ||
          activeSeries.some((item) => !item.name.trim() || item.capacity <= 0)
        ) {
          throw new Error(
            "Configurez au moins une série active avec un nom et une capacité positive.",
          );
        }
        if (
          playWindows.length === 0 ||
          playWindows.some(
            (item) =>
              !item.opensAt || !item.closesAt || item.opensAt >= item.closesAt,
          )
        ) {
          throw new Error("Configurez au moins une plage horaire valide.");
        }
        const publicAt =
          creationAccessMode === "temporary"
            ? toStoredDateTime(creationPublicAt)
            : null;
        if (
          creationAccessMode !== "free" &&
          (creationAccessCode.trim().length < 8 ||
            new TextEncoder().encode(creationAccessCode.trim()).length > 72)
        ) {
          throw new Error(
            "Le code doit contenir au moins 8 caractères et au plus 72 octets.",
          );
        }
        if (
          publicAt &&
          (new Date(publicAt) <= new Date() ||
            new Date(publicAt) <= new Date(draft.registrationOpensAt) ||
            new Date(publicAt) >= new Date(draft.registrationClosesAt))
        ) {
          throw new Error(
            "L’ouverture publique doit se situer pendant la période d’inscription et dans le futur.",
          );
        }
        const id = createdDraftId ?? (await service.create(draft));
        setCreatedDraftId(id);
        window.dispatchEvent(
          new Event("pilotoki:tournament-navigation-changed"),
        );
        if (createdDraftId) await service.update(id, draft);
        const { error: audienceError } = await supabase.rpc(
          "admin_set_tournament_audience",
          {
            target_tournament_id: id,
            target_audience: creationAudience,
            target_network_notification: platformService
              ? creationNetworkNotification
              : null,
          },
        );
        if (audienceError) {
          throw new Error(
            "Le réglage du type de tournoi a échoué. Réessayez avant de poursuivre.",
          );
        }
        // Persist access before the sporting configuration can make registration open.
        const { error: accessError } = await supabase.rpc(
          "admin_set_tournament_registration_access",
          {
            target_tournament_id: id,
            access_mode: creationAccessMode,
            access_code:
              creationAccessMode === "free" ? null : creationAccessCode.trim(),
            public_at: publicAt,
          },
        );
        if (accessError) {
          throw new Error(
            "Le tournoi est enregistré en préparation, mais le réglage d’accès a échoué. Réessayez avant de poursuivre.",
          );
        }
        await service.saveSportingRules(id, sportingRules);
        await service.saveConfiguration(id, {
          resourceIds,
          series,
          playWindows,
          ...slotConfiguration,
        });
        await loadList();
        await openTournament(id);
        setCreationAccessCode("");
        setCreatedDraftId(null);
        setMessage(
          "Tournoi créé avec ses règles sportives, terrains, séries et horaires.",
        );
      }
      await loadList();
    } catch (saveError) {
      setError(
        saveError instanceof Error
          ? saveError.message
          : "Enregistrement impossible.",
      );
    } finally {
      setSaving(false);
    }
  };

  const saveConfiguration = async () => {
    if (!detail) return;
    if (minimumError) {
      setError(minimumError);
      return;
    }
    setSaving(true);
    setError("");
    setMessage("");
    try {
      await service.saveConfiguration(detail.id, {
        resourceIds,
        series,
        playWindows,
        ...slotConfiguration,
      });
      await openTournament(detail.id);
      await loadList();
      setMessage("Configuration sportive enregistrée.");
    } catch (saveError) {
      setError(
        saveError instanceof Error
          ? saveError.message
          : "Enregistrement impossible.",
      );
    } finally {
      setSaving(false);
    }
  };

  const saveSportingRules = async () => {
    if (!detail || !sportingRules) return;
    setSaving(true);
    setError("");
    setMessage("");
    try {
      await service.saveSportingRules(detail.id, sportingRules);
      setSportingRules(await service.getSportingRules(detail.id));
      setMessage("Les règles sportives ont été enregistrées.");
    } catch (saveError) {
      setError(
        saveError instanceof Error
          ? saveError.message
          : "Enregistrement impossible.",
      );
    } finally {
      setSaving(false);
    }
  };

  const closeRegistrations = (tournamentId: string, name: string) => {
    if (
      window.confirm(
        `Clôturer maintenant les inscriptions de « ${name} » ? Les nouvelles inscriptions seront bloquées. Les équipes déjà inscrites et leurs paiements sont conservés.`,
      )
    ) {
      void transition(
        "registrations_closed",
        "Les inscriptions sont clôturées.",
        tournamentId,
      );
    }
  };

  const reopenRegistrations = (tournamentId: string, name: string) => {
    if (window.confirm(`Rouvrir les inscriptions de « ${name} » ?`)) {
      void transition(
        "registrations_open",
        "Les inscriptions sont de nouveau ouvertes.",
        tournamentId,
      );
    }
  };

  const transition = async (
    status: TournamentStatus,
    success: string,
    tournamentId = detail?.id,
  ) => {
    if (!tournamentId) return;
    setSaving(true);
    setError("");
    setMessage("");
    try {
      await service.transition(tournamentId, status);
      if (detail?.id === tournamentId) await openTournament(tournamentId);
      await loadList();
      setMessage(success);
    } catch (transitionError) {
      setError(
        transitionError instanceof Error
          ? transitionError.message
          : "Changement d’état impossible.",
      );
    } finally {
      setSaving(false);
    }
  };

  if (loading) {
    return (
      <section className="admin-page tournaments-page">
        <p role="status">Chargement du moteur Tournois…</p>
      </section>
    );
  }

  return (
    <section className="admin-page tournaments-page">
      <header className="admin-page__header tournaments-heading">
        <div>
          <p className="admin-page__eyebrow">Administration</p>
          <h1>Tournois</h1>
          <p className="admin-page__lead">
            Préparez les poules et la phase finale. La configuration reste
            ajustable jusqu’à la génération des poules, avec contrôle des
            inscriptions déjà enregistrées.
          </p>
        </div>
        <button
          className="tournaments-primary"
          type="button"
          onClick={beginCreate}
        >
          Créer un tournoi
        </button>
      </header>

      {error && (
        <p className="tournaments-alert tournaments-alert--error" role="alert">
          {error}
        </p>
      )}
      {message && (
        <p className="tournaments-alert" role="status">
          {message}
        </p>
      )}

      <div className="admin-card tournaments-overview">
        <div>
          <strong>{tournaments.length}</strong>
          <span>tournoi{tournaments.length > 1 ? "s" : ""}</span>
        </div>
        <p>
          Les disponibilités sont désormais distinguées entre phase de poules et
          phase finale pour préparer le Pool Engine puis le Planning Engine.
        </p>
      </div>

      {tournaments.length === 0 ? (
        <div className="admin-card tournaments-empty">
          <h2>Aucun tournoi pour le moment</h2>
          <p>
            Créez le premier tournoi pour démarrer son parcours de préparation.
          </p>
          <button type="button" onClick={beginCreate}>
            Créer le premier tournoi
          </button>
        </div>
      ) : (
        <div className="tournaments-grid" aria-label="Liste des tournois">
          {tournaments.map((tournament) => (
            <article className="admin-card tournament-card" key={tournament.id}>
              <header>
                <div>
                  <span
                    className={`tournament-status tournament-status--${tournament.status}`}
                  >
                    {statusLabels[tournament.status]}
                  </span>
                  <h2>{tournament.name}</h2>
                  <small>{tournament.seasonName}</small>
                </div>
                <button
                  type="button"
                  disabled={saving}
                  onClick={() => void openTournament(tournament.id)}
                >
                  Ouvrir
                </button>
              </header>
              <dl>
                <div>
                  <dt>Poules</dt>
                  <dd>
                    {formatDate(tournament.poolStartsOn)} →{" "}
                    {formatDate(tournament.poolEndsOn)}
                  </dd>
                </div>
                <div>
                  <dt>Phase finale</dt>
                  <dd>
                    {tournament.finalsStartsOn
                      ? `${formatDate(tournament.finalsStartsOn)} → ${formatDate(tournament.finalsEndsOn)}`
                      : "Non planifiée"}
                  </dd>
                </div>
                <div>
                  <dt>Séries</dt>
                  <dd>{tournament.seriesCount}</dd>
                </div>
                <div>
                  <dt>Terrains</dt>
                  <dd>{tournament.resourceCount}</dd>
                </div>
              </dl>
              <p>
                Inscriptions : {formatDateTime(tournament.registrationOpensAt)}{" "}
                → {formatDateTime(tournament.registrationClosesAt)}
              </p>
              {tournament.status === "registrations_open" && (
                <button
                  type="button"
                  disabled={saving}
                  onClick={() =>
                    closeRegistrations(tournament.id, tournament.name)
                  }
                >
                  Clôturer les inscriptions maintenant
                </button>
              )}
              {tournament.status === "registrations_closed" &&
                Date.parse(tournament.registrationOpensAt) <= Date.now() &&
                Date.parse(tournament.registrationClosesAt) > Date.now() && (
                  <button
                    type="button"
                    disabled={saving}
                    onClick={() =>
                      reopenRegistrations(tournament.id, tournament.name)
                    }
                  >
                    Rouvrir les inscriptions
                  </button>
                )}
            </article>
          ))}
        </div>
      )}

      {form && (
        <div className="tournament-editor" role="dialog" aria-modal="true">
          <div className="tournament-editor__backdrop" onClick={closeEditor} />
          <div className="tournament-editor__panel">
            <header className="tournament-editor__header">
              <div>
                <p className="admin-page__eyebrow">
                  {detail ? statusLabels[detail.status] : "Nouveau tournoi"}
                </p>
                <h2>{detail?.name || "Créer un tournoi"}</h2>
                {detail && <small>Fuseau : {detail.timezone}</small>}
              </div>
              <button type="button" onClick={closeEditor} aria-label="Fermer">
                ×
              </button>
            </header>

            {detail &&
              ["registrations_open", "registrations_closed"].includes(
                detail.status,
              ) && (
                <p className="tournaments-alert">
                  Les paramètres restent modifiables. Toute modification qui
                  supprimerait un créneau déjà choisi ou rendrait une série trop
                  petite sera automatiquement refusée. Le tarif d’inscription
                  est désormais verrouillé.
                </p>
              )}

            {detail && (
              <TournamentAudiencePanel
                key={detail.id}
                tournamentId={detail.id}
              />
            )}

            {detail && (
              <TournamentRegistrationAccessPanel
                key={detail.id}
                tournamentId={detail.id}
                toLocalInput={toLocalInput}
                toStoredDateTime={toStoredDateTime}
              />
            )}

            {detail && (
              <section className="admin-card" style={{ padding: 16 }}>
                <h3>Visibilité dans Pilotoki Network</h3>
                <label>
                  Spécialité du tournoi
                  <select
                    value={networkSpecialty}
                    onChange={(event) =>
                      setNetworkSpecialty(event.target.value)
                    }
                  >
                    <option value="">À préciser</option>
                    <option value="Trinquet">Trinquet</option>
                    <option value="Mur à gauche">Mur à gauche</option>
                    <option value="Fronton">Fronton</option>
                    <option value="Place libre">Place libre</option>
                    <option value="Autre">Autre</option>
                  </select>
                </label>
                <button
                  type="button"
                  disabled={saving}
                  onClick={async () => {
                    setSaving(true);
                    try {
                      if (platformService) {
                        await platformService.setNetworkSpecialty(
                          detail.id,
                          networkSpecialty,
                        );
                      } else {
                        const { error: metadataError } = await supabase
                          .from("network_tournament_profiles")
                          .upsert(
                            {
                              tournament_id: detail.id,
                              specialty: networkSpecialty || null,
                            },
                            { onConflict: "tournament_id" },
                          );
                        if (metadataError) throw metadataError;
                      }
                      setMessage("Spécialité publiée sur Pilotoki Network.");
                    } catch (problem) {
                      setError(
                        problem &&
                          typeof problem === "object" &&
                          "message" in problem
                          ? String(problem.message)
                          : "Enregistrement de la spécialité impossible.",
                      );
                    } finally {
                      setSaving(false);
                    }
                  }}
                >
                  Enregistrer la spécialité
                </button>
              </section>
            )}

            <form
              id="tournament-general-form"
              className="tournament-form"
              onSubmit={submitGeneral}
            >
              <section>
                <h3>1. Informations & inscriptions</h3>
                <div className="tournament-form__grid">
                  <label>
                    Nom du tournoi
                    <input
                      required
                      disabled={!editable || saving}
                      value={form.name}
                      onChange={(event) =>
                        setForm({ ...form, name: event.target.value })
                      }
                    />
                  </label>
                  <label>
                    Saison
                    <select
                      required
                      disabled={!editable || saving}
                      value={form.seasonId}
                      onChange={(event) =>
                        setForm({ ...form, seasonId: event.target.value })
                      }
                    >
                      <option value="">Choisir une saison</option>
                      {options.seasons.map((season) => (
                        <option key={season.id} value={season.id}>
                          {season.name}
                          {season.isActive ? " · Active" : ""}
                        </option>
                      ))}
                    </select>
                  </label>
                  <label>
                    Ouverture des inscriptions
                    <input
                      required
                      type="datetime-local"
                      disabled={!editable || saving}
                      value={form.registrationOpensAt}
                      onChange={(event) =>
                        setForm({
                          ...form,
                          registrationOpensAt: event.target.value,
                        })
                      }
                    />
                  </label>
                  <label>
                    Fermeture des inscriptions
                    <input
                      required
                      type="datetime-local"
                      disabled={!editable || saving}
                      value={form.registrationClosesAt}
                      onChange={(event) =>
                        setForm({
                          ...form,
                          registrationClosesAt: event.target.value,
                        })
                      }
                    />
                  </label>
                  <label>
                    Tarif d’inscription par équipe (€)
                    <input
                      required
                      type="number"
                      min="0"
                      step="0.01"
                      disabled={!registrationFeeEditable || saving}
                      value={form.registrationFeeEuros}
                      onChange={(event) =>
                        setForm({
                          ...form,
                          registrationFeeEuros: Number(event.target.value),
                        })
                      }
                    />
                  </label>
                </div>
                {!detail && (
                  <section>
                    <h4>Type de tournoi et communication</h4>
                    <div className="tournament-form__grid">
                      <label>
                        Type de tournoi
                        <select
                          value={creationAudience}
                          disabled={saving}
                          onChange={(event) =>
                            setCreationAudience(
                              event.target.value as "external" | "internal",
                            )
                          }
                        >
                          <option value="external">Tournoi externe</option>
                          <option value="internal">Tournoi interne</option>
                        </select>
                      </label>
                      {creationAudience === "external" && platformService && (
                        <label>
                          <input
                            type="checkbox"
                            checked={creationNetworkNotification}
                            disabled={saving}
                            onChange={(event) =>
                              setCreationNetworkNotification(
                                event.target.checked,
                              )
                            }
                          />
                          Notifier tout le réseau Pilotoki
                        </label>
                      )}
                    </div>
                    <small>
                      {creationAudience === "internal"
                        ? "Inscriptions et notifications réservées aux licenciés du club."
                        : "Inscriptions ouvertes aux joueurs extérieurs. Diffusion réseau activée par défaut."}
                    </small>
                    <h4>Accès aux inscriptions</h4>
                    <div className="tournament-form__grid">
                      <label>
                        Mode d’inscription
                        <select
                          value={creationAccessMode}
                          disabled={saving}
                          onChange={(event) =>
                            setCreationAccessMode(
                              event.target.value as
                                "free" | "locked" | "temporary",
                            )
                          }
                        >
                          <option value="free">Inscriptions libres</option>
                          <option value="locked">Code obligatoire</option>
                          <option value="temporary">
                            Priorité temporaire sur code
                          </option>
                        </select>
                      </label>
                      {creationAccessMode !== "free" && (
                        <label>
                          Code d’accès
                          <input
                            required
                            minLength={8}
                            maxLength={72}
                            autoComplete="off"
                            disabled={saving}
                            value={creationAccessCode}
                            onChange={(event) =>
                              setCreationAccessCode(event.target.value)
                            }
                          />
                          <small>
                            Conservez le code avant de créer le tournoi.
                          </small>
                        </label>
                      )}
                      {creationAccessMode === "temporary" && (
                        <label>
                          Ouverture à tous (heure de Paris)
                          <input
                            required
                            type="datetime-local"
                            disabled={saving}
                            value={creationPublicAt}
                            onChange={(event) =>
                              setCreationPublicAt(event.target.value)
                            }
                          />
                        </label>
                      )}
                    </div>
                  </section>
                )}
                <label>
                  Description
                  <textarea
                    rows={3}
                    disabled={!editable || saving}
                    value={form.description}
                    onChange={(event) =>
                      setForm({ ...form, description: event.target.value })
                    }
                  />
                </label>
              </section>

              <section>
                <h3>2. Phases & créneaux</h3>
                <p>
                  Les minima des poules et de la phase finale sont configurables
                  séparément.
                </p>
                <div className="tournament-form__grid">
                  <label>
                    Début des poules
                    <input
                      required
                      type="date"
                      disabled={!editable || saving}
                      value={form.poolStartsOn}
                      onChange={(event) =>
                        setForm({ ...form, poolStartsOn: event.target.value })
                      }
                    />
                  </label>
                  <label>
                    Fin des poules
                    <input
                      required
                      type="date"
                      disabled={!editable || saving}
                      value={form.poolEndsOn}
                      onChange={(event) =>
                        setForm({ ...form, poolEndsOn: event.target.value })
                      }
                    />
                  </label>
                  <label>
                    Début de la phase finale
                    <input
                      type="date"
                      disabled={!editable || saving}
                      value={form.finalsStartsOn}
                      onChange={(event) =>
                        setForm({ ...form, finalsStartsOn: event.target.value })
                      }
                    />
                  </label>
                  <label>
                    Fin de la phase finale
                    <input
                      type="date"
                      disabled={!editable || saving}
                      value={form.finalsEndsOn}
                      onChange={(event) =>
                        setForm({ ...form, finalsEndsOn: event.target.value })
                      }
                    />
                  </label>
                  <label>
                    Durée d’un créneau (minutes)
                    <input
                      required
                      type="number"
                      min="15"
                      max="240"
                      step="15"
                      disabled={!editable || saving}
                      value={form.slotDurationMinutes}
                      onChange={(event) =>
                        setForm({
                          ...form,
                          slotDurationMinutes: Number(event.target.value),
                        })
                      }
                    />
                  </label>
                  <label>
                    Minimum de créneaux — poules
                    <input
                      required
                      type="number"
                      min="0"
                      disabled={!editable || saving}
                      value={form.minimumAvailabilitySlots}
                      onChange={(event) =>
                        setForm({
                          ...form,
                          minimumAvailabilitySlots: Number(event.target.value),
                        })
                      }
                    />
                  </label>
                  <label>
                    Minimum week-end — poules
                    <input
                      required
                      type="number"
                      min="0"
                      disabled={!editable || saving}
                      value={form.minimumWeekendAvailabilitySlots}
                      onChange={(event) =>
                        setForm({
                          ...form,
                          minimumWeekendAvailabilitySlots: Number(
                            event.target.value,
                          ),
                        })
                      }
                    />
                  </label>
                  <label>
                    Minimum de créneaux — phase finale
                    <input
                      required
                      type="number"
                      min="0"
                      disabled={!editable || saving}
                      value={form.minimumFinalsAvailabilitySlots}
                      onChange={(event) =>
                        setForm({
                          ...form,
                          minimumFinalsAvailabilitySlots: Number(
                            event.target.value,
                          ),
                        })
                      }
                    />
                  </label>
                </div>
                {editable && detail && (
                  <button
                    className="tournaments-primary"
                    type="submit"
                    disabled={saving}
                  >
                    Enregistrer les paramètres
                  </button>
                )}
              </section>

              {!detail && sportingRules && (
                <TournamentSportingRulesSection
                  rules={sportingRules}
                  disabled={saving}
                  onChange={setSportingRules}
                  showSaveButton={false}
                />
              )}
            </form>

            {detail && (
              <section className="admin-card tournament-refereeing-setting">
                <div>
                  <h3>Arbitrage des parties</h3>
                  <p>
                    Lorsque l’arbitrage est activé, les parties programmées de
                    ce tournoi pourront être proposées aux arbitres du club.
                  </p>
                </div>
                <label className="tournament-refereeing-toggle">
                  <input
                    type="checkbox"
                    role="switch"
                    checked={refereeingEnabled}
                    disabled={saving}
                    onChange={async (event) => {
                      const next = event.target.checked;
                      setSaving(true);
                      setError("");
                      setMessage("");
                      try {
                        await service.setRefereeingEnabled(detail.id, next);
                        setRefereeingEnabled(next);
                        setMessage(
                          next
                            ? "Arbitrage activé pour ce tournoi."
                            : "Arbitrage désactivé pour ce tournoi.",
                        );
                      } catch (toggleError) {
                        setError(
                          toggleError instanceof Error
                            ? toggleError.message
                            : "Modification impossible.",
                        );
                      } finally {
                        setSaving(false);
                      }
                    }}
                  />
                  <span>{refereeingEnabled ? "Activé" : "Désactivé"}</span>
                </label>
              </section>
            )}

            {detail && sportingRules && (
              <TournamentSportingRulesSection
                rules={sportingRules}
                disabled={!sportingRulesEditable || saving}
                onChange={setSportingRules}
                onSave={() => void saveSportingRules()}
              />
            )}

            <section className="tournament-config">
              <header>
                <div>
                  <h3>4. Terrains</h3>
                  <p>
                    Sélectionnez les ressources que le Planning Engine pourra
                    utiliser.
                  </p>
                </div>
              </header>
              <div className="tournament-resource-list">
                {options.resources.map((resource) => (
                  <label key={resource.id}>
                    <input
                      type="checkbox"
                      disabled={!editable || saving}
                      checked={resourceIds.includes(resource.id)}
                      onChange={(event) =>
                        setResourceIds((current) =>
                          event.target.checked
                            ? [...current, resource.id]
                            : current.filter((id) => id !== resource.id),
                        )
                      }
                    />
                    <span>{resource.name}</span>
                  </label>
                ))}
              </div>
            </section>

            <section className="tournament-config">
              <header>
                <div>
                  <h3>5. Séries & capacités</h3>
                  <p>
                    La capacité peut évoluer pendant les inscriptions mais
                    jamais sous le nombre d’équipes déjà inscrites.
                  </p>
                </div>
                {editable && (
                  <button
                    type="button"
                    disabled={saving}
                    onClick={() =>
                      setSeries((current) => [
                        ...current,
                        {
                          name: "",
                          capacity: 16,
                          enabled: true,
                          displayOrder: current.length,
                        },
                      ])
                    }
                  >
                    + Ajouter une série
                  </button>
                )}
              </header>
              <div className="tournament-repeat-list">
                {series.map((item, index) => (
                  <div
                    className="tournament-repeat-row"
                    key={item.id ?? `series-${index}`}
                  >
                    <input
                      aria-label={`Nom série ${index + 1}`}
                      placeholder="Ex. 1ère Série"
                      disabled={!editable || saving}
                      value={item.name}
                      onChange={(event) =>
                        setSeries((current) =>
                          current.map((seriesItem, itemIndex) =>
                            itemIndex === index
                              ? { ...seriesItem, name: event.target.value }
                              : seriesItem,
                          ),
                        )
                      }
                    />
                    <label>
                      Capacité
                      <input
                        type="number"
                        min="0"
                        disabled={!editable || saving}
                        value={item.capacity}
                        onChange={(event) =>
                          setSeries((current) =>
                            current.map((seriesItem, itemIndex) =>
                              itemIndex === index
                                ? {
                                    ...seriesItem,
                                    capacity: Number(event.target.value),
                                  }
                                : seriesItem,
                            ),
                          )
                        }
                      />
                    </label>
                    <label className="tournament-check">
                      <input
                        type="checkbox"
                        disabled={!editable || saving}
                        checked={item.enabled}
                        onChange={(event) =>
                          setSeries((current) =>
                            current.map((seriesItem, itemIndex) =>
                              itemIndex === index
                                ? {
                                    ...seriesItem,
                                    enabled: event.target.checked,
                                  }
                                : seriesItem,
                            ),
                          )
                        }
                      />
                      Active
                    </label>
                    {editable && (
                      <button
                        type="button"
                        disabled={saving}
                        onClick={() =>
                          setSeries((current) =>
                            current.filter(
                              (_, itemIndex) => itemIndex !== index,
                            ),
                          )
                        }
                      >
                        Retirer
                      </button>
                    )}
                  </div>
                ))}
                {series.length === 0 && <p>Aucune série configurée.</p>}
              </div>
            </section>

            {globalSupported && (
              <section className="tournament-config">
                <h3>Mode de disponibilité</h3>
                <div className="tournament-slot-grid__actions">
                  <button
                    type="button"
                    aria-pressed={slotMode === "type"}
                    disabled={!editable || saving}
                    onClick={() => setSlotMode("type")}
                  >
                    Semaine type
                  </button>
                  <button
                    type="button"
                    aria-pressed={slotMode === "global"}
                    disabled={!editable || saving}
                    onClick={() => setSlotMode("global")}
                  >
                    Planning global
                  </button>
                </div>
                <p>
                  {slotMode === "global"
                    ? "Définissez la semaine type ci-dessous, puis ajustez chaque semaine réelle."
                    : "Les mêmes créneaux seront proposés chaque semaine. Enregistrer ce mode supprime les exceptions datées."}
                </p>
              </section>
            )}

            {supportsHourlyGrid(playWindows, form.slotDurationMinutes) ? (
              <section className="tournament-config">
                <h3>6. Horaires des créneaux</h3>
                <p>
                  Sélectionnez les heures de début des parties. Ces créneaux
                  sont appliqués aux poules et aux phases finales. Une réduction
                  supprimant un créneau déjà choisi sera refusée.
                </p>
                <TournamentSlotGrid
                  key={detail?.id ?? "new"}
                  windows={playWindows}
                  setWindows={setPlayWindows}
                  disabled={!editable || saving}
                />
              </section>
            ) : (
              <section className="tournament-config">
                <header>
                  <div>
                    <h3>6. Horaires des créneaux</h3>
                    <p>
                      Ces plages sont appliquées aux dates de poules et aux
                      dates de phase finale. Une réduction qui supprimerait un
                      créneau déjà choisi sera refusée.
                    </p>
                  </div>
                  {editable && (
                    <button
                      type="button"
                      disabled={saving}
                      onClick={() =>
                        setPlayWindows((current) => [
                          ...current,
                          {
                            weekday: 1,
                            opensAt: "18:00",
                            closesAt: "22:00",
                            displayOrder: current.length,
                          },
                        ])
                      }
                    >
                      + Ajouter une plage
                    </button>
                  )}
                </header>
                <div className="tournament-repeat-list">
                  {playWindows.map((item, index) => (
                    <div
                      className="tournament-repeat-row tournament-repeat-row--window"
                      key={item.id ?? `window-${index}`}
                    >
                      <select
                        aria-label={`Jour plage ${index + 1}`}
                        disabled={!editable || saving}
                        value={item.weekday}
                        onChange={(event) =>
                          setPlayWindows((current) =>
                            current.map((windowItem, itemIndex) =>
                              itemIndex === index
                                ? {
                                    ...windowItem,
                                    weekday: Number(event.target.value),
                                  }
                                : windowItem,
                            ),
                          )
                        }
                      >
                        {weekdays.map((weekday) => (
                          <option key={weekday.value} value={weekday.value}>
                            {weekday.label}
                          </option>
                        ))}
                      </select>
                      <label>
                        Début
                        <input
                          type="time"
                          disabled={!editable || saving}
                          value={item.opensAt}
                          onChange={(event) =>
                            setPlayWindows((current) =>
                              current.map((windowItem, itemIndex) =>
                                itemIndex === index
                                  ? {
                                      ...windowItem,
                                      opensAt: event.target.value,
                                    }
                                  : windowItem,
                              ),
                            )
                          }
                        />
                      </label>
                      <label>
                        Fin
                        <input
                          type="time"
                          disabled={!editable || saving}
                          value={item.closesAt}
                          onChange={(event) =>
                            setPlayWindows((current) =>
                              current.map((windowItem, itemIndex) =>
                                itemIndex === index
                                  ? {
                                      ...windowItem,
                                      closesAt: event.target.value,
                                    }
                                  : windowItem,
                              ),
                            )
                          }
                        />
                      </label>
                      {editable && (
                        <button
                          type="button"
                          disabled={saving}
                          onClick={() =>
                            setPlayWindows((current) =>
                              current.filter(
                                (_, itemIndex) => itemIndex !== index,
                              ),
                            )
                          }
                        >
                          Retirer
                        </button>
                      )}
                    </div>
                  ))}
                  {playWindows.length === 0 && (
                    <p>Aucune plage horaire configurée.</p>
                  )}
                </div>
              </section>
            )}

            {globalSupported && slotMode === "global" && (
              <section className="tournament-config">
                <h3>Personnalisation du planning global</h3>
                <TournamentDatedSlotGrid
                  key={detail?.id ?? "new"}
                  slots={calendarSlots}
                  exclusions={activeExclusions}
                  onChange={setSlotExclusions}
                  disabled={!editable || saving}
                />
                <p>
                  Poules : {poolCount} / {form.minimumAvailabilitySlots} minimum
                  ; week-end : {weekendCount} /{" "}
                  {form.minimumWeekendAvailabilitySlots} minimum ; finales :{" "}
                  {finalsCount} / {form.minimumFinalsAvailabilitySlots} minimum.
                </p>
                {minimumError && <p role="alert">{minimumError}</p>}
              </section>
            )}

            <section className="tournament-config">
              <h3>7. Règlement du tournoi</h3>
              {!detail && (
                <>
                  <p>
                    Le règlement est actualisé automatiquement à partir des
                    paramètres ci-dessus. Ajoutez vos dispositions particulières
                    dans le champ suivant.
                  </p>
                  <pre
                    style={{
                      whiteSpace: "pre-wrap",
                      overflowWrap: "anywhere",
                      fontFamily: "inherit",
                    }}
                  >
                    {generatedRules}
                  </pre>
                </>
              )}
              <label>
                {detail ? "Règlement publié" : "Dispositions complémentaires"}
                <textarea
                  rows={detail ? 14 : 6}
                  disabled={!editable || saving}
                  value={form.rules}
                  onChange={(event) =>
                    setForm({ ...form, rules: event.target.value })
                  }
                />
              </label>
              {detail && editable && globalSupported && (
                <div>
                  <p>
                    Après avoir enregistré les horaires, actualisez le bloc
                    calendrier du règlement. Le reste du texte est conservé.
                    Pour un ancien règlement, vérifiez les horaires historiques
                    éventuellement présents dans le texte.
                  </p>
                  <button
                    type="button"
                    disabled={saving}
                    onClick={() =>
                      setForm({
                        ...form,
                        rules: refreshScheduleRules(form.rules),
                      })
                    }
                  >
                    Actualiser le calendrier du règlement
                  </button>
                </div>
              )}
              {detail && editable && (
                <button
                  className="tournaments-primary"
                  type="submit"
                  form="tournament-general-form"
                  disabled={saving}
                >
                  Enregistrer le règlement
                </button>
              )}
            </section>

            {detail && editable && (
              <div className="tournament-config-save">
                <button
                  className="tournaments-primary"
                  type="button"
                  disabled={saving}
                  onClick={() => void saveConfiguration()}
                >
                  Enregistrer terrains, séries et horaires
                </button>
              </div>
            )}

            {!detail && (
              <div className="tournament-config-save">
                <button
                  className="tournaments-primary"
                  type="submit"
                  form="tournament-general-form"
                  disabled={saving}
                >
                  Créer le tournoi
                </button>
              </div>
            )}

            {detail && (
              <section className="tournament-lifecycle">
                <h3>7. Cycle du tournoi</h3>
                <div className="tournament-progress">
                  {lifecycleStatuses.map((status) => (
                    <span
                      className={detail.status === status ? "is-current" : ""}
                      key={status}
                    >
                      {statusLabels[status]}
                    </span>
                  ))}
                </div>

                <div className="tournament-lifecycle__actions">
                  {detail.status === "preparation" && (
                    <button
                      className="tournaments-primary"
                      type="button"
                      disabled={saving}
                      onClick={() =>
                        void transition(
                          "configuration",
                          "Configuration validée. Le tournoi a été annoncé aux licenciés et est prêt pour les inscriptions.",
                        )
                      }
                    >
                      Valider la configuration
                    </button>
                  )}
                  {detail.status === "configuration" && (
                    <>
                      <p>
                        Les inscriptions s’ouvriront automatiquement le{" "}
                        <strong>
                          {formatDateTime(detail.registrationOpensAt)}
                        </strong>
                        . Une seconde notification sera envoyée aux licenciés à
                        l’ouverture.
                      </p>
                      <button
                        type="button"
                        disabled={saving || !registrationWindowIsOpen}
                        onClick={() =>
                          void transition(
                            "registrations_open",
                            "Les inscriptions sont ouvertes et les licenciés ont été notifiés.",
                          )
                        }
                      >
                        Ouvrir les inscriptions maintenant
                      </button>
                    </>
                  )}
                  {detail.status === "registrations_open" && (
                    <button
                      type="button"
                      disabled={saving}
                      onClick={() =>
                        closeRegistrations(detail.id, detail.name)
                      }
                    >
                      Clôturer les inscriptions maintenant
                    </button>
                  )}
                  {detail.status === "registrations_closed" && (
                    <>
                      <p>
                        Les paramètres restent ajustables jusqu’à la génération
                        des poules. Prochaine étape : Pool Engine.
                      </p>
                      {registrationWindowIsOpen ? (
                        <button
                          type="button"
                          disabled={saving}
                          onClick={() =>
                            reopenRegistrations(detail.id, detail.name)
                          }
                        >
                          Rouvrir les inscriptions
                        </button>
                      ) : (
                        <p>
                          Pour rouvrir les inscriptions, prolongez d’abord la date
                          de clôture et enregistrez les paramètres.
                        </p>
                      )}
                    </>
                  )}
                  {[
                    "preparation",
                    "configuration",
                    "registrations_open",
                    "registrations_closed",
                  ].includes(detail.status) && (
                    <button
                      className="tournament-danger"
                      type="button"
                      disabled={saving}
                      onClick={() => {
                        if (
                          window.confirm(
                            "Annuler ce tournoi ? Les données resteront conservées dans l’historique.",
                          )
                        ) {
                          void transition(
                            "cancelled",
                            "Le tournoi a été annulé.",
                          );
                        }
                      }}
                    >
                      Annuler le tournoi
                    </button>
                  )}
                </div>
              </section>
            )}
          </div>
        </div>
      )}
    </section>
  );
}
