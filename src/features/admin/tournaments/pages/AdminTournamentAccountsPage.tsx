import { useEffect, useMemo, useRef, useState } from "react";
import {
  adminTournamentAccountService,
  type TournamentAccountAuditRow,
  type TournamentAccountCandidate,
  type TournamentAccountCoverage,
} from "@/features/admin/tournaments/services/adminTournamentAccountService";
import {
  createPlatformTournamentAdminService,
  tournamentAdminService,
  type TournamentSummary,
} from "@/features/admin/tournaments/services/tournamentAdminService";
import "./AdminTournamentAccountsPage.css";

const candidateLabel = (candidate: TournamentAccountCandidate) => {
  const name = [candidate.firstName, candidate.lastName]
    .filter(Boolean)
    .join(" ")
    .trim();
  return name || candidate.displayName || candidate.email || "Compte PILOTOKI";
};

const statusLabel = (status: TournamentAccountAuditRow["status"]) => {
  if (status === "recognized") return "Accès confirmé";
  if (status === "pending_confirmation") {
    return "Compte créé — confirmation email en attente";
  }
  if (status === "probable") return "Compte probable non lié";
  return "Aucun compte trouvé";
};

// prettier-ignore
export function AdminTournamentAccountsPage({ scopedClubId }: { scopedClubId?: string } = {}) {
  const tournamentService = useMemo(() => scopedClubId ? createPlatformTournamentAdminService(scopedClubId) : tournamentAdminService, [scopedClubId]);
  const [tournaments, setTournaments] = useState<TournamentSummary[]>([]);
  const [selectedId, setSelectedId] = useState("");
  const [items, setItems] = useState<TournamentAccountAuditRow[]>([]);
  const [filter, setFilter] = useState<"all" | "attention" | "needsLink">("attention");
  const [coverage, setCoverage] = useState<TournamentAccountCoverage | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");
  const [linking, setLinking] = useState<TournamentAccountAuditRow | null>(null);
  const [candidateSearch, setCandidateSearch] = useState("");
  const [candidates, setCandidates] = useState<TournamentAccountCandidate[]>([]);
  const [selectedProfileId, setSelectedProfileId] = useState("");
  const [searching, setSearching] = useState(false);
  const [saving, setSaving] = useState(false);
  const auditRequestId = useRef(0);

  const loadAudit = async (tournamentId: string) => {
    if (!tournamentId) return false;
    const requestId = ++auditRequestId.current;
    setLoading(true);
    try {
      const audit = await adminTournamentAccountService.list(tournamentId, scopedClubId);
      if (requestId !== auditRequestId.current) return false;
      setItems(audit.items);
      setCoverage(audit.coverage);
      return true;
    } catch (cause) {
      if (requestId !== auditRequestId.current) return false;
      setError(
        cause instanceof Error
          ? cause.message
          : "Impossible de charger le contrôle des comptes.",
      );
      return false;
    } finally {
      if (requestId === auditRequestId.current) setLoading(false);
    }
  };

  useEffect(() => {
    let active = true;
    tournamentService
      .list()
      .then((list) => {
        if (!active) return;
        setTournaments(list);
        const preferred =
          list.find((item) => !["archived", "cancelled"].includes(item.status)) ??
          list[0];
        if (preferred) {
          setSelectedId(preferred.id);
          void loadAudit(preferred.id);
        } else {
          setLoading(false);
        }
      })
      .catch((cause) => {
        if (active) {
          setError(
            cause instanceof Error
              ? cause.message
              : "Impossible de charger le contrôle des comptes.",
          );
          setLoading(false);
        }
      });
    return () => {
      active = false;
      auditRequestId.current += 1;
    };
  }, [tournamentService]);

  const chooseTournament = async (tournamentId: string) => {
    setSelectedId(tournamentId);
    setItems([]);
    setCoverage(null);
    setError("");
    setMessage("");
    setLinking(null);
    await loadAudit(tournamentId);
  };

  useEffect(() => {
    if (!selectedId || linking || saving) return;
    const refresh = () => {
      if (document.visibilityState === "visible") void loadAudit(selectedId);
    };
    window.addEventListener("focus", refresh);
    return () => {
      window.removeEventListener("focus", refresh);
    };
  }, [selectedId, linking, saving, scopedClubId]);

  const counts = useMemo(
    () => ({
      total: items.length,
      participations: items.reduce((sum, item) => sum + item.participations.length, 0),
      recognized: items.filter((item) => item.status === "recognized").length,
      pendingConfirmation: items.filter(
        (item) => item.status === "pending_confirmation",
      ).length,
      probable: items.filter((item) => item.status === "probable").length,
      unmatched: items.filter((item) => item.status === "unmatched").length,
    }),
    [items],
  );

  const displayed = useMemo(
    () =>
      filter === "attention"
        ? items.filter((item) => item.status !== "recognized")
        : filter === "needsLink"
          ? items.filter((item) => item.needsLink)
          : items,
    [filter, items],
  );

  const openLink = async (item: TournamentAccountAuditRow) => {
    setLinking(item);
    setCandidateSearch("");
    setSelectedProfileId("");
    setCandidates(item.candidates);
    setError("");
    setMessage("");
    if (item.candidates.length === 0) {
      setSearching(true);
      try {
        const result = item.playerId
          ? await adminTournamentAccountService.searchNativeCandidates(item.playerId, selectedId, "", scopedClubId)
          : await adminTournamentAccountService.searchCandidates(
              item.externalIdentityId,
              "",
              scopedClubId ? { clubId: scopedClubId, tournamentId: selectedId } : undefined,
            );
        setCandidates(result);
        setSelectedProfileId("");
      } catch (cause) {
        setError(
          cause instanceof Error
            ? cause.message
            : "Impossible de rechercher les comptes.",
        );
      } finally {
        setSearching(false);
      }
    }
  };

  const searchCandidates = async () => {
    if (!linking) return;
    setSearching(true);
    setError("");
    try {
      const result = linking.playerId
        ? await adminTournamentAccountService.searchNativeCandidates(linking.playerId, selectedId, candidateSearch, scopedClubId)
        : await adminTournamentAccountService.searchCandidates(
            linking.externalIdentityId,
            candidateSearch,
            scopedClubId ? { clubId: scopedClubId, tournamentId: selectedId } : undefined,
          );
      setCandidates(result);
      setSelectedProfileId("");
    } catch (cause) {
      setError(
        cause instanceof Error
          ? cause.message
          : "Impossible de rechercher les comptes.",
      );
    } finally {
      setSearching(false);
    }
  };

  const confirmLink = async () => {
    if (!linking || !selectedProfileId || !selectedId) return;
    const candidate = candidates.find((item) => item.id === selectedProfileId);
    if (!candidate?.emailConfirmed) return;
    const label = candidateLabel(candidate);
    if (
      !window.confirm(
        `Rattacher ${linking.firstName} ${linking.lastName} au compte ${label} ?`,
      )
    ) {
      return;
    }

    setSaving(true);
    setError("");
    try {
      if (linking.playerId) {
        await adminTournamentAccountService.linkNative(linking.playerId, selectedId, selectedProfileId, scopedClubId);
      } else {
        await adminTournamentAccountService.link(
          linking.externalIdentityId,
          selectedProfileId,
          scopedClubId ? { clubId: scopedClubId, tournamentId: selectedId } : undefined,
        );
      }
      await loadAudit(selectedId);
      setMessage(
        `${linking.firstName} ${linking.lastName} est maintenant reconnu dans PILOTOKI.`,
      );
      setLinking(null);
    } catch (cause) {
      setError(
        cause instanceof Error
          ? cause.message
          : "Impossible de rattacher ce compte.",
      );
    } finally {
      setSaving(false);
    }
  };

  return (
    <section className="admin-page admin-tournament-accounts">
      <header className="admin-page__header">
        <div>
          <p className="admin-page__eyebrow">Tournois</p>
          <h1>Comptes joueurs</h1>
          <p className="admin-page__lead">
            Vérifiez que les participants ayant créé un compte PILOTOKI sont
            bien reconnus et peuvent accéder à leurs tournois.
          </p>
        </div>
      </header>

      {error && <p className="admin-tournament-accounts__error">{error}</p>}
      {message && <p className="admin-tournament-accounts__success">{message}</p>}

      <div className="admin-card admin-tournament-accounts__toolbar">
        <label>
          Tournoi
          <select
            value={selectedId}
            disabled={saving || searching || !!linking}
            onChange={(event) => void chooseTournament(event.target.value)}
          >
            {tournaments.map((tournament) => (
              <option key={tournament.id} value={tournament.id}>
                {tournament.name}
              </option>
            ))}
          </select>
        </label>
        <div className="admin-tournament-accounts__filters">
          <button
            type="button"
            className={filter === "attention" ? "active" : ""}
            onClick={() => setFilter("attention")}
          >
            À suivre ({counts.pendingConfirmation + counts.probable + counts.unmatched})
          </button>
          <button
            type="button"
            className={filter === "all" ? "active" : ""}
            onClick={() => setFilter("all")}
          >
            Tous ({counts.total})
          </button>
          <button type="button" className={filter === "needsLink" ? "active" : ""} onClick={() => setFilter("needsLink")}>
            Comptes à rattacher en priorité ({coverage?.needsLink ?? 0})
          </button>
          <button type="button" disabled={!selectedId || loading || saving || !!linking} onClick={() => { setError(""); void loadAudit(selectedId); }}>
            Actualiser
          </button>
        </div>
      </div>

      {coverage && (
        <div className="admin-tournament-accounts__coverage">
          <div className="admin-card">
            <h2>Couverture des équipes</h2>
            <strong className={coverage.totalTeams > 0 && coverage.coveredTeams === coverage.totalTeams ? "coverage-complete" : ""}>
              {coverage.coveredTeams}/{coverage.totalTeams}
              {coverage.totalTeams > 0 && ` · ${Math.round(100 * coverage.coveredTeams / coverage.totalTeams)} %`}
            </strong>
            <progress max={Math.max(1, coverage.totalTeams)} value={coverage.coveredTeams} aria-label="Équipes disposant d'au moins un compte pouvant suivre le tournoi" />
            <p>{coverage.totalTeams === 0 ? "Aucune équipe active." : coverage.coveredTeams === coverage.totalTeams ? "Toutes les équipes disposent d’au moins un accès confirmé." : `${coverage.totalTeams - coverage.coveredTeams} équipe(s) sans accès confirmé.`}</p>
          </div>
          <div className="admin-card">
            <h2>Couverture individuelle</h2>
            <strong>{coverage.coveredParticipations}/{coverage.totalParticipations}
              {coverage.totalParticipations > 0 && ` · ${Math.round(100 * coverage.coveredParticipations / coverage.totalParticipations)} %`}
            </strong>
            <progress max={Math.max(1, coverage.totalParticipations)} value={coverage.coveredParticipations} aria-label="Participations avec accès individuel confirmé" />
            <p>Participations disposant d’un accès individuel confirmé. Un même compte ne compte qu’une fois par équipe.</p>
          </div>
        </div>
      )}

      <div className="admin-tournament-accounts__summary">
        <span><strong>{counts.participations}</strong> participations contrôlées</span>
        <span><strong>{counts.recognized}</strong> accès confirmés</span>
        <span>
          <strong>{counts.pendingConfirmation}</strong> confirmations email en attente
        </span>
        <span><strong>{counts.probable}</strong> comptes probables non liés</span>
        <span><strong>{counts.unmatched}</strong> sans compte trouvé</span>
      </div>

      {loading ? (
        <p role="status">Contrôle des comptes…</p>
      ) : (
        <div className="admin-card admin-tournament-accounts__table-wrap">
          <table>
            <thead>
              <tr>
                <th>Joueur</th>
                <th>Participation</th>
                <th>État</th>
                <th>Compte PILOTOKI</th>
                <th>Action</th>
              </tr>
            </thead>
            <tbody>
              {displayed.map((item) => (
                <tr key={item.playerId ? `player-${item.playerId}` : `identity-${item.externalIdentityId}`}>
                  <td><strong>{item.firstName} {item.lastName}</strong></td>
                  <td>
                    {item.participations.map((participation) => (
                      <div key={`${participation.teamId}-${participation.seriesName}`}>
                        {participation.seriesName}
                        {participation.partnerName
                          ? ` · avec ${participation.partnerName}`
                          : ""}
                      </div>
                    ))}
                  </td>
                  <td>
                    <span className={`account-status account-status--${item.status}`}>
                      {statusLabel(item.status)}
                    </span>
                    {item.needsLink && <small className="account-status account-status--needs-link">Compte existant sans accès confirmé</small>}
                    {item.sharedEmail && <small className="admin-tournament-accounts__shared-email">E-mail partagé avec le partenaire</small>}
                  </td>
                  <td>
                    {item.linkedProfile
                      ? `${candidateLabel(item.linkedProfile)} · ${item.linkedProfile.email}`
                      : item.candidates[0]
                        ? `${candidateLabel(item.candidates[0])} · ${item.candidates[0].email}`
                        : "—"}
                  </td>
                  <td>
                    {item.status === "pending_confirmation" ? (
                      <span className="admin-tournament-accounts__automatic">
                        {item.playerId ? "Accès reconnu après confirmation de l’e-mail" : "Rattachement automatique après confirmation"}
                      </span>
                    ) : item.status !== "recognized" ? (
                      <button type="button" onClick={() => void openLink(item)}>
                        {item.candidates.length > 0
                          ? "Rattacher ce compte"
                          : "Rechercher un compte"}
                      </button>
                    ) : null}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
          {displayed.length === 0 && (
            <p className="admin-tournament-accounts__empty">
              {items.length === 0 ? "Aucune participation active à contrôler." : filter === "needsLink" ? "Aucun compte à rattacher en priorité." : "Aucun compte à suivre pour ce tournoi."}
            </p>
          )}
        </div>
      )}

      {linking && (
        <div className="admin-tournament-accounts__backdrop">
          <div className="admin-tournament-accounts__dialog" role="dialog" aria-modal="true">
            <h2>Rattacher {linking.firstName} {linking.lastName}</h2>
            <p>
              Choisissez le compte PILOTOKI correspondant. Le rattachement donnera
              accès au tournoi, aux reports et aux résultats de cette participation.
            </p>

            <div className="admin-tournament-accounts__search">
              <input
                value={candidateSearch}
                onChange={(event) => setCandidateSearch(event.target.value)}
                placeholder="Nom, prénom ou e-mail"
              />
              <button type="button" disabled={searching} onClick={() => void searchCandidates()}>
                {searching ? "Recherche…" : "Rechercher"}
              </button>
            </div>

            <div className="admin-tournament-accounts__candidates">
              {candidates.map((candidate) => (
                <label key={candidate.id}>
                  <input
                    type="radio"
                    name="profile"
                    value={candidate.id}
                    disabled={!candidate.emailConfirmed}
                    checked={selectedProfileId === candidate.id}
                    onChange={() => setSelectedProfileId(candidate.id)}
                  />
                  <span>
                    <strong>{candidateLabel(candidate)}</strong>
                    <small>
                      {candidate.email}
                      {!candidate.emailConfirmed ? " · email non confirmé" : ""}
                      {candidate.matchReason === "email" ? " · e-mail concordant" : " · nom concordant"}
                      {candidate.exactName ? " · identité concordante" : ""}
                    </small>
                  </span>
                </label>
              ))}
              {!searching && candidates.length === 0 && (
                <p>Aucun compte correspondant. Lancez une recherche manuelle.</p>
              )}
            </div>

            <footer>
              <button type="button" className="secondary" onClick={() => setLinking(null)}>
                Annuler
              </button>
              <button
                type="button"
                disabled={!selectedProfileId || saving || searching || !candidates.some((candidate) => candidate.id === selectedProfileId && candidate.emailConfirmed)}
                onClick={() => void confirmLink()}
              >
                {saving ? "Rattachement…" : "Confirmer le rattachement"}
              </button>
            </footer>
          </div>
        </div>
      )}
    </section>
  );
}
