import { useEffect, useState, type FormEvent } from "react";
import { TournamentAvailabilityGrid } from "@/features/tournaments/components/TournamentAvailabilityGrid";
import { tournamentService } from "@/features/tournaments/services/tournamentService";
import type {
  MyTournamentRegistration,
  MyTournamentRegistrationDraft,
  PublicTournamentDetail,
  TournamentPartnerSuggestion,
  TournamentPlayerRole,
  TournamentRegistrationIdentity,
} from "@/features/tournaments/types";
import {
  RequiredFieldMark,
  RequiredFieldsNotice,
} from "@/shared/components/forms/RequiredField";

const playerRoleLabels: Record<TournamentPlayerRole, string> = {
  front: "Avant",
  back: "Arrière",
};

const oppositeRole = (role: TournamentPlayerRole): TournamentPlayerRole =>
  role === "front" ? "back" : "front";

const registrationPlayers = (
  registration: MyTournamentRegistration | null,
  identity: TournamentRegistrationIdentity,
) => {
  if (!registration) return { submitter: undefined, partner: undefined };
  const submitter =
    registration.players.find(
      (player) => identity.memberId && player.memberId === identity.memberId,
    ) ??
    registration.players.find(
      (player) => identity.email && player.email === identity.email,
    ) ??
    registration.players[0];
  return {
    submitter,
    partner:
      registration.players.find((player) => player !== submitter) ??
      registration.players[1],
  };
};

const ownsReservedPlace = (
  registration: MyTournamentRegistration | null,
  seriesId: string,
) =>
  registration?.seriesId === seriesId &&
  (registration.status === "pending" || registration.status === "accepted");

const canSelectSeries = (
  series: PublicTournamentDetail["series"][number],
  registration: MyTournamentRegistration | null,
) => series.remainingSlots > 0 || ownsReservedPlace(registration, series.id);

const buildDraft = (
  tournament: PublicTournamentDetail,
  registration: MyTournamentRegistration | null,
  identity: TournamentRegistrationIdentity,
): MyTournamentRegistrationDraft => {
  const { submitter, partner } = registrationPlayers(registration, identity);
  return {
    seriesId:
      tournament.series.find(
        (series) =>
          series.id === registration?.seriesId &&
          canSelectSeries(series, registration),
      )?.id ??
      tournament.series.find((series) => canSelectSeries(series, registration))
        ?.id ??
      "",
    submitterRole: submitter?.role ?? "front",
    submitterFirstName: identity.firstName || submitter?.firstName || "",
    submitterLastName: identity.lastName || submitter?.lastName || "",
    submitterNickname: submitter?.nickname ?? "",
    submitterClubName: identity.clubName || submitter?.clubName || "",
    partnerMemberId: partner?.memberId ?? null,
    partnerProfileId: partner?.profileId ?? null,
    partnerFirstName: partner?.firstName ?? "",
    partnerLastName: partner?.lastName ?? "",
    partnerNickname: partner?.nickname ?? "",
    partnerClubName: partner?.clubName ?? "",
    partnerEmail: partner?.email ?? "",
    partnerPhone: partner?.phone ?? "",
    contactEmail:
      (identity.emailFromMember
        ? identity.email
        : registration?.contactEmail) ||
      identity.email ||
      "",
    contactPhone:
      (identity.phoneFromMember
        ? identity.phone
        : registration?.contactPhone) ||
      identity.phone ||
      "",
    comments: registration?.comments ?? "",
    availabilityRules: [],
    availabilitySlots: tournament.availableSlots.filter(
      (slot) =>
        (slot.phase ?? "pools") === "pools" &&
        registration?.availabilitySlots.some(
          (saved) =>
            saved.date === slot.date &&
            saved.startsAt === slot.startsAt &&
            saved.endsAt === slot.endsAt,
        ),
    ),
  };
};

const isWeekendDate = (value: string) => {
  const weekday = new Date(`${value}T12:00:00Z`).getUTCDay();
  return weekday === 0 || weekday === 6;
};

type Props = {
  tournament: PublicTournamentDetail;
  registration: MyTournamentRegistration | null;
  onReload: () => Promise<void>;
  onMessage: (message: string) => void;
  onError: (message: string) => void;
};

export function TournamentRegistrationForm({
  tournament,
  registration,
  onReload,
  onMessage,
  onError,
}: Props) {
  const [identity, setIdentity] =
    useState<TournamentRegistrationIdentity | null>(null);
  const [draft, setDraft] = useState<MyTournamentRegistrationDraft | null>(
    null,
  );
  const [partnerQuery, setPartnerQuery] = useState("");
  const [partnerSuggestions, setPartnerSuggestions] = useState<
    TournamentPartnerSuggestion[]
  >([]);
  const [partnerEmailFromMember, setPartnerEmailFromMember] = useState(false);
  const [partnerPhoneFromMember, setPartnerPhoneFromMember] = useState(false);
  const [loadingIdentity, setLoadingIdentity] = useState(true);
  const [searchingPartner, setSearchingPartner] = useState(false);
  const [partnerSearchError, setPartnerSearchError] = useState("");
  const [partnerSearchCompleted, setPartnerSearchCompleted] = useState(false);
  const [saving, setSaving] = useState(false);
  const [acceptedRules, setAcceptedRules] = useState<string | null>(null);
  const requiresRules = Boolean(tournament.rules.trim());
  const rulesAccepted = !requiresRules || acceptedRules === tournament.rules;
  const [busyDates, setBusyDates] = useState<string[]>([]);
  const [checkingBusyDates, setCheckingBusyDates] = useState(true);
  const [busyDatesError, setBusyDatesError] = useState(false);

  useEffect(() => {
    let active = true;
    setLoadingIdentity(true);
    tournamentService
      .getIdentity(tournament.id)
      .then((loadedIdentity) => {
        if (!active) return;
        const nextDraft = buildDraft(tournament, registration, loadedIdentity);
        const { partner } = registrationPlayers(registration, loadedIdentity);
        setIdentity(loadedIdentity);
        setDraft(nextDraft);
        setPartnerQuery(
          partner ? `${partner.firstName} ${partner.lastName}`.trim() : "",
        );
        setPartnerEmailFromMember(Boolean(partner?.emailFromMember));
        setPartnerPhoneFromMember(Boolean(partner?.phoneFromMember));
      })
      .catch((loadError: unknown) => {
        if (active) {
          onError(
            loadError instanceof Error
              ? loadError.message
              : "Impossible de charger vos coordonnées.",
          );
        }
      })
      .finally(() => {
        if (active) setLoadingIdentity(false);
      });
    return () => {
      active = false;
    };
  }, [onError, registration, tournament]);

  const hasDraft = Boolean(draft);
  const partnerMemberId = draft?.partnerMemberId ?? null;
  const partnerProfileId = draft?.partnerProfileId ?? null;
  const partnerAccountEmail = partnerProfileId
    ? (draft?.partnerEmail ?? "")
    : "";
  const partnerSelected = Boolean(partnerMemberId || partnerProfileId);

  useEffect(() => {
    setPartnerSuggestions([]);
    setPartnerSearchError("");
    setPartnerSearchCompleted(false);
    if (!hasDraft || partnerSelected || partnerQuery.trim().length < 2) {
      setPartnerSuggestions([]);
      setSearchingPartner(false);
      return;
    }

    let active = true;
    const timer = window.setTimeout(() => {
      setSearchingPartner(true);
      tournamentService
        .searchPartnerMembers(tournament.id, partnerQuery)
        .then((results) => {
          if (active) setPartnerSuggestions(results);
        })
        .catch((searchError: unknown) => {
          if (active) {
            setPartnerSearchError(
              searchError instanceof Error
                ? searchError.message
                : "Recherche des partenaires impossible.",
            );
          }
        })
        .finally(() => {
          if (active) {
            setSearchingPartner(false);
            setPartnerSearchCompleted(true);
          }
        });
    }, 250);

    return () => {
      active = false;
      window.clearTimeout(timer);
    };
  }, [hasDraft, partnerSelected, partnerQuery, tournament.id]);

  useEffect(() => {
    if (!identity) return;
    let active = true;
    setCheckingBusyDates(true);
    setBusyDatesError(false);
    tournamentService
      .getInterTournamentBusyDates(
        tournament.id,
        partnerMemberId,
        partnerProfileId,
        partnerAccountEmail,
      )
      .then((dates) => {
        if (!active) return;
        setBusyDates(dates);
        setDraft((current) =>
          current
            ? {
                ...current,
                availabilitySlots: current.availabilitySlots.filter(
                  (slot) => !dates.includes(slot.date),
                ),
              }
            : current,
        );
      })
      .catch((cause: unknown) => {
        if (!active) return;
        setBusyDatesError(true);
        onError(
          cause instanceof Error
            ? cause.message
            : "Vérification des autres tournois impossible.",
        );
      })
      .finally(() => {
        if (active) setCheckingBusyDates(false);
      });
    return () => {
      active = false;
    };
  }, [
    identity,
    partnerMemberId,
    partnerProfileId,
    partnerAccountEmail,
    tournament.id,
    onError,
  ]);

  const partnerRole = draft ? oppositeRole(draft.submitterRole) : "back";
  const poolAvailabilitySlots =
    draft?.availabilitySlots.filter(
      (slot) => (slot.phase ?? "pools") === "pools",
    ) ?? [];
  const weekendAvailabilityCount = poolAvailabilitySlots.filter((slot) =>
    isWeekendDate(slot.date),
  ).length;
  const poolMinimumReached = Boolean(
    draft &&
    poolAvailabilitySlots.length >= tournament.minimumAvailabilitySlots &&
    weekendAvailabilityCount >= tournament.minimumWeekendAvailabilitySlots,
  );
  const availabilityMinimumReached = poolMinimumReached;

  const selectPartner = (member: TournamentPartnerSuggestion) => {
    if (!draft) return;
    setDraft({
      ...draft,
      partnerMemberId: member.memberId,
      partnerProfileId: member.profileId,
      partnerNickname: "",
      partnerFirstName: member.firstName,
      partnerLastName: member.lastName,
      partnerClubName: member.clubName,
      partnerEmail: "",
      partnerPhone: "",
    });
    setPartnerQuery(`${member.firstName} ${member.lastName}`);
    setPartnerEmailFromMember(member.hasEmail);
    setPartnerPhoneFromMember(member.hasPhone);
    setPartnerSuggestions([]);
  };

  const changePartnerQuery = (value: string) => {
    if (!draft) return;
    const selectedName =
      `${draft.partnerFirstName} ${draft.partnerLastName}`.trim();
    setPartnerQuery(value);
    if (partnerSelected && value.trim() !== selectedName) {
      setDraft({
        ...draft,
        partnerMemberId: null,
        partnerProfileId: null,
        partnerNickname: "",
        partnerFirstName: "",
        partnerLastName: "",
        partnerClubName: "",
        partnerEmail: "",
        partnerPhone: "",
      });
      setPartnerEmailFromMember(false);
      setPartnerPhoneFromMember(false);
    }
  };

  const clearPartnerSelection = () => {
    if (!draft) return;
    setDraft({
      ...draft,
      partnerMemberId: null,
      partnerProfileId: null,
      partnerNickname: "",
      partnerFirstName: "",
      partnerLastName: "",
      partnerClubName: "",
      partnerEmail: "",
      partnerPhone: "",
    });
    setPartnerQuery("");
    setPartnerEmailFromMember(false);
    setPartnerPhoneFromMember(false);
    setPartnerSuggestions([]);
  };

  const submit = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    if (!draft) return;
    if (
      !tournament.series.some(
        (series) =>
          series.id === draft.seriesId && canSelectSeries(series, registration),
      )
    ) {
      onError(
        "Cette série est complète ou indisponible. Choisissez une série disponible.",
      );
      return;
    }
    if (!rulesAccepted) {
      onError("Vous devez accepter le règlement du tournoi.");
      return;
    }
    if (!draft.submitterClubName.trim() || !draft.partnerClubName.trim()) {
      onError("Renseignez le club de chacun des deux joueurs.");
      return;
    }
    if (!poolMinimumReached) {
      onError(
        `Pour la phase de poules, vous devez cocher au moins ${tournament.minimumAvailabilitySlots} créneaux dont ${tournament.minimumWeekendAvailabilitySlots} le week-end.`,
      );
      return;
    }

    if (checkingBusyDates || busyDatesError) {
      onError(
        "La vérification des engagements des joueurs doit être terminée avant inscription.",
      );
      return;
    }
    setSaving(true);
    onError("");
    onMessage("");
    try {
      const freshBusyDates =
        await tournamentService.getInterTournamentBusyDates(
          tournament.id,
          draft.partnerMemberId,
          draft.partnerProfileId,
          draft.partnerEmail,
        );
      if (
        draft.availabilitySlots.some((slot) =>
          freshBusyDates.includes(slot.date),
        )
      ) {
        setBusyDates(freshBusyDates);
        setDraft({
          ...draft,
          availabilitySlots: draft.availabilitySlots.filter(
            (slot) => !freshBusyDates.includes(slot.date),
          ),
        });
        throw new Error(
          "Une partie vient d’être programmée dans un autre tournoi : les journées correspondantes ont été décochées. Vérifiez vos disponibilités.",
        );
      }
      await tournamentService.saveMine(tournament.id, {
        ...draft,
        acceptedRules: requiresRules ? acceptedRules : null,
      });
      await onReload();
      if (!registration) {
        window.requestAnimationFrame(() => {
          document.getElementById("inscription")?.scrollIntoView({
            behavior: "smooth",
            block: "start",
          });
        });
      }
      onMessage(
        registration
          ? "Votre inscription a été mise à jour."
          : "Votre demande est enregistrée. Vérifiez le statut de votre inscription et le règlement éventuel ci-dessus.",
      );
    } catch (saveError) {
      onError(
        saveError instanceof Error
          ? saveError.message
          : "Impossible d’enregistrer votre équipe.",
      );
    } finally {
      setSaving(false);
    }
  };

  const withdraw = async () => {
    if (!window.confirm("Retirer votre équipe de ce tournoi ?")) return;
    setSaving(true);
    onError("");
    onMessage("");
    try {
      await tournamentService.withdrawMine(tournament.id);
      await onReload();
      onMessage("Votre inscription a été retirée.");
    } catch (withdrawError) {
      onError(
        withdrawError instanceof Error
          ? withdrawError.message
          : "Impossible de retirer votre inscription.",
      );
    } finally {
      setSaving(false);
    }
  };

  if (loadingIdentity || !identity || !draft) {
    return <p role="status">Préparation du formulaire d’inscription…</p>;
  }

  const selectedSeries = tournament.series.find(
    (series) => series.id === draft.seriesId,
  );

  const selectedSeriesUnavailable =
    !selectedSeries || !canSelectSeries(selectedSeries, registration);
  const allSeriesUnavailable = !tournament.series.some((series) =>
    canSelectSeries(series, registration),
  );

  return (
    <form className="public-registration-form" onSubmit={submit}>
      <RequiredFieldsNotice />
      <div className="public-registration-form__grid">
        <label>
          Série <RequiredFieldMark />
          <select
            required
            disabled={saving}
            value={draft.seriesId}
            onChange={(event) =>
              setDraft({ ...draft, seriesId: event.target.value })
            }
          >
            <option value="">Choisir une série</option>
            {tournament.series.map((series) => (
              <option
                key={series.id}
                value={series.id}
                disabled={!canSelectSeries(series, registration)}
                style={
                  series.remainingSlots <= 0 ? { color: "#b91c1c" } : undefined
                }
              >
                {series.name} ·{" "}
                {series.remainingSlots <= 0
                  ? ownsReservedPlace(registration, series.id)
                    ? "COMPLET (votre place est réservée)"
                    : "COMPLET"
                  : `${series.remainingSlots} place${series.remainingSlots > 1 ? "s" : ""}`}
              </option>
            ))}
          </select>
          {allSeriesUnavailable ? (
            <span role="status" style={{ color: "#b91c1c" }}>
              Toutes les séries sont complètes.
            </span>
          ) : selectedSeries && selectedSeriesUnavailable ? (
            <span role="status" style={{ color: "#b91c1c" }}>
              Cette série est complète. Choisissez une autre série.
            </span>
          ) : null}
        </label>

        <label>
          Votre poste
          <select
            disabled={saving}
            value={draft.submitterRole}
            onChange={(event) =>
              setDraft({
                ...draft,
                submitterRole: event.target.value as TournamentPlayerRole,
              })
            }
          >
            <option value="front">{playerRoleLabels.front}</option>
            <option value="back">{playerRoleLabels.back}</option>
          </select>
        </label>

        <label>
          Votre prénom <RequiredFieldMark />
          <input
            required
            disabled={saving || Boolean(identity.memberId)}
            value={draft.submitterFirstName}
            onChange={(event) =>
              setDraft({ ...draft, submitterFirstName: event.target.value })
            }
          />
        </label>

        <label>
          Votre nom <RequiredFieldMark />
          <input
            required
            disabled={saving || Boolean(identity.memberId)}
            value={draft.submitterLastName}
            onChange={(event) =>
              setDraft({ ...draft, submitterLastName: event.target.value })
            }
          />
        </label>

        <label>
          Votre pseudo (facultatif)
          <input
            maxLength={40}
            disabled={saving}
            value={draft.submitterNickname}
            onChange={(event) =>
              setDraft({ ...draft, submitterNickname: event.target.value })
            }
            placeholder="Ex. Le Renard"
          />
          <small>
            Vos vrais nom et prénom servent à reconnaître votre compte Pilotoki.
            Pour le fun, saisissez un pseudo : il sera affiché à leur place dans
            ce tournoi. Laissez vide pour afficher votre vrai nom.
          </small>
        </label>

        <label>
          Votre club <RequiredFieldMark />
          <input
            required
            disabled={saving}
            readOnly={Boolean(identity.memberId)}
            value={draft.submitterClubName}
            onChange={(event) =>
              setDraft({ ...draft, submitterClubName: event.target.value })
            }
          />
          {identity.memberId && (
            <small>Récupéré depuis votre fiche licencié.</small>
          )}
        </label>

        <label>
          Votre e-mail <RequiredFieldMark />
          <input
            required
            type="email"
            disabled={saving}
            readOnly={identity.emailFromMember}
            value={draft.contactEmail}
            onChange={(event) =>
              setDraft({ ...draft, contactEmail: event.target.value })
            }
          />
          {identity.emailFromMember && (
            <small>Récupéré depuis votre fiche licencié.</small>
          )}
        </label>

        <label>
          Votre téléphone <RequiredFieldMark />
          <input
            required
            type="tel"
            disabled={saving}
            readOnly={identity.phoneFromMember}
            value={draft.contactPhone}
            onChange={(event) =>
              setDraft({ ...draft, contactPhone: event.target.value })
            }
          />
          {identity.phoneFromMember && (
            <small>Récupéré depuis votre fiche licencié.</small>
          )}
        </label>
      </div>

      <fieldset className="public-partner-fieldset">
        <legend>Partenaire</legend>
        <div className="public-registration-form__grid">
          <label className="public-registration-form__wide">
            Rechercher le vrai nom du partenaire
            <input
              autoComplete="off"
              disabled={saving}
              placeholder="Tapez au moins 2 lettres du prénom ou du nom"
              value={partnerQuery}
              onChange={(event) => changePartnerQuery(event.target.value)}
            />
            <small>
              Saisissez son vrai nom ou prénom pour retrouver sa fiche licencié
              ou son compte Pilotoki. Pour un partenaire d’un autre club non
              trouvé, renseignez ses coordonnées ci-dessous.
            </small>
          </label>

          <label>
            Poste du partenaire
            <select disabled value={partnerRole}>
              <option value="front">{playerRoleLabels.front}</option>
              <option value="back">{playerRoleLabels.back}</option>
            </select>
            <small>Le binôme doit contenir un Avant et un Arrière.</small>
          </label>
        </div>

        {searchingPartner && <p role="status">Recherche…</p>}
        {partnerSearchError && <p role="alert">{partnerSearchError}</p>}
        {partnerSearchCompleted &&
          !partnerSearchError &&
          !partnerSelected &&
          partnerSuggestions.length === 0 && (
            <p role="status">
              Aucun joueur trouvé. Vérifiez le nom ou poursuivez en saisie
              manuelle.
            </p>
          )}
        {partnerSuggestions.length > 0 && (
          <div className="public-partner-suggestions">
            {partnerSuggestions.map((member) => (
              <button
                key={member.id}
                type="button"
                disabled={saving}
                onClick={() => selectPartner(member)}
              >
                <strong>
                  {member.firstName} {member.lastName}
                </strong>
                <span>
                  {member.clubName || "Club à renseigner"}
                  {member.isNetworkAccount
                    ? " · Compte Pilotoki"
                    : " · Fiche licencié"}
                </span>
                <small>
                  {member.hasEmail ? "E-mail renseigné" : "E-mail à saisir"} ·{" "}
                  {member.hasPhone
                    ? "Téléphone renseigné"
                    : "Téléphone à saisir"}
                </small>
              </button>
            ))}
          </div>
        )}

        {partnerSelected && (
          <div className="public-partner-selected">
            <span>
              {draft.partnerProfileId
                ? "Compte Pilotoki sélectionné. Confirmez son adresse e-mail de connexion."
                : "Licencié sélectionné dans la base du club."}
            </span>
            <button
              type="button"
              disabled={saving}
              onClick={clearPartnerSelection}
            >
              Changer de partenaire
            </button>
          </div>
        )}

        <div className="public-registration-form__grid">
          <label>
            Prénom du partenaire <RequiredFieldMark />
            <input
              required
              disabled={saving}
              readOnly={partnerSelected}
              value={draft.partnerFirstName}
              onChange={(event) =>
                setDraft({ ...draft, partnerFirstName: event.target.value })
              }
            />
          </label>

          <label>
            Nom du partenaire <RequiredFieldMark />
            <input
              required
              disabled={saving}
              readOnly={partnerSelected}
              value={draft.partnerLastName}
              onChange={(event) =>
                setDraft({ ...draft, partnerLastName: event.target.value })
              }
            />
          </label>

          <label>
            Pseudo du partenaire (facultatif)
            <input
              maxLength={40}
              disabled={saving}
              value={draft.partnerNickname}
              onChange={(event) =>
                setDraft({ ...draft, partnerNickname: event.target.value })
              }
              placeholder="Ex. La Fusée"
            />
            <small>
              Son vrai nom identifie son compte. Avec son accord, vous pouvez
              saisir un pseudo qui le remplacera dans les affichages du tournoi.
            </small>
          </label>

          <label>
            Club du partenaire <RequiredFieldMark />
            <input
              required
              disabled={saving}
              readOnly={Boolean(draft.partnerMemberId)}
              value={draft.partnerClubName}
              onChange={(event) =>
                setDraft({ ...draft, partnerClubName: event.target.value })
              }
            />
            {draft.partnerMemberId && (
              <small>Récupéré depuis la fiche licencié.</small>
            )}
          </label>

          <label>
            {draft.partnerProfileId
              ? "E-mail de connexion Pilotoki du partenaire"
              : "E-mail du partenaire"}{" "}
            {!partnerEmailFromMember && <RequiredFieldMark />}
            <input
              required={!partnerEmailFromMember}
              type={partnerEmailFromMember ? "text" : "email"}
              disabled={saving}
              readOnly={partnerEmailFromMember}
              value={
                partnerEmailFromMember
                  ? "Récupéré depuis la fiche licencié"
                  : draft.partnerEmail
              }
              onChange={(event) =>
                setDraft({ ...draft, partnerEmail: event.target.value })
              }
            />
          </label>

          <label>
            Téléphone du partenaire{" "}
            {!partnerPhoneFromMember && <RequiredFieldMark />}
            <input
              required={!partnerPhoneFromMember}
              type={partnerPhoneFromMember ? "text" : "tel"}
              disabled={saving}
              readOnly={partnerPhoneFromMember}
              value={
                partnerPhoneFromMember
                  ? "Récupéré depuis la fiche licencié"
                  : draft.partnerPhone
              }
              onChange={(event) =>
                setDraft({ ...draft, partnerPhone: event.target.value })
              }
            />
          </label>
        </div>
      </fieldset>

      <div className="public-registration-team-summary">
        <strong>Série : {selectedSeries?.name ?? "—"}</strong>
        <span>
          J1 :{" "}
          {draft.submitterNickname.trim() ||
            `${draft.submitterFirstName} ${draft.submitterLastName}`}{" "}
          · {draft.submitterClubName || "club à renseigner"} &nbsp;|&nbsp; J2 :{" "}
          {draft.partnerNickname.trim() ||
            `${draft.partnerFirstName || "—"} ${draft.partnerLastName}`}{" "}
          · {draft.partnerClubName || "club à renseigner"}
        </span>
      </div>

      <TournamentAvailabilityGrid
        tournament={{
          ...tournament,
          availableSlots: tournament.availableSlots.filter(
            (slot) => (slot.phase ?? "pools") === "pools",
          ),
        }}
        value={draft.availabilitySlots}
        disabled={saving || checkingBusyDates || busyDatesError}
        busyDates={busyDates}
        onChange={(availabilitySlots) =>
          setDraft({ ...draft, availabilitySlots })
        }
      />
      {tournament.availableFinalsSlotCount > 0 && (
        <p>
          Vous pourrez renseigner vos disponibilités de phase finale après votre
          inscription, depuis Mon espace → Mes tournois.
        </p>
      )}

      <label>
        Commentaire pour l’organisateur
        <textarea
          rows={3}
          disabled={saving}
          value={draft.comments}
          onChange={(event) =>
            setDraft({ ...draft, comments: event.target.value })
          }
        />
      </label>

      {requiresRules && (
        <label>
          <input
            type="checkbox"
            required
            checked={rulesAccepted}
            disabled={saving}
            onChange={(event) =>
              setAcceptedRules(event.target.checked ? tournament.rules : null)
            }
          />
          J’ai lu et j’accepte le règlement du tournoi.{" "}
          <a href="#reglement-tournoi">Consulter le règlement</a>
        </label>
      )}

      <div className="public-registration-form__actions">
        <button
          className="button button--primary"
          type="submit"
          disabled={
            saving ||
            selectedSeriesUnavailable ||
            checkingBusyDates ||
            busyDatesError ||
            !availabilityMinimumReached ||
            !rulesAccepted
          }
        >
          {registration ? "Mettre à jour mon équipe" : "Inscrire mon équipe"}
        </button>
        {registration && registration.status !== "withdrawn" && (
          <button
            className="button button--ghost"
            type="button"
            disabled={saving}
            onClick={() => void withdraw()}
          >
            Retirer mon inscription
          </button>
        )}
      </div>
    </form>
  );
}
