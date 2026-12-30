import {
  Fragment,
  useEffect,
  useMemo,
  useRef,
  useState,
  type FormEvent,
} from "react";
import {
  BadgeCheck,
  CalendarPlus,
  Download,
  Eye,
  FileCheck2,
  FileWarning,
  Settings,
} from "lucide-react";
import { Link, useLocation } from "react-router-dom";
import { useAdminAccess } from "@/features/admin/access/AdminAccessProvider";
import { ADMIN_PERMISSIONS } from "@/features/admin/config/adminPermissions";
import { LicenceReadAccessPanel } from "@/features/licences/components/LicenceReadAccessPanel";
import { LicenceReadView } from "@/features/licences/pages/LicenceReadPage";
import {
  buildLicenceRoster,
  licenceRosterRows,
  type LicenceRosterFilter,
} from "../domain/licenceRoster";
import {
  buildLicencePrintHtml,
  type LicenceExportKind,
} from "../domain/licencePrint";
import {
  localInputToStoredDateTime,
  storedDateTimeToLocalInput,
} from "@/features/admin/events/domain/eventDateTime";
import {
  licenceService,
  type AdminLicenceCampaignSummary,
  type AdminLicenceRequest,
  type AdminLicenceSettings,
  type LicenceRenewalCandidate,
  type LicenceMemberWithoutRequest,
  type ManualLicencePaymentMethod,
} from "@/features/licences/services/licenceService";
import {
  RequiredFieldMark,
  RequiredFieldsNotice,
} from "@/shared/components/forms/RequiredField";
import { ROUTES } from "@/shared/config";
import "./AdminLicencesPage.css";

type Tab = "requests" | "settings" | "access" | "preview";
type RequestFilter = LicenceRosterFilter;

const inProgress = (request: AdminLicenceRequest) =>
  !["approved", "licensed", "cancelled"].includes(request.status);
type ReviewDetailsAction = "reject" | "mark_licensed";
type ReviewDetailsDraft = {
  requestId: string;
  action: ReviewDetailsAction;
  value: string;
};

const manualMethods: Record<ManualLicencePaymentMethod, string> = {
  cash: "Espèces",
  cheque: "Chèque",
  transfer: "Virement",
  other: "Autre",
};
const localToday = () => {
  const d = new Date();
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
};
const euro = (cents: number) =>
  new Intl.NumberFormat("fr-FR", {
    style: "currency",
    currency: "EUR",
  }).format(cents / 100);

const typeLabel = (request: AdminLicenceRequest) =>
  request.type === "renewal" ? "Renouvellement" : "Première licence";

const statusLabel = (request: AdminLicenceRequest) => {
  switch (request.status) {
    case "pending_documents":
      return "Document attendu";
    case "pending_payment":
      return "Paiement attendu";
    case "ready_for_review":
      return "À contrôler";
    case "document_rejected":
      return "Document refusé";
    case "approved":
      return "Dossier validé";
    case "licensed":
      return "Licence enregistrée";
    case "cancelled":
      return "Annulé";
  }
};

export function AdminLicencesPage({
  scopedClub,
}: { scopedClub?: { clubId: string; clubName: string } } = {}) {
  const { access: localAccess } = useAdminAccess();
  const access = scopedClub ?? localAccess;
  const scopedClubId = scopedClub?.clubId;
  const canManageReaders =
    Boolean(scopedClubId) ||
    Boolean(
      localAccess?.permissions.includes(ADMIN_PERMISSIONS.members) &&
      localAccess.permissions.includes(ADMIN_PERMISSIONS.settings),
    );
  const location = useLocation();
  const clubQuery = new URLSearchParams(location.search).get("club");
  const seasonPath =
    ROUTES.adminClubSeasons +
    (clubQuery ? "?club=" + encodeURIComponent(clubQuery) : "");
  const pendingExport = useRef<Window | null>(null);
  const [tab, setTab] = useState<Tab>("requests");
  const [settings, setSettings] = useState<AdminLicenceSettings | null>(null);
  const [requests, setRequests] = useState<AdminLicenceRequest[]>([]);
  const [seasonId, setSeasonId] = useState("");
  const [requestsSeasonId, setRequestsSeasonId] = useState("");
  const [requestFilter, setRequestFilter] = useState<RequestFilter>("all");
  const [search, setSearch] = useState("");
  const [ascending, setAscending] = useState(true);
  const [summaries, setSummaries] = useState<AdminLicenceCampaignSummary[]>([]);
  const [summaryError, setSummaryError] = useState("");
  const [campaignOpen, setCampaignOpen] = useState(false);
  const [reviewDetails, setReviewDetails] = useState<ReviewDetailsDraft | null>(
    null,
  );
  const [documentRequestId, setDocumentRequestId] = useState<string | null>(
    null,
  );
  const [missingMembers, setMissingMembers] = useState<{
    clubId: string;
    seasonId: string;
    requestSnapshot: AdminLicenceRequest[];
    members: LicenceMemberWithoutRequest[];
    error: string | null;
  } | null>(null);
  const [paymentDraft, setPaymentDraft] = useState<{
    requestId: string;
    action: "record" | "cancel";
  } | null>(null);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");

  const load = async () => {
    setLoading(true);
    setError("");
    try {
      const [nextSettings, nextRequests] = await Promise.all([
        licenceService.getAdminSettings(scopedClubId),
        licenceService.listAdminRequests(scopedClubId),
      ]);
      if (nextSettings.clubId !== access?.clubId)
        throw new Error("Le club sélectionné ne correspond pas à la réponse.");
      setSettings(nextSettings);
      setRequests(nextRequests);
      setRequestsSeasonId(
        (current) =>
          (nextSettings.seasons.some((season) => season.id === current)
            ? current
            : nextSettings.seasons.find((season) =>
                nextSettings.campaigns.some(
                  (item) => item.seasonId === season.id && item.isOpen,
                ),
              )?.id) ||
          nextSettings.seasons.find((season) => season.isActive)?.id ||
          nextSettings.seasons[0]?.id ||
          "",
      );
      setSummaryError("");
      setSummaries([]);
      try {
        setSummaries(
          await licenceService.getAdminCampaignSummary(
            nextSettings.clubId,
            scopedClubId,
          ),
        );
      } catch {
        setSummaryError("Indicateurs financiers et historiques indisponibles.");
      }
      setSeasonId(
        (current) =>
          current ||
          nextSettings.seasons.find((season) => season.isActive)?.id ||
          nextSettings.seasons[0]?.id ||
          "",
      );
    } catch (caught) {
      setError(
        caught instanceof Error
          ? caught.message
          : "Impossible de charger les licences.",
      );
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    void load();
  }, []);

  useEffect(
    () => () => {
      pendingExport.current?.close();
      pendingExport.current = null;
    },
    [access?.clubId],
  );

  const campaign = useMemo(
    () =>
      settings?.campaigns.find((item) => item.seasonId === seasonId) ?? null,
    [settings, seasonId],
  );

  useEffect(() => {
    setCampaignOpen(campaign?.isOpen ?? false);
  }, [campaign?.isOpen, campaign?.updatedAt, seasonId]);

  const rosterClubId = access?.clubId;
  useEffect(() => {
    if (!rosterClubId || !requestsSeasonId || settings?.clubId !== rosterClubId)
      return;
    let cancelled = false;
    const snapshot = requests;
    void licenceService
      .listMembersWithoutRequest(rosterClubId, requestsSeasonId)
      .then((members) => {
        if (!cancelled)
          setMissingMembers({
            clubId: rosterClubId,
            seasonId: requestsSeasonId,
            requestSnapshot: snapshot,
            members,
            error: null,
          });
      })
      .catch((caught) => {
        if (!cancelled)
          setMissingMembers({
            clubId: rosterClubId,
            seasonId: requestsSeasonId,
            requestSnapshot: snapshot,
            members: [],
            error:
              caught instanceof Error
                ? caught.message
                : "Impossible de charger les licenciés sans dossier.",
          });
      });
    return () => {
      cancelled = true;
    };
  }, [rosterClubId, requestsSeasonId, requests, settings?.clubId]);

  const rosterResult =
    missingMembers &&
    missingMembers.clubId === rosterClubId &&
    missingMembers.seasonId === requestsSeasonId &&
    missingMembers.requestSnapshot === requests
      ? missingMembers
      : null;
  const rosterReady = Boolean(rosterResult && !rosterResult.error);
  const paymentMethods = settings?.paymentMethods ?? [];
  const templateRequired = campaignOpen && !campaign?.applicationFormPath;
  const seasonRequests = requests.filter(
    (request) => request.seasonId === requestsSeasonId,
  );
  const paymentRequest = seasonRequests.find(
    (request) => request.id === paymentDraft?.requestId,
  );
  const documentRequest = seasonRequests.find(
    (request) => request.id === documentRequestId,
  );
  const quickActionRef = useRef<HTMLDivElement>(null);
  useEffect(() => {
    if (!loading && (paymentDraft || documentRequestId))
      quickActionRef.current?.scrollIntoView({
        block: "start",
        behavior: "smooth",
      });
  }, [loading, paymentDraft, documentRequestId]);
  const activeRequests = seasonRequests.filter(
    (request) => request.status !== "cancelled",
  );
  const roster = buildLicenceRoster(
    seasonRequests,
    rosterResult?.members ?? [],
  );
  const visibleRows = licenceRosterRows(
    roster,
    requestFilter,
    search,
    ascending,
  );
  const noDossierCount = roster.filter((row) => row.kind === "member").length;
  const summary = summaries.find((item) => item.seasonId === requestsSeasonId);
  const requestCampaign = settings?.campaigns.find(
    (item) => item.seasonId === requestsSeasonId,
  );
  const expectedCents = activeRequests.reduce(
    (total, request) => total + request.amountCents,
    0,
  );
  const firstApplications = activeRequests.filter(
    (request) => request.type === "first_application",
  );
  const firstApplicationCents = firstApplications.reduce(
    (total, request) => total + request.amountCents,
    0,
  );
  const renewalObjective =
    summary?.previousLicensed != null && requestCampaign
      ? summary.previousLicensed * requestCampaign.renewalPriceCents
      : null;
  const financialProgress =
    summary && expectedCents > 0
      ? Math.min(100, (100 * summary.receivedCents) / expectedCents)
      : 0;
  const counters: Array<{
    label: string;
    filter: RequestFilter;
    count: number | null;
  }> = [
    {
      label: "Tous les licenciés",
      filter: "all",
      count: rosterReady ? roster.length : null,
    },
    {
      label: "Dossiers initiés",
      filter: "initiated",
      count: seasonRequests.length,
    },
    {
      label: "Sans dossier",
      filter: "no_dossier",
      count: rosterReady ? noDossierCount : null,
    },
    {
      label: "En cours",
      filter: "in_progress",
      count: seasonRequests.filter(inProgress).length,
    },
    ...(
      [
        ["Document attendu", "pending_documents"],
        ["Paiement attendu", "pending_payment"],
        ["À contrôler", "ready_for_review"],
        ["Document refusé", "document_rejected"],
        ["Dossiers validés", "approved"],
        ["Licences enregistrées", "licensed"],
        ["Annulées", "cancelled"],
      ] as const
    ).map(([label, filter]) => ({
      label,
      filter,
      count:
        filter === "licensed" && !rosterReady
          ? null
          : licenceRosterRows(roster, filter, "").length,
    })),
  ];

  const createRenewal = async (member: LicenceRenewalCandidate) => {
    if (!access || !requestCampaign || busy) return;
    setBusy(true);
    setError("");
    setMessage("");
    try {
      const id = await licenceService.createAdminRenewal(
        access.clubId,
        requestsSeasonId,
        member.id,
      );
      setRequestFilter("all");
      setDocumentRequestId(null);
      setPaymentDraft({ requestId: id, action: "record" });
      setMessage(
        "Dossier créé. Vous pouvez enregistrer le règlement et le document.",
      );
      await load();
    } catch (caught) {
      setError(
        caught instanceof Error
          ? caught.message
          : "Impossible de créer le dossier.",
      );
    } finally {
      setBusy(false);
    }
  };

  const saveManualPayment = async (
    event: FormEvent<HTMLFormElement>,
    request: AdminLicenceRequest,
  ) => {
    event.preventDefault();
    if (!access || busy || paymentDraft?.requestId !== request.id) return;
    const form = new FormData(event.currentTarget);
    const action = paymentDraft.action;
    setBusy(true);
    setError("");
    setMessage("");
    try {
      await licenceService.setManualPayment(
        access.clubId,
        request.id,
        action,
        action === "record" ? String(form.get("method")) : null,
        action === "record" ? String(form.get("paidOn")) : null,
        String(form.get("note") ?? "").trim(),
      );
      setPaymentDraft(null);
      setMessage(
        action === "record"
          ? "Règlement hors application enregistré."
          : "Saisie annulée. Aucun remboursement n’a été effectué.",
      );
      await load();
    } catch (caught) {
      setError(
        caught instanceof Error
          ? caught.message
          : "Impossible de modifier le règlement.",
      );
    } finally {
      setBusy(false);
    }
  };

  const exportLicences = async (kind: LicenceExportKind) => {
    if (
      pendingExport.current ||
      busy ||
      loading ||
      !settings ||
      !access ||
      settings.clubId !== access.clubId ||
      !requestsSeasonId
    )
      return;

    setError("");
    setMessage("");
    // Open during the click to avoid popup blockers, including on mobile.
    const popup = window.open("", "_blank");
    if (!popup || popup.closed) {
      setError("Autorisez les nouvelles fenêtres pour exporter les licences.");
      return;
    }
    pendingExport.current = popup;
    setBusy(true);
    try {
      popup.opener = null;
      popup.document.title = "Préparation de la liste des licences";
      popup.document.body.textContent = "Actualisation des dossiers…";
      // Recheck the authorized club and obtain current payment/validation states.
      const [currentSettings, currentRequests] = await Promise.all([
        licenceService.getAdminSettings(scopedClubId),
        licenceService.listAdminRequests(scopedClubId),
      ]);
      if (pendingExport.current !== popup || popup.closed) return;
      const season = currentSettings.seasons.find(
        (item) => item.id === requestsSeasonId,
      );
      if (currentSettings.clubId !== access.clubId || !season)
        throw new Error("Le club ou la saison sélectionnée a changé.");
      const html = buildLicencePrintHtml({
        clubName: access.clubName,
        seasonId: season.id,
        seasonName: season.name,
        kind,
        requests: currentRequests,
        generatedAt: new Date(),
      });
      popup.document.open();
      popup.document.write(html);
      popup.document.close();
      popup.document
        .getElementById("licence-print-button")
        ?.addEventListener("click", () => popup.print());
      popup.focus();
    } catch (caught) {
      if (pendingExport.current === popup) {
        popup.close();
        setError(
          caught instanceof Error
            ? caught.message
            : "Impossible d’exporter les licences.",
        );
      }
    } finally {
      if (pendingExport.current === popup) {
        pendingExport.current = null;
        setBusy(false);
      }
    }
  };

  const saveSettings = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    if (!settings || !seasonId) return;
    const form = new FormData(event.currentTarget);
    const renewalPrice = Math.round(
      Number(form.get("renewalPrice") || 0) * 100,
    );
    const firstPrice = Math.round(Number(form.get("firstPrice") || 0) * 100);
    const opensAt = String(form.get("opensAt") || "");
    const closesAt = String(form.get("closesAt") || "");
    const paymentMode = form.get("paymentMode");
    if (paymentMode !== "helloasso" && paymentMode !== "stripe") {
      setError("Configurez un moyen de paiement pour le club.");
      return;
    }
    const template = (
      event.currentTarget.elements.namedItem("template") as HTMLInputElement
    ).files?.[0];

    setBusy(true);
    setError("");
    setMessage("");
    try {
      let applicationFormPath = campaign?.applicationFormPath ?? null;
      if (template) {
        if (template.type !== "application/pdf") {
          throw new Error(
            "Le formulaire de première licence doit être un PDF.",
          );
        }
        applicationFormPath = await licenceService.uploadTemplate(
          settings.clubId,
          seasonId,
          template,
        );
      }
      await licenceService.saveCampaign(
        {
          seasonId,
          isOpen: form.get("isOpen") === "on",
          renewalPriceCents: renewalPrice,
          firstApplicationPriceCents: firstPrice,
          opensAt: opensAt ? localInputToStoredDateTime(opensAt) : null,
          closesAt: closesAt ? localInputToStoredDateTime(closesAt) : null,
          applicationFormPath,
          instructions: String(form.get("instructions") || "").trim() || null,
          paymentMode,
        },
        scopedClubId,
      );
      setMessage("Paramètres de licence enregistrés.");
      await load();
    } catch (caught) {
      setError(
        caught instanceof Error
          ? caught.message
          : "Impossible d’enregistrer les paramètres.",
      );
    } finally {
      setBusy(false);
    }
  };

  const openDocument = async (request: AdminLicenceRequest) => {
    if (!request.documentPath) return;
    setBusy(true);
    setError("");
    try {
      window.open(
        await licenceService.getDocumentUrl(request.documentPath, scopedClubId),
        "_blank",
        "noopener,noreferrer",
      );
    } catch (caught) {
      setError(
        caught instanceof Error
          ? caught.message
          : "Impossible d’ouvrir le document.",
      );
    } finally {
      setBusy(false);
    }
  };

  const uploadDocument = async (
    event: FormEvent<HTMLFormElement>,
    request: AdminLicenceRequest,
  ) => {
    event.preventDefault();
    if (busy) return;
    const file = (
      event.currentTarget.elements.namedItem("document") as HTMLInputElement
    ).files?.[0];
    if (!file) return;
    setBusy(true);
    setError("");
    setMessage("");
    try {
      await licenceService.uploadAdminDocument(request, file, scopedClubId);
      setDocumentRequestId(null);
      setMessage("Document enregistré. Le paiement reste inchangé.");
      await load();
    } catch (caught) {
      setError(
        caught instanceof Error
          ? caught.message
          : "Impossible d’enregistrer le document.",
      );
    } finally {
      setBusy(false);
    }
  };

  const review = async (
    request: AdminLicenceRequest,
    action: "approve" | "reject" | "mark_licensed",
    reason?: string,
    licenceNumber?: string,
  ) => {
    setBusy(true);
    setError("");
    setMessage("");
    try {
      await licenceService.review(
        request.id,
        action,
        reason,
        licenceNumber,
        scopedClubId,
      );
      setReviewDetails(null);
      setMessage(
        action === "reject"
          ? "Le joueur devra remplacer son document."
          : action === "approve"
            ? "Dossier validé par le club."
            : "Licence enregistrée pour la saison.",
      );
      await load();
    } catch (caught) {
      setError(
        caught instanceof Error
          ? caught.message
          : "Impossible de traiter le dossier.",
      );
    } finally {
      setBusy(false);
    }
  };

  const submitReviewDetails = async (
    event: FormEvent<HTMLFormElement>,
    request: AdminLicenceRequest,
  ) => {
    event.preventDefault();
    if (!reviewDetails || reviewDetails.requestId !== request.id) return;
    const value = reviewDetails.value.trim();
    if (!value) return;

    if (reviewDetails.action === "reject") {
      await review(request, "reject", value);
      return;
    }
    await review(request, "mark_licensed", undefined, value);
  };

  return (
    <section className="admin-licences">
      <header className="admin-licences__header">
        <div>
          <p className="eyebrow">Licenciés</p>
          <h1>Licences</h1>
          <p>
            Suivez les renouvellements et les premières demandes de licence.
          </p>
        </div>
        <nav aria-label="Sections licences">
          <button
            className={tab === "requests" ? "active" : "secondary"}
            onClick={() => setTab("requests")}
          >
            <FileCheck2 aria-hidden="true" /> Dossiers
          </button>
          <button
            className={tab === "settings" ? "active" : "secondary"}
            onClick={() => setTab("settings")}
          >
            <Settings aria-hidden="true" /> Configurer la campagne
          </button>
          {canManageReaders && (
            <button
              className={tab === "preview" ? "active" : "secondary"}
              onClick={() => setTab("preview")}
            >
              <Eye aria-hidden="true" /> Aperçu lecteur
            </button>
          )}
          {canManageReaders && (
            <button
              className={tab === "access" ? "active" : "secondary"}
              onClick={() => setTab("access")}
            >
              Gérer les accès
            </button>
          )}
        </nav>
      </header>

      {error && (
        <p
          className="admin-licences__alert admin-licences__alert--error"
          role="alert"
        >
          {error}
        </p>
      )}
      {message && (
        <p className="admin-licences__alert" role="status">
          {message}
        </p>
      )}

      {!loading && tab === "requests" && settings && (
        <section
          className="admin-licences__panel admin-licences__dashboard"
          aria-label="Suivi de la campagne"
        >
          <div className="admin-licences__dashboard-heading">
            <h2>Suivi de la campagne</h2>
            <label>
              Saison des dossiers
              <select
                value={requestsSeasonId}
                disabled={busy}
                onChange={(event) => {
                  setRequestsSeasonId(event.target.value);
                  setRequestFilter("all");
                  setPaymentDraft(null);
                  setDocumentRequestId(null);
                }}
              >
                {settings.seasons.map((season) => (
                  <option key={season.id} value={season.id}>
                    {season.name}
                  </option>
                ))}
              </select>
            </label>
            <button
              type="button"
              className="secondary"
              disabled={busy}
              onClick={() => void load()}
            >
              Actualiser
            </button>
          </div>
          <div className="admin-licences__export-actions">
            <button
              type="button"
              className="secondary"
              disabled={
                busy || !requestsSeasonId || settings.clubId !== access?.clubId
              }
              onClick={() => void exportLicences("validated")}
            >
              <Download aria-hidden="true" /> PDF · Payées et validées
            </button>
            <button
              type="button"
              className="secondary"
              disabled={
                busy || !requestsSeasonId || settings.clubId !== access?.clubId
              }
              onClick={() => void exportLicences("paid_only")}
            >
              <Download aria-hidden="true" /> PDF · Payées non validées
            </button>
          </div>
          <small>
            Les exports couvrent toute la saison sélectionnée, sans appliquer
            les filtres de recherche. Enregistrez le PDF depuis le document
            imprimable.
          </small>
          <div className="admin-licences__metrics">
            {counters.map(({ label, filter, count }) => (
              <button
                key={filter}
                type="button"
                className="secondary admin-licences__metric"
                aria-pressed={requestFilter === filter}
                onClick={() => setRequestFilter(filter)}
              >
                <span>{label}</span>
                <strong>{count ?? "—"}</strong>
              </button>
            ))}
          </div>
          <small className="admin-licences__metric-note">
            Les demandes en cours regroupent les documents et paiements
            attendus, les documents refusés et les dossiers à contrôler.
          </small>
          <p>
            {activeRequests.length - firstApplications.length} renouvellement(s)
            · {firstApplications.length} première(s) demande(s) ·{" "}
            {
              activeRequests.filter(
                (request) => request.paymentStatus === "paid",
              ).length
            }{" "}
            dossier(s) avec paiement enregistré
          </p>
          {summaryError && <p role="status">{summaryError}</p>}
          {summary && (
            <>
              <h3>Objectif de renouvellement</h3>
              {summary.previousLicensed == null ? (
                <p>Aucune saison précédente disponible pour la comparaison.</p>
              ) : (
                <>
                  <p>Saison de référence : {summary.previousSeasonName}</p>
                  <dl className="admin-licences__metrics">
                    <div>
                      <dt>Licenciés attendus (base historique)</dt>
                      <dd>{summary.previousLicensed}</dd>
                    </div>
                    <div>
                      <dt>Anciens licenciés renouvelés</dt>
                      <dd>{summary.previousRenewed}</dd>
                    </div>
                    <div>
                      <dt>Anciens licenciés sans demande ni renouvellement</dt>
                      <dd>{summary.previousNotStarted}</dd>
                    </div>
                    <div>
                      <dt>Licenciés de la saison (tous)</dt>
                      <dd>{summary.currentLicensed}</dd>
                    </div>
                  </dl>
                  <small>
                    La référence historique ne constitue pas un engagement à
                    renouveler. Les licences enregistrées hors campagne sont
                    incluses dans les effectifs de saison.
                  </small>
                </>
              )}
              <h3>Suivi financier</h3>
              <dl className="admin-licences__metrics">
                <div>
                  <dt>Attendu sur les dossiers actifs</dt>
                  <dd>{euro(expectedCents)}</dd>
                </div>
                <div>
                  <dt>Réglé (en ligne et hors application)</dt>
                  <dd>{euro(summary.receivedCents)}</dd>
                </div>
                <div>
                  <dt>Reste à percevoir sur les dossiers actifs</dt>
                  <dd>{euro(summary.remainingCents)}</dd>
                </div>
                {renewalObjective != null && (
                  <>
                    <div>
                      <dt>Objectif si tous les anciens renouvellent</dt>
                      <dd>{euro(renewalObjective)}</dd>
                    </div>
                    <div>
                      <dt>Objectif avec les premières demandes</dt>
                      <dd>{euro(renewalObjective + firstApplicationCents)}</dd>
                    </div>
                  </>
                )}
              </dl>
              <progress
                max={100}
                value={financialProgress}
                aria-label="Part réglée des dossiers actifs"
              />
              <small>
                {Math.round(financialProgress)} % du montant attendu sur les
                dossiers actifs réglé. Les paiements simulés et les dossiers
                annulés sont exclus du montant réel affiché.
              </small>
              {summary.simulatedCents > 0 && (
                <p>Paiements simulés : {euro(summary.simulatedCents)}</p>
              )}
              {summary.cancelledReceivedCents > 0 && (
                <p>
                  Paiements réels sur dossiers annulés :{" "}
                  {euro(summary.cancelledReceivedCents)}
                </p>
              )}
            </>
          )}
        </section>
      )}

      {loading ? (
        <p role="status">Chargement…</p>
      ) : tab === "preview" ? (
        canManageReaders && access && settings?.clubId === access.clubId ? (
          <section className="admin-licences__panel admin-licences__panel--reader-preview">
            <p>
              Aperçu de la vue du lecteur, sans attribution de droit
              supplémentaire.
            </p>
            <LicenceReadView
              key={access.clubId}
              preview
              access={[
                {
                  clubId: access.clubId,
                  clubName: access.clubName,
                  seasons: settings.seasons
                    .filter((season) =>
                      settings.campaigns.some(
                        (item) => item.seasonId === season.id,
                      ),
                    )
                    .sort(
                      (a, b) =>
                        b.startsOn.localeCompare(a.startsOn) ||
                        a.id.localeCompare(b.id),
                    ),
                },
              ]}
            />
          </section>
        ) : (
          <p role="alert">Aperçu non autorisé ou indisponible.</p>
        )
      ) : tab === "access" ? (
        canManageReaders && access ? (
          <LicenceReadAccessPanel key={access.clubId} clubId={access.clubId} />
        ) : (
          <p role="alert">Gestion des accès non autorisée.</p>
        )
      ) : tab === "settings" ? (
        <form
          className="admin-licences__panel"
          onSubmit={(event) => void saveSettings(event)}
        >
          <RequiredFieldsNotice />
          <div className="admin-licences__season-row">
            <label>
              <span>
                Saison <RequiredFieldMark />
              </span>
              <select
                value={seasonId}
                onChange={(event) => setSeasonId(event.target.value)}
                required
              >
                {settings?.seasons.map((season) => (
                  <option key={season.id} value={season.id}>
                    {season.name}
                    {season.isActive ? " · active" : ""}
                  </option>
                ))}
              </select>
            </label>
            <div className="admin-licences__season-actions">
              <span>
                Les saisons sont libres : 2027, 2026-2027 ou toute autre période
                définie par le club.
              </span>
              <Link className="secondary" to={seasonPath}>
                <CalendarPlus aria-hidden="true" /> Créer / gérer les saisons
              </Link>
            </div>
          </div>

          <div className="admin-licences__form-grid">
            <label>
              <span>
                Tarif renouvellement (€) <RequiredFieldMark />
              </span>
              <input
                name="renewalPrice"
                type="number"
                min="0"
                step="0.01"
                defaultValue={campaign ? campaign.renewalPriceCents / 100 : ""}
                key={`renewal-${seasonId}-${campaign?.updatedAt ?? "new"}`}
                required
              />
            </label>
            <label>
              <span>
                Tarif première licence (€) <RequiredFieldMark />
              </span>
              <input
                name="firstPrice"
                type="number"
                min="0"
                step="0.01"
                defaultValue={
                  campaign ? campaign.firstApplicationPriceCents / 100 : ""
                }
                key={`first-${seasonId}-${campaign?.updatedAt ?? "new"}`}
                required
              />
            </label>
            <label>
              Paiement de la licence
              <select
                name="paymentMode"
                defaultValue={
                  campaign?.paymentMode !== "test" && campaign?.paymentMode
                    ? campaign.paymentMode
                    : (paymentMethods[0] ?? "")
                }
                required
                key={`payment-${seasonId}-${campaign?.updatedAt ?? "new"}`}
              >
                <option value="" disabled>
                  Choisir un moyen de paiement
                </option>
                {paymentMethods.includes("helloasso") && (
                  <option value="helloasso">
                    HelloAsso officiel · paiement réel
                  </option>
                )}
                {paymentMethods.includes("stripe") && (
                  <option value="stripe">Stripe · paiement par carte</option>
                )}
                {campaign?.paymentMode &&
                  campaign.paymentMode !== "test" &&
                  !paymentMethods.includes(campaign.paymentMode) && (
                    <option value={campaign.paymentMode}>
                      {campaign.paymentMode === "stripe"
                        ? "Stripe"
                        : "HelloAsso"}{" "}
                      · indisponible
                    </option>
                  )}
              </select>
              <small>
                Ce réglage concerne uniquement les licences, pas les
                réservations. Seuls les prestataires configurés pour le club
                sont proposés.
                {paymentMethods.length === 0 &&
                  " Configurez un prestataire dans les paramètres de paiement."}
              </small>
            </label>
            <label>
              Ouverture
              <input
                name="opensAt"
                type="datetime-local"
                defaultValue={
                  campaign?.opensAt
                    ? storedDateTimeToLocalInput(campaign.opensAt)
                    : ""
                }
                key={`open-${seasonId}-${campaign?.updatedAt ?? "new"}`}
              />
            </label>
            <label>
              Clôture
              <input
                name="closesAt"
                type="datetime-local"
                defaultValue={
                  campaign?.closesAt
                    ? storedDateTimeToLocalInput(campaign.closesAt)
                    : ""
                }
                key={`close-${seasonId}-${campaign?.updatedAt ?? "new"}`}
              />
            </label>
            <label>
              <span>
                Formulaire première licence (PDF)
                {templateRequired && <RequiredFieldMark />}
              </span>
              <input
                name="template"
                type="file"
                accept="application/pdf"
                required={templateRequired}
              />
              <small>
                {campaign?.applicationFormPath
                  ? "Un formulaire est déjà enregistré."
                  : templateRequired
                    ? "Ce PDF est obligatoire pour ouvrir la campagne."
                    : "Aucun formulaire enregistré."}
              </small>
            </label>
          </div>
          <label>
            Instructions pour les joueurs
            <textarea
              name="instructions"
              rows={4}
              defaultValue={campaign?.instructions ?? ""}
              key={`instructions-${seasonId}-${campaign?.updatedAt ?? "new"}`}
            />
          </label>
          <label className="admin-licences__switch">
            <input
              name="isOpen"
              type="checkbox"
              checked={campaignOpen}
              onChange={(event) => setCampaignOpen(event.target.checked)}
            />
            Ouvrir la campagne aux joueurs
          </label>
          <footer>
            <button disabled={busy || !seasonId}>Enregistrer</button>
          </footer>
        </form>
      ) : (
        <div className="admin-licences__requests">
          <div className="admin-licences__toolbar">
            <label>
              Rechercher un licencié
              <input
                type="search"
                placeholder="Nom, prénom, e-mail ou licence"
                value={search}
                onChange={(event) => setSearch(event.target.value)}
              />
            </label>
            <span role="status">
              {visibleRows.length} licencié(s)
              {!rosterReady && " · liste partielle"}
            </span>
          </div>
          {rosterResult?.error ? (
            <p
              className="admin-licences__alert admin-licences__alert--error"
              role="alert"
            >
              La liste des licenciés sans dossier n’a pas pu être chargée.
              Actualisez pour réessayer.
            </p>
          ) : !rosterReady && requestsSeasonId ? (
            <p role="status">Chargement des licenciés sans dossier…</p>
          ) : null}
          {(paymentRequest || documentRequest) && (
            <div className="admin-licences__quick-actions" ref={quickActionRef}>
              {paymentDraft && paymentRequest && inProgress(paymentRequest) && (
                <form
                  key={paymentRequest.id + paymentDraft.action}
                  className="admin-licences__panel admin-licences__quick-action"
                  onSubmit={(event) =>
                    void saveManualPayment(event, paymentRequest)
                  }
                >
                  <h3>
                    {paymentDraft.action === "record"
                      ? "Enregistrer un règlement hors application"
                      : "Annuler la saisie du règlement"}
                  </h3>
                  <p>
                    <strong>
                      {paymentRequest.lastName} {paymentRequest.firstName}
                    </strong>
                  </p>
                  {paymentDraft.action === "record" ? (
                    <>
                      <p>
                        Montant intégral reçu :{" "}
                        <strong>{euro(paymentRequest.amountCents)}</strong>.
                        Aucun débit ne sera déclenché.
                      </p>
                      <div className="admin-licences__form-grid">
                        <label>
                          Mode de règlement
                          <select name="method" required defaultValue="">
                            <option value="" disabled>
                              Choisir
                            </option>
                            {Object.entries(manualMethods).map(
                              ([key, label]) => (
                                <option key={key} value={key}>
                                  {label}
                                </option>
                              ),
                            )}
                          </select>
                        </label>
                        <label>
                          Date de règlement
                          <input
                            type="date"
                            name="paidOn"
                            defaultValue={localToday()}
                            max={localToday()}
                            required
                          />
                        </label>
                      </div>
                      <label className="admin-licences__switch">
                        <input type="checkbox" required />
                        Je confirme avoir reçu l'intégralité du règlement.
                      </label>
                    </>
                  ) : (
                    <p>
                      Cette action corrige le suivi administratif uniquement,
                      sans remboursement.
                    </p>
                  )}
                  <label>
                    {paymentDraft.action === "record"
                      ? "Note (facultative)"
                      : "Motif de l’annulation"}
                    <textarea
                      name="note"
                      rows={2}
                      maxLength={500}
                      required={paymentDraft.action === "cancel"}
                    />
                  </label>
                  <footer>
                    <button type="submit" disabled={busy}>
                      {paymentDraft.action === "record"
                        ? "Confirmer le règlement"
                        : "Confirmer l’annulation"}
                    </button>
                    <button
                      type="button"
                      className="secondary"
                      disabled={busy}
                      onClick={() => setPaymentDraft(null)}
                    >
                      Fermer
                    </button>
                  </footer>
                </form>
              )}
              {documentRequest && inProgress(documentRequest) && (
                <form
                  key={documentRequest.id}
                  className="admin-licences__panel admin-licences__quick-action"
                  onSubmit={(event) =>
                    void uploadDocument(event, documentRequest)
                  }
                >
                  <h3>
                    Document · {documentRequest.lastName}{" "}
                    {documentRequest.firstName}
                  </h3>
                  <label>
                    Choisir un justificatif (PDF ou image)
                    <input
                      name="document"
                      type="file"
                      accept="application/pdf,image/jpeg,image/png,image/webp"
                      required
                    />
                  </label>
                  <footer>
                    <button type="submit" disabled={busy}>
                      Enregistrer le document
                    </button>
                    <button
                      type="button"
                      className="secondary"
                      disabled={busy}
                      onClick={() => setDocumentRequestId(null)}
                    >
                      Annuler
                    </button>
                  </footer>
                </form>
              )}
            </div>
          )}
          <div className="admin-licences__table-scroll">
            <table className="admin-licences__table">
              <thead>
                <tr>
                  <th
                    scope="col"
                    aria-sort={ascending ? "ascending" : "descending"}
                  >
                    <button
                      type="button"
                      className="secondary"
                      onClick={() => setAscending((value) => !value)}
                    >
                      Licencié {ascending ? "↑" : "↓"}
                    </button>
                  </th>
                  <th scope="col">Type</th>
                  <th scope="col">Document</th>
                  <th scope="col">Paiement</th>
                  <th scope="col">Statut</th>
                  <th scope="col">Actions</th>
                </tr>
              </thead>
              <tbody>
                {visibleRows.length === 0 && rosterReady && (
                  <tr>
                    <td colSpan={6}>Aucun licencié pour cette sélection.</td>
                  </tr>
                )}
                {visibleRows.map((row) => {
                  if (row.kind === "member") {
                    const member = row.member;
                    return (
                      <tr
                        key={`member-${member.id}`}
                        className="admin-licences__without-request"
                      >
                        <th scope="row">
                          {member.lastName} {member.firstName}
                          <small>
                            Licence {member.licenceNumber}
                            {!member.isActive && " · Fiche inactive"}
                          </small>
                        </th>
                        <td>Renouv.</td>
                        <td>
                          <span className="admin-licences__state admin-licences__state--neutral">
                            Non renseigné
                          </span>
                        </td>
                        <td>
                          <span className="admin-licences__state admin-licences__state--neutral">
                            Non renseigné
                          </span>
                        </td>
                        <td>
                          <strong
                            className="admin-licences__state"
                            data-state={
                              member.registered ? "success" : "warning"
                            }
                          >
                            {member.registered
                              ? "Licence enregistrée"
                              : "Sans démarche"}
                          </strong>
                          {member.registered && <small>Sans dossier</small>}
                        </td>
                        <td>
                          <div className="admin-licences__row-actions">
                            {member.isActive ? (
                              <button
                                type="button"
                                className="secondary"
                                disabled={
                                  busy ||
                                  !requestCampaign ||
                                  requestCampaign.renewalPriceCents <= 0
                                }
                                title={
                                  !requestCampaign
                                    ? "Configurez d’abord la campagne"
                                    : requestCampaign.renewalPriceCents <= 0
                                      ? "Configurez le tarif de renouvellement"
                                      : undefined
                                }
                                onClick={() => void createRenewal(member)}
                              >
                                Créer le dossier
                              </button>
                            ) : (
                              <small>Fiche inactive</small>
                            )}
                          </div>
                        </td>
                      </tr>
                    );
                  }
                  const request = row.request;
                  return (
                    <Fragment key={`request-${request.id}`}>
                      <tr>
                        <th scope="row">
                          {request.lastName} {request.firstName}
                          <small>
                            {request.licenceNumber
                              ? `Licence ${request.licenceNumber}`
                              : request.email}
                          </small>
                        </th>
                        <td title={typeLabel(request)}>
                          {request.type === "renewal" ? "Renouv." : "Première"}
                        </td>
                        <td>
                          <span
                            className="admin-licences__state"
                            data-state={
                              request.status === "document_rejected"
                                ? "warning"
                                : request.documentPath
                                  ? "success"
                                  : "warning"
                            }
                          >
                            {request.status === "document_rejected"
                              ? "Refusé"
                              : request.documentPath
                                ? "Reçu"
                                : "Manquant"}
                          </span>
                          {request.documentOriginalName && (
                            <small title={request.documentOriginalName}>
                              {request.documentOriginalName}
                            </small>
                          )}
                        </td>
                        <td>
                          <span
                            className="admin-licences__state"
                            data-state={
                              request.paymentStatus === "paid"
                                ? "success"
                                : "warning"
                            }
                          >
                            {request.paymentStatus === "paid"
                              ? request.paymentProvider === "manual"
                                ? "Payé hors appli"
                                : "Payé"
                              : request.paymentStatus === "refunded"
                                ? "Remboursé"
                                : request.status === "cancelled"
                                  ? "Annulé"
                                  : "À régler"}
                          </span>
                          <small>
                            {euro(request.amountCents)}
                            {request.paymentStatus === "paid" &&
                            request.manualPaymentMethod
                              ? ` · ${manualMethods[request.manualPaymentMethod]}`
                              : ""}
                          </small>
                        </td>
                        <td>
                          <strong>{statusLabel(request)}</strong>
                          {request.rejectionReason && (
                            <small className="admin-licences__warning">
                              <FileWarning aria-hidden="true" />{" "}
                              {request.rejectionReason}
                            </small>
                          )}
                        </td>
                        <td>
                          <div className="admin-licences__row-actions">
                            {request.documentPath && (
                              <button
                                className="secondary"
                                disabled={busy}
                                onClick={() => void openDocument(request)}
                              >
                                <Download aria-hidden="true" /> Voir
                              </button>
                            )}
                            {!["approved", "licensed", "cancelled"].includes(
                              request.status,
                            ) && (
                              <button
                                type="button"
                                className="secondary"
                                disabled={busy}
                                onClick={() => {
                                  setPaymentDraft(null);
                                  setDocumentRequestId(request.id);
                                }}
                              >
                                {request.documentPath
                                  ? "Remplacer le document"
                                  : "Ajouter un document"}
                              </button>
                            )}
                            {inProgress(request) &&
                              request.paymentStatus !== "paid" && (
                                <button
                                  type="button"
                                  className="secondary"
                                  disabled={busy}
                                  onClick={() =>
                                    setPaymentDraft({
                                      requestId: request.id,
                                      action: "record",
                                    })
                                  }
                                >
                                  Règlement hors appli
                                </button>
                              )}
                            {inProgress(request) &&
                              request.paymentStatus === "paid" &&
                              request.paymentProvider === "manual" && (
                                <button
                                  type="button"
                                  className="secondary"
                                  disabled={busy}
                                  onClick={() =>
                                    setPaymentDraft({
                                      requestId: request.id,
                                      action: "cancel",
                                    })
                                  }
                                >
                                  Annuler la saisie
                                </button>
                              )}
                            {request.status === "ready_for_review" && (
                              <>
                                <button
                                  className="secondary"
                                  disabled={busy}
                                  onClick={() =>
                                    setReviewDetails({
                                      requestId: request.id,
                                      action: "reject",
                                      value: "",
                                    })
                                  }
                                >
                                  Refuser le document
                                </button>
                                <button
                                  disabled={busy}
                                  onClick={() =>
                                    void review(request, "approve")
                                  }
                                >
                                  Valider le dossier
                                </button>
                              </>
                            )}
                            {request.status === "approved" &&
                              (request.type === "renewal" ? (
                                <button
                                  disabled={busy}
                                  onClick={() =>
                                    void review(request, "mark_licensed")
                                  }
                                >
                                  <BadgeCheck aria-hidden="true" />{" "}
                                  {"Confirmer le renouvellement"}
                                </button>
                              ) : (
                                <button
                                  disabled={busy}
                                  onClick={() =>
                                    setReviewDetails({
                                      requestId: request.id,
                                      action: "mark_licensed",
                                      value: "",
                                    })
                                  }
                                >
                                  <BadgeCheck aria-hidden="true" />{" "}
                                  {"Enregistrer la licence"}
                                </button>
                              ))}
                          </div>
                        </td>
                      </tr>
                      {reviewDetails?.requestId === request.id && (
                        <tr>
                          <td colSpan={6}>
                            {reviewDetails?.requestId === request.id && (
                              <form
                                className="admin-licences__panel"
                                onSubmit={(event) =>
                                  void submitReviewDetails(event, request)
                                }
                              >
                                <RequiredFieldsNotice />
                                {reviewDetails.action === "reject" ? (
                                  <label>
                                    <span>
                                      Motif du refus <RequiredFieldMark />
                                    </span>
                                    <textarea
                                      rows={3}
                                      value={reviewDetails.value}
                                      onChange={(event) =>
                                        setReviewDetails((current) =>
                                          current
                                            ? {
                                                ...current,
                                                value: event.target.value,
                                              }
                                            : current,
                                        )
                                      }
                                      required
                                      autoFocus
                                    />
                                  </label>
                                ) : (
                                  <label>
                                    <span>
                                      Numéro de licence FFPB{" "}
                                      <RequiredFieldMark />
                                    </span>
                                    <input
                                      type="text"
                                      inputMode="numeric"
                                      autoComplete="off"
                                      value={reviewDetails.value}
                                      onChange={(event) =>
                                        setReviewDetails((current) =>
                                          current
                                            ? {
                                                ...current,
                                                value: event.target.value,
                                              }
                                            : current,
                                        )
                                      }
                                      required
                                      autoFocus
                                    />
                                  </label>
                                )}
                                <footer>
                                  <button type="submit" disabled={busy}>
                                    Confirmer
                                  </button>
                                  <button
                                    type="button"
                                    className="secondary"
                                    disabled={busy}
                                    onClick={() => setReviewDetails(null)}
                                  >
                                    Annuler
                                  </button>
                                </footer>
                              </form>
                            )}
                          </td>
                        </tr>
                      )}
                    </Fragment>
                  );
                })}
              </tbody>
            </table>
          </div>
        </div>
      )}
    </section>
  );
}
