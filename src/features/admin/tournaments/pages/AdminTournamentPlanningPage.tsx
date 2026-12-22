import {
  useEffect,
  useMemo,
  useRef,
  useState,
  type CSSProperties,
  type MouseEvent,
} from "react";
import { Link, useLocation } from "react-router-dom";
import { ROUTES } from "@/shared/config/routes";
import { useAuth } from "@/shared/hooks/useAuth";
import { PlanningGlobalOverview } from "../components/PlanningGlobalOverview";
import {
  Printer,
  CalendarDays,
  AlertTriangle,
  CheckCircle2,
  ListChecks,
  WandSparkles,
  Save,
  LockOpen,
} from "lucide-react";
import {
  adminTournamentPlanningService,
  type TournamentPlanningSeries,
  type TournamentPlanningWorkspace,
} from "@/features/admin/tournaments/services/adminTournamentPlanningService";
import {
  createPlatformTournamentAdminService,
  tournamentAdminService,
  type TournamentSummary,
} from "@/features/admin/tournaments/services/tournamentAdminService";
import {
  addDaysIso,
  buildMonthGridDays,
  buildTournamentWeeks,
  buildWeekDays,
  firstDayOfMonthIso,
  isIsoDateBetween,
  shiftMonthIso,
} from "@/features/tournaments/domain/planningCalendar";
import {
  evaluatePlanningAssignments,
  validatePlanning,
  type PlanningProposal,
  type PlanningAssignment,
  type PlanningMatch,
  type PlanningSlot,
} from "@/features/tournaments/domain/planningEngine";
import {
  adminTournamentRescheduleService,
  type AdminTournamentRescheduleRequest,
} from "@/features/admin/tournaments/services/adminTournamentRescheduleService";
import {
  tournamentResultsAdminService,
  type AdminTournamentResultsWorkspace,
} from "@/features/admin/tournaments/services/tournamentResultsAdminService";
import {
  applyLabMoveOption,
  listLabMoveOptions,
} from "@/features/tournaments/domain/planningLab";
import {
  draftKey,
  operationalConstraints,
  effectivePoolEnd,
  restorePlanningDraft,
  serializePlanningDraft,
} from "@/features/tournaments/domain/operationalPlanning";
import "./AdminTournamentPlanningPage.css";

const statusLabels: Record<string, string> = {
  pools_validated: "Poules validées",
  planning_generated: "Planning généré",
};

const editablePlanningStatuses = new Set([
  "pools_validated",
  "planning_generated",
]);

type CalendarView = "day" | "week" | "month" | "tournament";
type PlanningPanel = "calendar" | "missing" | "diagnostics" | "colors";

type ScheduledCalendarRow = {
  assignment: PlanningAssignment;
  match: PlanningMatch;
  slot: PlanningSlot;
  series: TournamentPlanningSeries | undefined;
};

const slotAvailabilityKey = (slot: {
  date: string;
  startsAt: string;
  endsAt: string;
}) => `${slot.date}|${slot.startsAt}|${slot.endsAt}`;

const formatTime = (value: string) => value.slice(0, 5);

const formatDate = (value: string) =>
  new Intl.DateTimeFormat("fr-FR", {
    weekday: "short",
    day: "2-digit",
    month: "2-digit",
  }).format(new Date(`${value}T12:00:00`));

const formatDateLong = (value: string) =>
  new Intl.DateTimeFormat("fr-FR", {
    weekday: "long",
    day: "numeric",
    month: "long",
  }).format(new Date(`${value}T12:00:00`));

const formatMonth = (value: string) =>
  new Intl.DateTimeFormat("fr-FR", {
    month: "long",
    year: "numeric",
  }).format(new Date(`${value}T12:00:00`));

const signature = (assignments: PlanningAssignment[]) =>
  JSON.stringify(
    [...assignments]
      .sort((left, right) => left.matchId.localeCompare(right.matchId))
      .map((assignment) => [assignment.matchId, assignment.slotId]),
  );

const eventStyle = (color: string): CSSProperties =>
  ({
    "--planning-event-color": /^#[0-9a-f]{6}$/i.test(color) ? color : "#2563EB",
  }) as CSSProperties;

export function AdminTournamentPlanningPage({
  scopedClubId,
}: {
  scopedClubId?: string;
} = {}) {
  const location = useLocation();
  const { user } = useAuth();
  const [draftStored, setDraftStored] = useState(false);
  const [optimizing, setOptimizing] = useState(false);
  const workerRef = useRef<Worker | null>(null);
  useEffect(() => () => workerRef.current?.terminate(), []);
  const [globalView, setGlobalView] = useState(false);
  const confirmNavigation = (event: MouseEvent<HTMLAnchorElement>) => {
    if (
      ((dirty && !draftStored) || colorsDirty) &&
      !window.confirm(
        "Les modifications ne sont pas enregistrées. Quitter cet écran ?",
      )
    )
      event.preventDefault();
  };
  const routeWithClub = (
    path: string,
    matchId?: string,
    tournamentId?: string,
  ) => {
    const query = new URLSearchParams();
    const club = new URLSearchParams(location.search).get("club");
    if (club) query.set("club", club);
    if (matchId) query.set("match", matchId);
    if (tournamentId) query.set("tournoi", tournamentId);
    return path + (query.size ? "?" + query.toString() : "");
  };
  const tournamentService = useMemo(
    () =>
      scopedClubId
        ? createPlatformTournamentAdminService(scopedClubId)
        : tournamentAdminService,
    [scopedClubId],
  );
  const [tournaments, setTournaments] = useState<TournamentSummary[]>([]);
  const [printWorkspaces, setPrintWorkspaces] = useState<
    AdminTournamentResultsWorkspace[]
  >([]);
  const [selectedId, setSelectedId] = useState("");
  const [workspace, setWorkspace] =
    useState<TournamentPlanningWorkspace | null>(null);
  const [assignments, setAssignments] = useState<PlanningAssignment[]>([]);
  const [savedAssignments, setSavedAssignments] = useState<
    PlanningAssignment[]
  >([]);
  const [qualityScore, setQualityScore] = useState<number | null>(null);
  const [distributionRate, setDistributionRate] = useState<number | null>(null);
  const [diagnostics, setDiagnostics] = useState<string[]>([]);
  const [manualEdit, setManualEdit] = useState(false);
  const [calendarView, setCalendarView] = useState<CalendarView>(() =>
    typeof window !== "undefined" &&
    window.matchMedia("(max-width: 760px)").matches
      ? "day"
      : "week",
  );
  const [panel, setPanel] = useState<PlanningPanel>("calendar");
  const [matchSearch, setMatchSearch] = useState("");
  const [onlyImpossible, setOnlyImpossible] = useState(false);
  const [anchorDate, setAnchorDate] = useState("");
  const [seriesFilter, setSeriesFilter] = useState("all");
  const [resourceFilter, setResourceFilter] = useState("all");
  const [selectedMatchId, setSelectedMatchId] = useState<string | null>(null);
  const [seriesColors, setSeriesColors] = useState<Record<string, string>>({});
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [poolDeadlines, setPoolDeadlines] = useState<Record<string, string>>(
    {},
  );
  const [savingColors, setSavingColors] = useState(false);
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");
  const [printing, setPrinting] = useState(false);

  const storageKey = (id: string) =>
    user ? draftKey(user.id, scopedClubId ?? "local", id) : null;
  const readDraft = (loaded: TournamentPlanningWorkspace) => {
    const key = storageKey(loaded.tournament.id);
    try {
      return restorePlanningDraft(
        loaded,
        key ? localStorage.getItem(key) : null,
      );
    } catch {
      return { assignments: loaded.planning, stale: false };
    }
  };
  const writeDraft = (
    loaded: TournamentPlanningWorkspace,
    next: PlanningAssignment[],
  ) => {
    const key = storageKey(loaded.tournament.id);
    if (!key) return false;
    try {
      if (signature(next) === signature(loaded.planning))
        localStorage.removeItem(key);
      else localStorage.setItem(key, serializePlanningDraft(loaded, next));
      return true;
    } catch {
      return false;
    }
  };
  const hydrate = (
    loaded: TournamentPlanningWorkspace,
    restoreLocalDraft = true,
  ) => {
    const restored = restoreLocalDraft
      ? readDraft(loaded)
      : { assignments: loaded.planning, stale: false };
    setWorkspace(loaded);
    setAssignments(restored.assignments);
    setSavedAssignments(loaded.planning);
    const restoredDraft =
      signature(restored.assignments) !== signature(loaded.planning);
    setDraftStored(restoredDraft);
    if (restored.stale)
      setError(
        "Le brouillon précédent ne correspond plus aux données du tournoi. Le planning officiel a été conservé.",
      );
    else if (restoredDraft) setMessage("Brouillon retrouvé sur cet appareil.");
    setQualityScore(null);
    setDistributionRate(null);
    setDiagnostics([]);
    setManualEdit(restoredDraft);
    setSelectedMatchId(null);
    setPanel("calendar");
    setMatchSearch("");
    setOnlyImpossible(false);
    setAnchorDate(loaded.tournament.poolStartsOn || loaded.tournament.startsOn);
    setPoolDeadlines(
      Object.fromEntries(
        loaded.series.map((series) => [
          series.id,
          series.poolEndsOnOverride ?? "",
        ]),
      ),
    );
    setSeriesColors(
      Object.fromEntries(
        loaded.series.map((series) => [series.id, series.color]),
      ),
    );
  };

  const loadWorkspace = async (tournamentId: string) => {
    await adminTournamentPlanningService.prepare(tournamentId, scopedClubId);
    const loaded = await adminTournamentPlanningService.get(
      tournamentId,
      scopedClubId,
    );
    hydrate(loaded);
  };

  useEffect(() => {
    let active = true;
    Promise.all([
      tournamentService.list(),
      tournamentResultsAdminService.getWorkspace(scopedClubId),
    ])
      .then(async ([items, printable]) => {
        if (!active) return;
        setPrintWorkspaces(printable);
        if (!active) return;
        const eligible = items.filter((item) =>
          editablePlanningStatuses.has(item.status),
        );
        setTournaments(eligible);
        const preferred =
          eligible.find((item) => item.status === "planning_generated") ??
          eligible[0];
        if (!preferred) {
          setMessage(
            "Aucun tournoi n’est encore prêt pour le Planning Engine. Validez d’abord les poules.",
          );
          return;
        }
        setSelectedId(preferred.id);
        await adminTournamentPlanningService.prepare(
          preferred.id,
          scopedClubId,
        );
        const loaded = await adminTournamentPlanningService.get(
          preferred.id,
          scopedClubId,
        );
        if (active) hydrate(loaded);
      })
      .catch((loadError: unknown) => {
        if (active) {
          setError(
            loadError instanceof Error
              ? loadError.message
              : "Impossible de charger le planning.",
          );
        }
      })
      .finally(() => {
        if (active) setLoading(false);
      });
    return () => {
      active = false;
    };
  }, [tournamentService, scopedClubId, user?.id]);

  const selectedPrintWorkspace = useMemo(
    () => printWorkspaces.find((item) => item.id === selectedId) ?? null,
    [printWorkspaces, selectedId],
  );
  const selectableTournaments = useMemo(() => {
    const byId = new Map(tournaments.map((item) => [item.id, item]));
    printWorkspaces.forEach((item) => {
      if (!byId.has(item.id)) {
        byId.set(item.id, {
          id: item.id,
          name: item.name,
          status: item.status as TournamentSummary["status"],
        } as TournamentSummary);
      }
    });
    return [...byId.values()];
  }, [printWorkspaces, tournaments]);

  const teamById = useMemo(
    () => new Map((workspace?.teams ?? []).map((team) => [team.id, team])),
    [workspace?.teams],
  );
  const matchById = useMemo(
    () => new Map((workspace?.matches ?? []).map((match) => [match.id, match])),
    [workspace?.matches],
  );
  const slotById = useMemo(
    () => new Map((workspace?.slots ?? []).map((slot) => [slot.id, slot])),
    [workspace?.slots],
  );
  const seriesById = useMemo(
    () =>
      new Map((workspace?.series ?? []).map((series) => [series.id, series])),
    [workspace?.series],
  );
  const availabilityByTeam = useMemo(
    () =>
      new Map(
        (workspace?.availability ?? []).map((team) => [
          team.teamId,
          new Set(team.slots.map(slotAvailabilityKey)),
        ]),
      ),
    [workspace?.availability],
  );

  const dirty = signature(assignments) !== signature(savedAssignments);
  const complete =
    (workspace?.matches.length ?? 0) > 0 &&
    assignments.length === workspace?.matches.length;
  const colorsDirty =
    workspace?.series.some(
      (series) => seriesColors[series.id] !== series.color,
    ) ?? false;

  const deadlinesDirty =
    workspace?.series.some(
      (series) =>
        (poolDeadlines[series.id] ?? "") !== (series.poolEndsOnOverride ?? ""),
    ) ?? false;
  const maxPoolDeadline = workspace
    ? workspace.tournament.finalsEndsOn
      ? [
          addDaysIso(workspace.tournament.finalsEndsOn, -1),
          workspace.tournament.endsOn,
        ].sort()[0]
      : workspace.tournament.endsOn
    : "";
  const currentConstraints = useMemo(
    () => (workspace ? operationalConstraints([workspace]) : null),
    [workspace],
  );
  const compatibleSlots = (match: PlanningMatch): PlanningSlot[] => {
    if (!workspace) return [];
    const teamA = availabilityByTeam.get(match.teamAId) ?? new Set<string>();
    const teamB = availabilityByTeam.get(match.teamBId) ?? new Set<string>();
    return workspace.slots
      .filter((slot) => {
        const key = slotAvailabilityKey(slot);
        const deadline = effectivePoolEnd(workspace, match.seriesId);
        return (
          (!deadline || slot.date <= deadline) &&
          !!currentConstraints?.allowedSlotIdsByMatch
            .get(match.id)
            ?.has(slot.id) &&
          teamA.has(key) &&
          teamB.has(key)
        );
      })
      .sort((left, right) =>
        `${left.date}|${left.startsAt}|${left.resourceName}`.localeCompare(
          `${right.date}|${right.startsAt}|${right.resourceName}`,
        ),
      );
  };

  const scheduledRows = useMemo<ScheduledCalendarRow[]>(
    () =>
      assignments
        .map((assignment) => {
          const match = matchById.get(assignment.matchId);
          const slot = slotById.get(assignment.slotId);
          if (!match || !slot) return null;
          return {
            assignment,
            match,
            slot,
            series: seriesById.get(match.seriesId),
          };
        })
        .filter((row): row is ScheduledCalendarRow => row !== null)
        .sort((left, right) =>
          `${left.slot.date}|${left.slot.startsAt}|${left.slot.resourceName}`.localeCompare(
            `${right.slot.date}|${right.slot.startsAt}|${right.slot.resourceName}`,
          ),
        ),
    [assignments, matchById, seriesById, slotById],
  );

  const visibleRows = useMemo(
    () =>
      scheduledRows.filter(
        (row) =>
          (seriesFilter === "all" || row.match.seriesId === seriesFilter) &&
          (resourceFilter === "all" || row.slot.resourceId === resourceFilter),
      ),
    [resourceFilter, scheduledRows, seriesFilter],
  );

  const weekDays = useMemo(
    () => (anchorDate ? buildWeekDays(anchorDate) : []),
    [anchorDate],
  );
  const monthDays = useMemo(
    () => (anchorDate ? buildMonthGridDays(anchorDate) : []),
    [anchorDate],
  );
  const tournamentWeeks = useMemo(
    () =>
      workspace
        ? buildTournamentWeeks(
            workspace.tournament.startsOn,
            workspace.tournament.endsOn,
          )
        : [],
    [workspace],
  );

  const weekTimes = useMemo(() => {
    if (!workspace || weekDays.length === 0) return [];
    const dates = new Set(weekDays);
    return [
      ...new Set(
        workspace.slots
          .filter((slot) => dates.has(slot.date))
          .map((slot) => slot.startsAt),
      ),
    ].sort();
  }, [weekDays, workspace]);

  const weekCellSlots = useMemo(() => {
    const cells = new Map<string, PlanningSlot[]>();
    for (const slot of workspace?.slots ?? []) {
      if (resourceFilter !== "all" && slot.resourceId !== resourceFilter)
        continue;
      const key = `${slot.date}|${slot.startsAt}`;
      const items = cells.get(key) ?? [];
      items.push(slot);
      cells.set(key, items);
    }
    return cells;
  }, [workspace, resourceFilter]);

  const selectedMatch = selectedMatchId
    ? (matchById.get(selectedMatchId) ?? null)
    : null;
  const selectedAssignment = selectedMatch
    ? assignments.find((assignment) => assignment.matchId === selectedMatch.id)
    : undefined;
  const selectedSlot = selectedAssignment
    ? slotById.get(selectedAssignment.slotId)
    : undefined;

  const teamName = (teamId: string) => teamById.get(teamId)?.label ?? "Équipe";
  const seriesColor = (seriesId: string) =>
    seriesColors[seriesId] ?? seriesById.get(seriesId)?.color ?? "#2563EB";

  const chooseTournament = async (id: string) => {
    if (!id) return;
    if (id === selectedId) {
      setGlobalView(false);
      setPanel("calendar");
      return;
    }
    if (
      ((dirty && !draftStored) || colorsDirty) &&
      !window.confirm(
        "Les modifications non enregistrées de ce tournoi seront perdues. Continuer ?",
      )
    )
      return;
    setGlobalView(false);
    setPanel("calendar");
    setSelectedId(id);
    setWorkspace(null);
    setAssignments([]);
    setSavedAssignments([]);
    setDraftStored(false);
    setSelectedMatchId(null);
    setSeriesColors({});
    setError("");
    setMessage("");
    const engineTournament = tournaments.some((item) => item.id === id);
    if (!engineTournament) {
      setWorkspace(null);
      setAssignments([]);
      setSavedAssignments([]);
      setLoading(false);
      setMessage(
        "Planning existant chargé en lecture seule. Vous pouvez l’imprimer.",
      );
      return;
    }
    setLoading(true);
    try {
      await loadWorkspace(id);
      setSeriesFilter("all");
      setResourceFilter("all");
    } catch (loadError) {
      setWorkspace(null);
      setAssignments([]);
      setSavedAssignments([]);
      setError(
        loadError instanceof Error
          ? loadError.message
          : "Impossible de charger le planning.",
      );
    } finally {
      setLoading(false);
    }
  };

  const printPlanning = async () => {
    const printable = selectedPrintWorkspace;
    if (!printable) {
      setError("Aucun planning publié n’est disponible pour ce tournoi.");
      return;
    }

    setPrinting(true);
    setError("");
    try {
      const requests = await adminTournamentRescheduleService.list(
        printable.id,
        scopedClubId,
      );
      const activeRequests = requests.filter(
        (request) =>
          request.status === "pending" || request.status === "approved",
      );
      const requestsByMatch = new Map<
        string,
        AdminTournamentRescheduleRequest[]
      >();
      activeRequests.forEach((request) => {
        requestsByMatch.set(request.matchId, [
          ...(requestsByMatch.get(request.matchId) ?? []),
          request,
        ]);
      });

      const date = (value: string) => {
        const [year, month, day] = value.split("-");
        return year && month && day ? `${day}/${month}/${year}` : value;
      };
      const reportLabel = (request: AdminTournamentRescheduleRequest) => {
        const target = `${date(request.target.playDate)} ${request.target.startsAt}`;
        return `${request.proposalKind === "swap" ? "Échange" : "Report"} → ${target}`;
      };
      const matches = [...printable.matches].sort((a, b) =>
        `${a.playDate}|${a.startsAt}|${a.resourceName}`.localeCompare(
          `${b.playDate}|${b.startsAt}|${b.resourceName}`,
        ),
      );

      const pdfText = (value: string) =>
        value
          .replace(/[–—]/g, "-")
          .replace(/[‘’]/g, "'")
          .replace(/œ/g, "oe")
          .replace(/Œ/g, "OE")
          .replace(/…/g, "...")
          .replace(/→/g, "->")
          .replace(/·/g, "-")
          .normalize("NFC")
          .replace(/[^\x20-\xFF]/g, "")
          .replace(/\\/g, "\\\\")
          .replace(/\(/g, "\\(")
          .replace(/\)/g, "\\)");
      const line = (x: number, y: number, size: number, value: string) =>
        `BT /F1 ${size} Tf ${x} ${y} Td (${pdfText(value)}) Tj ET\n`;
      const fittedLine = (
        x: number,
        y: number,
        width: number,
        value: string,
        preferredSize = 5.8,
        minimumSize = 4.1,
      ) => {
        const estimatedWidth = (text: string, size: number) =>
          [...text].reduce((sum, character) => {
            if (" ilI.,'".includes(character)) return sum + size * 0.25;
            if ("MW@%".includes(character)) return sum + size * 0.8;
            return sum + size * 0.5;
          }, 0);
        const available = Math.max(4, width - 4);
        const naturalWidth = estimatedWidth(value, preferredSize);
        const size =
          naturalWidth <= available
            ? preferredSize
            : Math.max(minimumSize, preferredSize * (available / naturalWidth));
        return line(x, y, size, value);
      };

      const pageWidth = 842;
      const pageHeight = 595;
      const left = 22;
      const top = 555;
      const rowHeight = 12;
      const rowsPerPage = 39;
      const widths = [83, 62, 35, 135, 42, 42, 135, 264];
      const headers = [
        "Créneau",
        "Série",
        "Poule",
        "Équipe 1",
        "Score 1",
        "Score 2",
        "Équipe 2",
        "Report en cours",
      ];
      const pages: string[] = [];

      for (
        let pageStart = 0;
        pageStart < matches.length;
        pageStart += rowsPerPage
      ) {
        const pageMatches = matches.slice(pageStart, pageStart + rowsPerPage);
        let stream = "";
        stream += line(
          left,
          top + 14,
          11,
          `${printable.name} - Planning des rencontres`,
        );
        const stamp = new Intl.DateTimeFormat("fr-FR", {
          dateStyle: "short",
          timeStyle: "short",
        }).format(new Date());
        stream += line(
          left,
          top + 2,
          6.5,
          `PDF généré le ${stamp} · ${matches.length} rencontre(s) · ${activeRequests.length} report(s) en cours`,
        );

        let x = left;
        stream += "0.31 0.51 0.74 rg\n";
        stream += `${left} ${top - 14} ${widths.reduce((sum, width) => sum + width, 0)} ${rowHeight} re f\n`;
        headers.forEach((header, index) => {
          stream += "1 1 1 rg\n";
          stream += line(x + 2, top - 10, 6.2, header);
          x += widths[index];
        });

        pageMatches.forEach((match, rowIndex) => {
          const y = top - 14 - (rowIndex + 1) * rowHeight;
          const shade =
            rowIndex % 2 === 0 ? "0.86 0.90 0.95" : "0.72 0.80 0.89";
          stream += `${shade} rg\n${left} ${y} ${widths.reduce((sum, width) => sum + width, 0)} ${rowHeight} re f\n`;
          const reports = requestsByMatch.get(match.id) ?? [];
          const score = match.result?.score.sets ?? [];
          const values = [
            `${date(match.playDate)} ${match.startsAt}`,
            match.seriesName,
            match.phase === "pools"
              ? String(match.poolNumber ?? "")
              : "Finales",
            match.teamALabel,
            score.length ? score.map((set) => set.teamA).join("/") : "",
            score.length ? score.map((set) => set.teamB).join("/") : "",
            match.teamBLabel,
            reports.map(reportLabel).join(" · "),
          ];
          x = left;
          values.forEach((value, index) => {
            stream += "0.09 0.13 0.20 rg\n";
            const minimumSize =
              index === 3 || index === 6 || index === 7 ? 3.8 : 4.6;
            stream += fittedLine(
              x + 2,
              y + 3.5,
              widths[index],
              value,
              5.8,
              minimumSize,
            );
            x += widths[index];
          });
        });
        pages.push(stream);
      }

      const objects: string[] = [];
      objects[1] = "<< /Type /Catalog /Pages 2 0 R >>";
      const pageObjectIds: number[] = [];
      const contentObjectIds: number[] = [];
      let nextId = 4;
      pages.forEach(() => {
        pageObjectIds.push(nextId++);
        contentObjectIds.push(nextId++);
      });
      objects[3] =
        "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>";
      objects[2] = `<< /Type /Pages /Count ${pages.length} /Kids [${pageObjectIds.map((id) => `${id} 0 R`).join(" ")}] >>`;
      pages.forEach((stream, index) => {
        objects[pageObjectIds[index]] =
          `<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${pageWidth} ${pageHeight}] /Resources << /Font << /F1 3 0 R >> >> /Contents ${contentObjectIds[index]} 0 R >>`;
        objects[contentObjectIds[index]] =
          `<< /Length ${stream.length} >>\nstream\n${stream}endstream`;
      });

      let pdf = "%PDF-1.4\n%âãÏÓ\n";
      const offsets: number[] = [0];
      for (let id = 1; id < objects.length; id += 1) {
        offsets[id] = pdf.length;
        pdf += `${id} 0 obj\n${objects[id]}\nendobj\n`;
      }
      const xref = pdf.length;
      pdf += `xref\n0 ${objects.length}\n0000000000 65535 f \n`;
      for (let id = 1; id < objects.length; id += 1) {
        pdf += `${String(offsets[id]).padStart(10, "0")} 00000 n \n`;
      }
      pdf += `trailer\n<< /Size ${objects.length} /Root 1 0 R >>\nstartxref\n${xref}\n%%EOF`;

      const bytes = Uint8Array.from(
        pdf,
        (character) => character.charCodeAt(0) & 0xff,
      );
      const url = URL.createObjectURL(
        new Blob([bytes], { type: "application/pdf" }),
      );
      const anchor = document.createElement("a");
      anchor.href = url;
      anchor.download = `planning-${
        printable.name
          .toLowerCase()
          .replace(/[^a-z0-9]+/g, "-")
          .replace(/^-|-$/g, "") || "tournoi"
      }.pdf`;
      document.body.appendChild(anchor);
      anchor.click();
      anchor.remove();
      window.setTimeout(() => URL.revokeObjectURL(url), 10_000);
      setMessage("PDF du planning généré.");
    } catch (printError) {
      setError(
        printError instanceof Error
          ? printError.message
          : "Impossible de générer le PDF du planning.",
      );
    } finally {
      setPrinting(false);
    }
  };

  const calculate = async (joint = false) => {
    if (!workspace || optimizing) return;
    if (
      joint &&
      (workspace.tournament.status !== "pools_validated" ||
        workspace.planning.length)
    )
      return;
    setOptimizing(true);
    setError("");
    setMessage("Calcul avancé en cours…");
    try {
      const others = joint
        ? tournaments.filter(
            (item) =>
              item.id !== workspace.tournament.id &&
              item.status === "pools_validated",
          )
        : [];
      const workspaces = [
        workspace,
        ...(await Promise.all(
          others.map(async (item) => {
            await adminTournamentPlanningService.prepare(item.id, scopedClubId);
            return adminTournamentPlanningService.get(item.id, scopedClubId);
          }),
        )),
      ];
      if (
        joint &&
        workspaces.some(
          (item) =>
            item.planning.length ||
            item.tournament.status !== "pools_validated",
        )
      )
        throw new Error(
          "Un planning officiel existe déjà. Actualisez avant de calculer ensemble.",
        );
      const constraints = operationalConstraints(workspaces);
      const incumbent = workspaces.flatMap((item) =>
        item.tournament.id === workspace.tournament.id
          ? assignments
          : readDraft(item).assignments,
      );
      const proposal = await new Promise<PlanningProposal>(
        (resolve, reject) => {
          const worker = new Worker(
            new URL(
              "../services/operationalPlanning.worker.ts",
              import.meta.url,
            ),
            { type: "module" },
          );
          workerRef.current = worker;
          const finish = () => {
            worker.terminate();
            workerRef.current = null;
          };
          worker.onmessage = (
            event: MessageEvent<{ result?: PlanningProposal; error?: string }>,
          ) => {
            finish();
            if (event.data.result) resolve(event.data.result);
            else reject(new Error(event.data.error ?? "Calcul impossible."));
          };
          worker.onerror = () => {
            finish();
            reject(new Error("Le moteur de calcul n’a pas pu terminer."));
          };
          worker.postMessage({ ...constraints, incumbent });
        },
      );
      if (
        !validatePlanning({ ...constraints, assignments: proposal.assignments })
          .valid
      )
        throw new Error("La proposition contient un conflit.");
      const byTournament = workspaces.map((item) => {
        const ids = new Set(item.matches.map((match) => match.id));
        return {
          workspace: item,
          assignments: proposal.assignments.filter((entry) =>
            ids.has(entry.matchId),
          ),
        };
      });
      // Keep other drafts on this device; each is revalidated against live data
      // before restoration and is never published by this calculation.
      let allStored = true;
      for (const item of byTournament) {
        const stored = writeDraft(item.workspace, item.assignments);
        allStored = allStored && stored;
        if (item.workspace.tournament.id === workspace.tournament.id) {
          setAssignments(item.assignments);
          setDraftStored(stored);
          const own = evaluatePlanningAssignments({
            ...operationalConstraints([workspace]),
            assignments: item.assignments,
          }).proposal;
          setQualityScore(own.quality.score);
          setDistributionRate(own.quality.distributionRate);
          setDiagnostics(
            own.diagnostics.map((diagnostic) => diagnostic.message),
          );
          setPanel(own.unscheduledMatchIds.length ? "missing" : "calendar");
        }
      }
      setManualEdit(false);
      setSelectedMatchId(null);
      setMessage(
        `${proposal.assignments.length}/${constraints.matches.length} parties placées${joint ? " sur les tournois calculés ensemble" : ""}. ${allStored ? "Brouillon conservé sur cet appareil." : "Stockage local indisponible : enregistrez avant de quitter."}`,
      );
    } catch (reason) {
      setError(
        reason instanceof Error
          ? reason.message
          : "Impossible de calculer le planning.",
      );
    } finally {
      setOptimizing(false);
    }
  };

  const editSnapshot = useMemo(() => {
    if (!workspace || !selectedMatchId || optimizing) return null;
    const constraints = operationalConstraints([workspace]);
    if (!validatePlanning({ ...constraints, assignments }).valid) return null;
    return {
      matches: constraints.matches,
      slots: constraints.slots,
      constraints,
      ...evaluatePlanningAssignments({ ...constraints, assignments }),
    };
  }, [workspace, assignments, selectedMatchId, optimizing]);

  const moveOptions = useMemo(
    () =>
      editSnapshot && selectedMatchId
        ? listLabMoveOptions(editSnapshot, selectedMatchId).options
        : [],
    [editSnapshot, selectedMatchId],
  );

  const changeMatchSlot = (match: PlanningMatch, value: string) => {
    if (!workspace || !editSnapshot) return;
    let next: PlanningAssignment[];
    if (value === "current") return;
    if (!value) {
      if (!window.confirm("Déprogrammer cette rencontre ?")) return;
      next = assignments.filter((entry) => entry.matchId !== match.id);
    } else {
      const option = moveOptions[Number(value)];
      if (!option) return;
      if (
        option.fairnessWarnings.length &&
        !window.confirm(
          "Ce placement dégrade le rythme ou les horaires d’une équipe. Confirmer ?",
        )
      )
        return;
      try {
        next = applyLabMoveOption(editSnapshot, match.id, option).proposal
          .assignments;
      } catch (reason) {
        setError(
          reason instanceof Error ? reason.message : "Déplacement impossible.",
        );
        return;
      }
    }
    const stored = writeDraft(workspace, next);
    setDraftStored(stored);
    setAssignments(next);
    setManualEdit(true);
    setQualityScore(null);
    setDistributionRate(null);
    setDiagnostics([]);
    setError("");
    setMessage(
      stored
        ? "Modification valide, brouillon conservé sur cet appareil."
        : "Modification valide. Stockage local indisponible.",
    );
  };

  const save = async () => {
    if (!workspace || optimizing) return;
    const validation = validatePlanning({
      ...operationalConstraints([workspace]),
      assignments,
    });
    if (!validation.valid) {
      setError(
        validation.diagnostics[0]?.message ?? "Le planning est invalide.",
      );
      return;
    }
    if (!complete) {
      const stored = writeDraft(workspace, assignments);
      setDraftStored(stored);
      setError(
        stored
          ? ""
          : "Stockage local indisponible. Le brouillon reste seulement ouvert dans cet écran.",
      );
      if (stored)
        setMessage(
          "Brouillon incomplet enregistré sur cet appareil. Aucune partie publiée.",
        );
      return;
    }
    setSaving(true);
    setError("");
    setMessage("");
    try {
      await adminTournamentPlanningService.save(
        workspace.tournament.id,
        assignments,
        workspace.slots,
        manualEdit ? "manual" : "generated",
        scopedClubId,
      );
      const items = await tournamentService.list();
      setTournaments(
        items.filter((item) => editablePlanningStatuses.has(item.status)),
      );
      writeDraft({ ...workspace, planning: assignments }, assignments);
      setDraftStored(false);
      setSavedAssignments(assignments);
      setManualEdit(false);
      setWorkspace((current) =>
        current
          ? {
              ...current,
              tournament: {
                ...current.tournament,
                status: "planning_generated",
              },
              planning: assignments,
            }
          : current,
      );
      setMessage(
        "Planning enregistré. Le tournoi est maintenant à l’état Planning généré.",
      );
    } catch (saveError) {
      setError(
        saveError instanceof Error
          ? saveError.message
          : "Impossible d’enregistrer le planning.",
      );
    } finally {
      setSaving(false);
    }
  };

  const unlockPlanning = async () => {
    if (
      !workspace ||
      workspace.tournament.status !== "planning_generated" ||
      saving ||
      optimizing ||
      savingColors ||
      printing
    )
      return;
    if (
      !window.confirm(
        `Déverrouiller « ${workspace.tournament.name} » ? Les ${savedAssignments.length} placements enregistrés et les modifications locales seront retirés. Les poules validées, les équipes et leurs disponibilités sont conservées. Vous devrez générer et enregistrer un nouveau planning avant publication.`,
      )
    )
      return;
    setSaving(true);
    setError("");
    setMessage("");
    try {
      const removed = await adminTournamentPlanningService.unlock(
        workspace.tournament.id,
        savedAssignments,
        scopedClubId,
      );
      const unlocked: TournamentPlanningWorkspace = {
        ...workspace,
        tournament: { ...workspace.tournament, status: "pools_validated" },
        planning: [],
      };
      // Drop the obsolete draft, not the other tournaments' drafts.
      writeDraft(unlocked, []);
      hydrate(unlocked, false);
      setTournaments((items) =>
        items.map((item) =>
          item.id === unlocked.tournament.id
            ? { ...item, status: "pools_validated" }
            : item,
        ),
      );
      setMessage(
        `Planning déverrouillé : ${removed} placement(s) retiré(s), poules conservées. Vous pouvez maintenant modifier les équipes et leurs disponibilités.`,
      );
    } catch (reason) {
      setError(
        reason instanceof Error
          ? reason.message
          : "Impossible de déverrouiller le planning.",
      );
    } finally {
      setSaving(false);
    }
  };

  const savePoolDeadlines = async () => {
    if (!workspace || !deadlinesDirty || saving || optimizing || savingColors)
      return;
    if (dirty || colorsDirty) {
      if (
        !window.confirm(
          "Les dates vont changer. Les placements du brouillon encore compatibles seront conservés ; les autres devront être reprogrammés. Les couleurs non enregistrées seront réinitialisées. Continuer ?",
        )
      )
        return;
    }
    const values = workspace.series.map((series) => ({
      id: series.id,
      date: poolDeadlines[series.id] || null,
      previous: series.poolEndsOnOverride ?? null,
    }));
    if (
      values.some(
        ({ date }) =>
          date &&
          (date < workspace.tournament.poolStartsOn || date > maxPoolDeadline),
      )
    ) {
      setError(
        "Choisissez une date entre le début des poules et la veille des finales.",
      );
      return;
    }
    setSaving(true);
    setError("");
    setMessage("");
    try {
      await adminTournamentPlanningService.savePoolDeadlines(
        workspace.tournament.id,
        values,
        scopedClubId,
      );
      const refreshed = await adminTournamentPlanningService.get(
        workspace.tournament.id,
        scopedClubId,
      );
      const constraints = operationalConstraints([refreshed]);
      const retained = assignments.filter(({ matchId, slotId }) =>
        constraints.allowedSlotIdsByMatch.get(matchId)?.has(slotId),
      );
      const validDraft =
        dirty &&
        validatePlanning({ ...constraints, assignments: retained }).valid;
      hydrate(refreshed, false);
      if (validDraft) {
        setAssignments(retained);
        setManualEdit(true);
        setDraftStored(writeDraft(refreshed, retained));
      } else {
        writeDraft(refreshed, refreshed.planning);
      }
      setMessage(
        `Dates de fin de poules enregistrées. ${dirty ? (validDraft ? `${retained.length} placement(s) du brouillon conservé(s). ` : "Le planning officiel a été conservé ; le brouillon est incompatible. ") : ""}Lancez le calcul ou l’optimisation.`,
      );
    } catch (reason) {
      setError(
        reason instanceof Error
          ? reason.message
          : "Impossible d’enregistrer les échéances.",
      );
    } finally {
      setSaving(false);
    }
  };

  const saveColors = async () => {
    if (!workspace || !colorsDirty) return;
    setSavingColors(true);
    setError("");
    try {
      await adminTournamentPlanningService.saveSeriesColors(
        workspace.tournament.id,
        workspace.series.map((series) => ({
          id: series.id,
          color: seriesColor(series.id),
        })),
        scopedClubId,
      );
      setWorkspace((current) =>
        current
          ? {
              ...current,
              series: current.series.map((series) => ({
                ...series,
                color: seriesColor(series.id),
              })),
            }
          : current,
      );
      setMessage("Couleurs des séries enregistrées.");
    } catch (colorError) {
      setError(
        colorError instanceof Error
          ? colorError.message
          : "Impossible d’enregistrer les couleurs.",
      );
    } finally {
      setSavingColors(false);
    }
  };

  const movePeriod = (direction: -1 | 1) => {
    if (!anchorDate) return;
    if (calendarView === "day") {
      setAnchorDate(addDaysIso(anchorDate, direction));
      return;
    }
    if (calendarView === "week") {
      setAnchorDate(addDaysIso(anchorDate, direction * 7));
      return;
    }
    if (calendarView === "month") {
      setAnchorDate(shiftMonthIso(anchorDate, direction));
    }
  };

  const periodLabel = (() => {
    if (!workspace || !anchorDate) return "";
    if (calendarView === "day") return formatDateLong(anchorDate);
    if (calendarView === "week" && weekDays.length === 7) {
      return `${formatDate(weekDays[0])} → ${formatDate(weekDays[6])}`;
    }
    if (calendarView === "month") return formatMonth(anchorDate);
    return `${formatDate(workspace.tournament.startsOn)} → ${formatDate(workspace.tournament.endsOn)}`;
  })();

  const assignedMatchIds = new Set(scheduledRows.map((row) => row.match.id));
  const missingMatches = (workspace?.matches ?? []).filter(
    (match) => !assignedMatchIds.has(match.id),
  );
  const totalMatches = workspace?.matches.length ?? 0;
  const completionRate = totalMatches
    ? Math.round((1000 * scheduledRows.length) / totalMatches) / 10
    : 0;
  const normalizeSearch = (value: string) =>
    value
      .normalize("NFD")
      .replace(/[\u0300-\u036f]/g, "")
      .toLocaleLowerCase("fr");
  const missingRows =
    panel === "missing"
      ? missingMatches
          .map((match) => ({
            match,
            candidates: compatibleSlots(match).length,
          }))
          .filter(
            ({ match, candidates }) =>
              (seriesFilter === "all" || seriesFilter === match.seriesId) &&
              (!onlyImpossible || candidates === 0) &&
              normalizeSearch(
                `${teamName(match.teamAId)} ${teamName(match.teamBId)} ${seriesById.get(match.seriesId)?.name ?? ""}`,
              ).includes(normalizeSearch(matchSearch)),
          )
          .sort((a, b) => a.candidates - b.candidates)
      : [];
  const rowsForDay = (date: string) =>
    visibleRows.filter((row) => row.slot.date === date);

  const renderEvent = (row: ScheduledCalendarRow, compact = false) => (
    <button
      className={`planning-event${compact ? " planning-event--compact" : ""}${selectedMatchId === row.match.id ? " planning-event--selected" : ""}`}
      key={row.assignment.matchId}
      style={eventStyle(seriesColor(row.match.seriesId))}
      type="button"
      title={`${teamName(row.match.teamAId)} — ${teamName(row.match.teamBId)} · ${row.slot.resourceName}`}
      onClick={() => setSelectedMatchId(row.match.id)}
    >
      <span className="planning-event__series">
        {row.series?.name ?? "Série"}
      </span>
      <strong>
        {teamName(row.match.teamAId)} — {teamName(row.match.teamBId)}
      </strong>
      <small>
        {formatTime(row.slot.startsAt)} · {row.slot.resourceName}
      </small>
    </button>
  );

  return (
    <section className="admin-page admin-tournament-planning">
      <header className="admin-page__header">
        <div>
          <p className="admin-page__eyebrow">Tournois</p>
          <h1>Programmation</h1>
          <p className="admin-page__lead">
            Générez le planning puis travaillez-le comme un vrai calendrier.
            Cliquez sur un match pour le déplacer ; les conflits et les
            disponibilités et les 24 h de repos par joueur restent contrôlés par
            le moteur.
          </p>
        </div>
      </header>

      {error && (
        <p
          className="admin-tournament-planning__alert admin-tournament-planning__alert--error"
          role="alert"
        >
          {error}
        </p>
      )}
      {message && (
        <p className="admin-tournament-planning__alert" role="status">
          {message}
        </p>
      )}

      <div className="admin-card admin-tournament-planning__toolbar">
        <label className="admin-tournament-planning__tournament-select">
          Tournoi
          <select
            disabled={
              loading || saving || optimizing || savingColors || printing
            }
            value={selectedId}
            onChange={(event) => void chooseTournament(event.target.value)}
          >
            <option value="">Choisir un tournoi</option>
            {selectableTournaments.map((tournament) => (
              <option key={tournament.id} value={tournament.id}>
                {tournament.name} ·{" "}
                {statusLabels[tournament.status] ?? tournament.status}
              </option>
            ))}
          </select>
        </label>
        <div className="admin-tournament-planning__toolbar-actions">
          <button
            type="button"
            disabled={
              globalView ||
              !selectedPrintWorkspace ||
              printing ||
              selectedPrintWorkspace.matches.length === 0
            }
            onClick={() => void printPlanning()}
          >
            <Printer aria-hidden="true" />
            {printing ? "Génération…" : "Générer le PDF"}
          </button>
          <button
            type="button"
            disabled={
              globalView || !workspace || saving || optimizing || deadlinesDirty
            }
            onClick={() => void calculate()}
          >
            <WandSparkles aria-hidden="true" />
            {optimizing
              ? "Calcul en cours…"
              : assignments.length > 0
                ? "Optimiser le planning"
                : "Générer le planning"}
          </button>
          {workspace?.tournament.status === "planning_generated" && (
            <button
              type="button"
              disabled={
                globalView || saving || optimizing || savingColors || printing
              }
              onClick={() => void unlockPlanning()}
            >
              <LockOpen aria-hidden="true" />
              Déverrouiller le planning
            </button>
          )}
          {workspace?.tournament.status === "pools_validated" &&
            !workspace.planning.length &&
            tournaments.filter((item) => item.status === "pools_validated")
              .length > 1 && (
              <button
                type="button"
                disabled={globalView || saving || optimizing}
                onClick={() => void calculate(true)}
              >
                <WandSparkles aria-hidden="true" />
                Calculer ensemble les tournois sans planning
              </button>
            )}
          <button
            className="admin-tournament-planning__primary"
            type="button"
            disabled={
              globalView ||
              !workspace ||
              saving ||
              optimizing ||
              deadlinesDirty ||
              (!dirty && workspace.tournament.status === "planning_generated")
            }
            onClick={() => void save()}
          >
            <Save aria-hidden="true" />
            {saving
              ? "Enregistrement…"
              : complete
                ? "Enregistrer le planning"
                : "Enregistrer le brouillon"}
          </button>
        </div>
      </div>

      {workspace && !globalView && (
        <details className="admin-card planning-pool-deadlines">
          <summary>Dates de fin de poules par série</summary>
          <p>
            Fin de poules générale :{" "}
            <strong>{formatDate(workspace.tournament.poolEndsOn)}</strong>. Une
            date personnalisée remplace cette échéance uniquement pour la série
            concernée, y compris au-delà de la date générale. Les créneaux et
            disponibilités existants restent obligatoires.
          </p>
          <div className="planning-pool-deadlines__grid">
            {workspace.series.map((series) => (
              <div key={series.id} className="planning-pool-deadlines__row">
                <label>
                  <span>{series.name}</span>
                  <input
                    type="date"
                    aria-label={`Fin de poules – ${series.name}`}
                    min={workspace.tournament.poolStartsOn}
                    max={maxPoolDeadline}
                    value={
                      poolDeadlines[series.id] ||
                      workspace.tournament.poolEndsOn
                    }
                    disabled={saving || optimizing || savingColors}
                    onChange={(event) =>
                      setPoolDeadlines((current) => ({
                        ...current,
                        [series.id]:
                          event.target.value === workspace.tournament.poolEndsOn
                            ? ""
                            : event.target.value,
                      }))
                    }
                  />
                </label>
                {poolDeadlines[series.id] ? (
                  <button
                    type="button"
                    disabled={saving || optimizing}
                    onClick={() =>
                      setPoolDeadlines((current) => ({
                        ...current,
                        [series.id]: "",
                      }))
                    }
                  >
                    Date générale
                  </button>
                ) : (
                  <span className="planning-pool-deadlines__default">
                    Date générale
                  </span>
                )}
              </div>
            ))}
          </div>
          <button
            type="button"
            className="admin-tournament-planning__primary"
            disabled={!deadlinesDirty || saving || optimizing || savingColors}
            onClick={() => void savePoolDeadlines()}
          >
            Enregistrer les dates
          </button>
        </details>
      )}

      <div className="admin-card planning-scope">
        <div
          className="planning-workspace-tabs"
          aria-label="Périmètre du planning"
        >
          <button
            type="button"
            aria-pressed={!globalView}
            disabled={loading || saving}
            onClick={() => setGlobalView(false)}
          >
            Tournoi sélectionné
          </button>
          <button
            type="button"
            aria-pressed={globalView}
            disabled={loading || saving}
            onClick={() => {
              setSelectedMatchId(null);
              setGlobalView(true);
            }}
          >
            Tous les tournois
          </button>
        </div>
        <div className="planning-shortcuts">
          <Link
            to={routeWithClub(ROUTES.adminTournamentTeams)}
            onClick={confirmNavigation}
          >
            Équipes
          </Link>
          <Link
            to={routeWithClub(ROUTES.adminTournamentPools)}
            onClick={confirmNavigation}
          >
            Poules
          </Link>
          <Link
            to={routeWithClub(ROUTES.adminTournamentReschedules)}
            onClick={confirmNavigation}
          >
            Reports
          </Link>
          <Link
            to={routeWithClub(ROUTES.adminTournamentResults)}
            onClick={confirmNavigation}
          >
            Résultats
          </Link>
          <Link
            to={routeWithClub(
              ROUTES.adminTournamentQualification,
              undefined,
              selectedId,
            )}
            onClick={confirmNavigation}
          >
            Qualifications
          </Link>
          {!scopedClubId && (
            <Link
              to={routeWithClub(ROUTES.adminTournamentPublication)}
              onClick={confirmNavigation}
            >
              Publication
            </Link>
          )}
        </div>
      </div>
      {loading && (
        <div className="admin-card">Chargement du Planning Engine…</div>
      )}
      {!loading && (globalView || (!workspace && selectedPrintWorkspace)) && (
        <PlanningGlobalOverview
          key={globalView ? "all" : selectedId}
          tournaments={tournaments}
          publishedWorkspaces={printWorkspaces}
          currentWorkspace={workspace}
          currentAssignments={assignments}
          currentDirty={dirty || colorsDirty}
          scopedClubId={scopedClubId}
          selectedOnly={!globalView}
          selectedId={selectedId}
          resultsPath={(matchId) =>
            routeWithClub(ROUTES.adminTournamentResults, matchId)
          }
          reportsPath={(matchId) =>
            routeWithClub(ROUTES.adminTournamentReschedules, matchId)
          }
          onOpenTournament={(id) => void chooseTournament(id)}
        />
      )}

      {workspace && !loading && !globalView && (
        <>
          <div className="admin-tournament-planning__metrics">
            {[
              {
                label: "Rencontres",
                value: totalMatches,
                target: "calendar",
                icon: CalendarDays,
              },
              {
                label: "Planifiées",
                value: scheduledRows.length,
                target: "calendar",
                icon: CheckCircle2,
              },
              {
                label: "À placer",
                value: missingMatches.length,
                target: "missing",
                icon: AlertTriangle,
              },
              {
                label: "Réalisation",
                value: `${completionRate.toLocaleString("fr-FR")} %`,
                target: "diagnostics",
                icon: ListChecks,
              },
            ].map(({ label, value, target, icon: Icon }) => (
              <button
                key={label}
                type="button"
                className="admin-card planning-metric"
                data-attention={
                  target === "missing" && missingMatches.length > 0
                }
                onClick={() => {
                  setPanel(target as PlanningPanel);
                  setSelectedMatchId(null);
                  setSeriesFilter("all");
                  setMatchSearch("");
                  setOnlyImpossible(false);
                }}
              >
                <span>
                  <Icon aria-hidden="true" /> {label}
                </span>
                <strong>{value}</strong>
              </button>
            ))}
          </div>
          <div className="admin-card planning-workflow-status" role="status">
            <strong>
              {dirty
                ? draftStored
                  ? "Brouillon sur cet appareil · non publié"
                  : "Modifications non enregistrées"
                : workspace.tournament.status === "planning_generated"
                  ? "Planning enregistré · non publié"
                  : "Planning provisoire · non publié"}
            </strong>
            <span>
              {missingMatches.length
                ? `${missingMatches.length} rencontre(s) à placer`
                : complete
                  ? "Toutes les rencontres sont placées"
                  : "Aucune rencontre à programmer"}{" "}
              · Qualité{" "}
              {qualityScore === null ? "non calculée" : qualityScore + "/100"} ·
              Répartition{" "}
              {distributionRate === null
                ? "non calculée"
                : distributionRate + "%"}
            </span>
          </div>
          <nav
            className="planning-workspace-tabs"
            aria-label="Espace de programmation"
          >
            {(
              [
                ["calendar", "Calendrier"],
                ["missing", `À placer (${missingMatches.length})`],
                ["diagnostics", "Diagnostics"],
                ["colors", "Couleurs des séries"],
              ] as const
            ).map(([id, label]) => (
              <button
                key={id}
                type="button"
                aria-pressed={panel === id}
                onClick={() => {
                  setPanel(id);
                  setSelectedMatchId(null);
                }}
              >
                {label}
              </button>
            ))}
          </nav>
          {panel === "missing" && (
            <section className="admin-card planning-missing">
              <h2>Rencontres à programmer</h2>
              <p>
                Les rencontres sont triées par nombre de créneaux communs
                déclarés. Un créneau commun ne garantit pas l’absence de conflit
                avec le reste du planning.
              </p>
              <div className="planning-missing__filters">
                <label>
                  Rechercher une équipe ou série
                  <input
                    value={matchSearch}
                    onChange={(event) => setMatchSearch(event.target.value)}
                    placeholder="Nom d’un joueur, série…"
                  />
                </label>
                <label>
                  Série
                  <select
                    value={seriesFilter}
                    onChange={(event) => setSeriesFilter(event.target.value)}
                  >
                    <option value="all">Toutes</option>
                    {workspace.series.map((series) => (
                      <option key={series.id} value={series.id}>
                        {series.name}
                      </option>
                    ))}
                  </select>
                </label>
                <label>
                  <input
                    type="checkbox"
                    checked={onlyImpossible}
                    onChange={(event) =>
                      setOnlyImpossible(event.target.checked)
                    }
                  />{" "}
                  Sans créneau commun
                </label>
              </div>
              {missingRows.length === 0 && (
                <p role="status">
                  {missingMatches.length
                    ? "Aucune rencontre ne correspond aux filtres."
                    : "Toutes les rencontres sont programmées."}
                </p>
              )}
              {missingRows.map(({ match, candidates }) => (
                <button
                  key={match.id}
                  type="button"
                  className="planning-missing__match"
                  data-risk={
                    candidates === 0
                      ? "danger"
                      : candidates <= 2
                        ? "warning"
                        : "normal"
                  }
                  onClick={() => setSelectedMatchId(match.id)}
                >
                  <span>
                    <small>
                      {seriesById.get(match.seriesId)?.name ?? "Série"}
                    </small>
                    <strong>
                      {teamName(match.teamAId)} — {teamName(match.teamBId)}
                    </strong>
                  </span>
                  <span>{candidates} créneau(x) commun(s) · Ouvrir</span>
                </button>
              ))}
            </section>
          )}
          {panel === "colors" && (
            <section className="admin-card planning-series-colors">
              <header>
                <div>
                  <h2>Couleurs des séries</h2>
                  <p>
                    Elles sont enregistrées sur les séries du tournoi et
                    serviront de code couleur commun au planning et aux futurs
                    écrans.
                  </p>
                </div>
                <button
                  type="button"
                  disabled={!colorsDirty || savingColors}
                  onClick={() => void saveColors()}
                >
                  {savingColors
                    ? "Enregistrement…"
                    : "Enregistrer les couleurs"}
                </button>
              </header>
              <div className="planning-series-colors__list">
                {workspace.series.map((series) => (
                  <label key={series.id}>
                    <input
                      type="color"
                      value={seriesColor(series.id)}
                      onChange={(event) =>
                        setSeriesColors((current) => ({
                          ...current,
                          [series.id]: event.target.value.toUpperCase(),
                        }))
                      }
                    />
                    <span
                      className="planning-series-colors__swatch"
                      style={{ backgroundColor: seriesColor(series.id) }}
                    />
                    <strong>{series.name}</strong>
                  </label>
                ))}
              </div>
            </section>
          )}

          {panel === "diagnostics" && (
            <div className="admin-card admin-tournament-planning__diagnostics">
              <h2>Diagnostics</h2>
              <p>
                {missingMatches.length} rencontre(s) non placée(s).{" "}
                {qualityScore === null
                  ? "Lancez une génération pour obtenir les diagnostics du moteur."
                  : diagnostics.length === 0
                    ? "Aucun diagnostic supplémentaire."
                    : ""}
              </p>
              <ul>
                {diagnostics.map((diagnostic, index) => (
                  <li key={`${diagnostic}-${index}`}>{diagnostic}</li>
                ))}
              </ul>
            </div>
          )}

          {panel === "calendar" && (
            <section className="admin-card planning-calendar-shell">
              <header className="planning-calendar-shell__header">
                <div>
                  <h2>Calendrier du tournoi</h2>
                  <p>{periodLabel}</p>
                </div>
                <div
                  className="planning-calendar-shell__views"
                  role="group"
                  aria-label="Vue du planning"
                >
                  <button
                    type="button"
                    className={calendarView === "day" ? "is-active" : ""}
                    onClick={() => setCalendarView("day")}
                  >
                    Jour
                  </button>
                  <button
                    className={calendarView === "week" ? "is-active" : ""}
                    type="button"
                    onClick={() => setCalendarView("week")}
                  >
                    Semaine
                  </button>
                  <button
                    className={calendarView === "month" ? "is-active" : ""}
                    type="button"
                    onClick={() => {
                      setCalendarView("month");
                      setAnchorDate(firstDayOfMonthIso(anchorDate));
                    }}
                  >
                    Mois
                  </button>
                  <button
                    className={calendarView === "tournament" ? "is-active" : ""}
                    type="button"
                    onClick={() => setCalendarView("tournament")}
                  >
                    Tournoi complet
                  </button>
                </div>
              </header>

              <div className="planning-calendar-shell__controls">
                <div className="planning-calendar-shell__navigation">
                  {calendarView !== "tournament" && (
                    <>
                      <button type="button" onClick={() => movePeriod(-1)}>
                        ←
                      </button>
                      <button
                        type="button"
                        onClick={() =>
                          setAnchorDate(
                            workspace.tournament.poolStartsOn ||
                              workspace.tournament.startsOn,
                          )
                        }
                      >
                        Début du tournoi
                      </button>
                      <button type="button" onClick={() => movePeriod(1)}>
                        →
                      </button>
                    </>
                  )}
                </div>
                <div className="planning-calendar-shell__filters">
                  <label>
                    Série
                    <select
                      value={seriesFilter}
                      onChange={(event) => setSeriesFilter(event.target.value)}
                    >
                      <option value="all">Toutes</option>
                      {workspace.series.map((series) => (
                        <option key={series.id} value={series.id}>
                          {series.name}
                        </option>
                      ))}
                    </select>
                  </label>
                  <label>
                    Terrain
                    <select
                      value={resourceFilter}
                      onChange={(event) =>
                        setResourceFilter(event.target.value)
                      }
                    >
                      <option value="all">Tous</option>
                      {workspace.resources.map((resource) => (
                        <option key={resource.id} value={resource.id}>
                          {resource.name}
                        </option>
                      ))}
                    </select>
                  </label>
                </div>
              </div>

              <div className="planning-calendar-legend">
                {workspace.series.map((series) => (
                  <span key={series.id}>
                    <i style={{ backgroundColor: seriesColor(series.id) }} />
                    {series.name}
                  </span>
                ))}
              </div>

              {calendarView === "day" && (
                <div className="planning-day-view">
                  {workspace.slots
                    .filter(
                      (slot) =>
                        slot.date === anchorDate &&
                        (resourceFilter === "all" ||
                          slot.resourceId === resourceFilter),
                    )
                    .sort(
                      (a, b) =>
                        a.startsAt.localeCompare(b.startsAt) ||
                        a.resourceName.localeCompare(b.resourceName),
                    )
                    .map((slot) => {
                      const rows = scheduledRows.filter(
                        (row) =>
                          row.slot.resourceId === slot.resourceId &&
                          row.slot.date === slot.date &&
                          row.slot.startsAt < slot.endsAt &&
                          row.slot.endsAt > slot.startsAt,
                      );
                      const matching = rows.filter(
                        (row) =>
                          seriesFilter === "all" ||
                          row.match.seriesId === seriesFilter,
                      );
                      return (
                        <div key={slot.id} className="planning-day-slot">
                          <span>
                            {formatTime(slot.startsAt)} · {slot.resourceName}
                          </span>
                          {matching.length ? (
                            matching.map((row) => renderEvent(row))
                          ) : (
                            <small>
                              {rows.length
                                ? "Occupé · autre série"
                                : "Créneau libre dans cette proposition"}
                            </small>
                          )}
                        </div>
                      );
                    })}
                  {!workspace.slots.some(
                    (slot) =>
                      slot.date === anchorDate &&
                      (resourceFilter === "all" ||
                        slot.resourceId === resourceFilter),
                  ) && <p>Aucun créneau configuré pour cette journée.</p>}
                </div>
              )}
              {calendarView === "week" && (
                <div className="planning-week-scroll">
                  <div className="planning-week">
                    <div className="planning-week__header planning-week__time-heading">
                      Heure
                    </div>
                    {weekDays.map((date) => (
                      <div className="planning-week__header" key={date}>
                        <strong>{formatDateLong(date)}</strong>
                      </div>
                    ))}
                    {weekTimes.length === 0 && (
                      <div className="planning-week__empty">
                        Aucun créneau configuré sur cette semaine.
                      </div>
                    )}
                    {weekTimes.map((time) => (
                      <div className="planning-week__row" key={time}>
                        <div className="planning-week__time">
                          {formatTime(time)}
                        </div>
                        {weekDays.map((date) => {
                          const events = visibleRows.filter(
                            (row) =>
                              row.slot.date === date &&
                              row.slot.startsAt === time,
                          );
                          const slots =
                            weekCellSlots.get(`${date}|${time}`) ?? [];
                          const available = slots.length > 0;
                          const freeSlots = slots.filter(
                            (slot) =>
                              !scheduledRows.some(
                                (row) =>
                                  row.slot.resourceId === slot.resourceId &&
                                  row.slot.date === slot.date &&
                                  row.slot.startsAt < slot.endsAt &&
                                  row.slot.endsAt > slot.startsAt,
                              ),
                          );
                          const hiddenOccupied = slots.some((slot) =>
                            scheduledRows.some(
                              (row) =>
                                row.slot.resourceId === slot.resourceId &&
                                row.slot.date === slot.date &&
                                row.slot.startsAt < slot.endsAt &&
                                row.slot.endsAt > slot.startsAt &&
                                !events.some(
                                  (event) => event.match.id === row.match.id,
                                ),
                            ),
                          );
                          return (
                            <div
                              className={`planning-week__cell${available ? " is-open" : " is-closed"}`}
                              key={`${date}-${time}`}
                            >
                              {events.map((row) => renderEvent(row))}
                              {freeSlots.map((slot) => (
                                <span
                                  key={slot.id}
                                  className="planning-week__available"
                                >
                                  Libre dans la proposition ·{" "}
                                  {slot.resourceName}
                                </span>
                              ))}
                              {hiddenOccupied && (
                                <span className="planning-week__occupied">
                                  Occupé · autre série ou horaire
                                </span>
                              )}
                            </div>
                          );
                        })}
                      </div>
                    ))}
                  </div>
                </div>
              )}

              {calendarView === "month" && (
                <div className="planning-month-scroll">
                  <div className="planning-month">
                    {["Lun", "Mar", "Mer", "Jeu", "Ven", "Sam", "Dim"].map(
                      (day) => (
                        <div className="planning-month__weekday" key={day}>
                          {day}
                        </div>
                      ),
                    )}
                    {monthDays.map((date) => {
                      const dayRows = rowsForDay(date);
                      const currentMonth =
                        date.slice(0, 7) === anchorDate.slice(0, 7);
                      return (
                        <div
                          className={`planning-month__day${currentMonth ? "" : " is-outside"}`}
                          key={date}
                        >
                          <header>
                            <strong>{Number(date.slice(-2))}</strong>
                            {dayRows.length > 0 && (
                              <span>
                                {dayRows.length} match
                                {dayRows.length > 1 ? "s" : ""}
                              </span>
                            )}
                          </header>
                          <div className="planning-month__events">
                            {dayRows
                              .slice(0, 5)
                              .map((row) => renderEvent(row, true))}
                            {dayRows.length > 5 && (
                              <button
                                type="button"
                                className="planning-calendar__more"
                                onClick={() => {
                                  setAnchorDate(date);
                                  setCalendarView("day");
                                }}
                              >
                                + {dayRows.length - 5} autre(s) · Voir la
                                journée
                              </button>
                            )}
                          </div>
                        </div>
                      );
                    })}
                  </div>
                </div>
              )}

              {calendarView === "tournament" && (
                <div className="planning-tournament-view">
                  {tournamentWeeks.map((week, weekIndex) => (
                    <section
                      className="planning-tournament-week"
                      key={week.start}
                    >
                      <header>
                        <strong>Semaine {weekIndex + 1}</strong>
                        <span>
                          {formatDate(week.start)} → {formatDate(week.end)}
                        </span>
                      </header>
                      <div className="planning-tournament-week__days">
                        {week.days.map((date) => {
                          const dayRows = rowsForDay(date);
                          const inTournament = isIsoDateBetween(
                            date,
                            workspace.tournament.startsOn,
                            workspace.tournament.endsOn,
                          );
                          return (
                            <div
                              className={`planning-tournament-day${inTournament ? "" : " is-outside"}`}
                              key={date}
                            >
                              <header>
                                <strong>{formatDate(date)}</strong>
                                <span>{dayRows.length}</span>
                              </header>
                              <div>
                                {dayRows.map((row) => renderEvent(row, true))}
                              </div>
                            </div>
                          );
                        })}
                      </div>
                    </section>
                  ))}
                </div>
              )}
            </section>
          )}

          {selectedMatch && (
            <aside className="admin-card planning-match-editor">
              <header>
                <div>
                  <p className="admin-page__eyebrow">
                    {seriesById.get(selectedMatch.seriesId)?.name ?? "Série"}
                  </p>
                  <h2>
                    {teamName(selectedMatch.teamAId)} —{" "}
                    {teamName(selectedMatch.teamBId)}
                  </h2>
                  <p>
                    {selectedSlot
                      ? `${formatDateLong(selectedSlot.date)} · ${formatTime(selectedSlot.startsAt)} · ${selectedSlot.resourceName}`
                      : "Cette rencontre n’est pas encore planifiée."}
                  </p>
                </div>
                <button
                  type="button"
                  aria-label="Fermer l’éditeur du match"
                  onClick={() => setSelectedMatchId(null)}
                >
                  ×
                </button>
              </header>
              <label>
                Déplacer ou échanger ({moveOptions.length} possibilités)
                <select
                  disabled={saving || optimizing || !editSnapshot}
                  value={selectedAssignment ? "current" : ""}
                  onChange={(event) =>
                    changeMatchSlot(selectedMatch, event.target.value)
                  }
                >
                  <option value="">Non planifié</option>
                  {selectedAssignment && (
                    <option value="current">Créneau actuel</option>
                  )}
                  {moveOptions.map((option, index) => {
                    const slot = slotById.get(option.slotId)!;
                    const other = option.swapMatchId
                      ? matchById.get(option.swapMatchId)
                      : undefined;
                    const back = option.returnSlotId
                      ? slotById.get(option.returnSlotId)
                      : undefined;
                    return (
                      <option key={index} value={index}>
                        {formatDateLong(slot.date)} ·{" "}
                        {formatTime(slot.startsAt)} · {slot.resourceName}
                        {other && back
                          ? ` · ${selectedAssignment ? "Échange" : "Déplacement"} : ${seriesById.get(other.seriesId)?.name ?? "Série"} · ${teamName(other.teamAId)} — ${teamName(other.teamBId)} vers ${formatDateLong(back.date)} ${formatTime(back.startsAt)}`
                          : ""}
                        {option.fairnessWarnings.length
                          ? " · rythme/horaires à vérifier"
                          : ""}
                      </option>
                    );
                  })}
                </select>
              </label>
              {error && (
                <p role="alert" className="planning-editor-error">
                  {error}
                </p>
              )}
              <p>
                Seuls les déplacements et échanges compatibles sont proposés.
                Aucune autre rencontre n’est supprimée.
              </p>
            </aside>
          )}
        </>
      )}
    </section>
  );
}
