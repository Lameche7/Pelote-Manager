import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { useAuth } from "@/shared/hooks/useAuth";
import { UserSpaceShell } from "@/features/user-space/components/UserSpaceShell";
import {
  licenceReadService,
  type LicenceFollowupRow,
  type LicenceReadClub,
} from "../services/licenceReadService";
import { useLicenceReadAccess } from "../services/useLicenceReadAccess";
import "./LicenceReadPage.css";

type Filter =
  | "all"
  | "complete"
  | "missing"
  | "not_started"
  | "first"
  | "unpaid"
  | "registered";

const filters: {
  id: Filter;
  label: string;
  matches: (row: LicenceFollowupRow) => boolean;
}[] = [
  { id: "all", label: "Tous", matches: () => true },
  {
    id: "complete",
    label: "Payé + justificatif",
    matches: (row) => row.paid && row.documentStatus === "received",
  },
  {
    id: "missing",
    label: "Payé · justificatif à fournir",
    matches: (row) => row.paid && row.documentStatus !== "received",
  },
  {
    id: "not_started",
    label: "Sans démarche active",
    matches: (row) => !row.started && !row.registered,
  },
  {
    id: "first",
    label: "Premières licences",
    matches: (row) => row.type === "first_application",
  },
  {
    id: "unpaid",
    label: "Dossier non payé",
    matches: (row) => row.started && !row.paid,
  },
  {
    id: "registered",
    label: "Licences enregistrées",
    matches: (row) => row.registered,
  },
];

const normalize = (value: string) =>
  value
    .normalize("NFD")
    .replace(/\p{Diacritic}/gu, "")
    .toLocaleLowerCase("fr")
    .trim();

function Status({
  tone,
  children,
}: {
  tone: "ok" | "warning" | "neutral";
  children: string;
}) {
  return (
    <span className={`licence-read__state licence-read__state--${tone}`}>
      {children}
    </span>
  );
}

function LicenceTable({ rows }: { rows: LicenceFollowupRow[] }) {
  if (rows.length === 0) return <p>Aucun dossier à afficher.</p>;
  return (
    <div className="licence-read__table">
      <table>
        <thead>
          <tr>
            <th scope="col">Nom</th>
            <th scope="col">Prénom</th>
            <th scope="col">N° licence</th>
            <th scope="col">Type</th>
            <th scope="col">Paiement</th>
            <th scope="col">Justificatif</th>
            <th scope="col">Licence</th>
          </tr>
        </thead>
        <tbody>
          {rows.map((row, index) => (
            <tr
              key={`${row.lastName}-${row.firstName}-${row.licenceNumber}-${index}`}
            >
              <td>{row.lastName}</td>
              <td>{row.firstName}</td>
              <td>{row.licenceNumber || "Non attribué"}</td>
              <td>
                {row.type === "first_application" ? (
                  <Status tone="neutral">Première licence</Status>
                ) : row.type === "renewal" ? (
                  "Renouvellement"
                ) : (
                  "Non renseigné"
                )}
              </td>
              <td>
                {row.paid ? (
                  <Status tone="ok">Payé</Status>
                ) : row.started ? (
                  <Status tone="warning">Non réglé</Status>
                ) : (
                  <Status tone="neutral">Non renseigné</Status>
                )}
              </td>
              <td>
                {row.documentStatus === "received" ? (
                  <Status tone="ok">Reçu</Status>
                ) : row.documentStatus === "rejected" ? (
                  <Status tone="warning">Refusé</Status>
                ) : row.documentStatus === "missing" ? (
                  <Status tone="warning">Attendu</Status>
                ) : (
                  <Status tone="neutral">Non renseigné</Status>
                )}
              </td>
              <td>
                {row.registered ? (
                  <Status tone="ok">Enregistrée</Status>
                ) : row.started ? (
                  <Status tone="neutral">En cours</Status>
                ) : (
                  <Status tone="warning">Sans démarche</Status>
                )}
              </td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

export function LicenceReadView({
  access,
  loading = false,
  error = false,
  preview = false,
}: {
  access: LicenceReadClub[];
  loading?: boolean;
  error?: boolean;
  preview?: boolean;
}) {
  const { user } = useAuth();
  const canReadLicences = access.length > 0;
  const [selectedClub, setSelectedClub] = useState("");
  const [selectedSeason, setSelectedSeason] = useState("");
  const [search, setSearch] = useState("");
  const [filter, setFilter] = useState<Filter>("all");
  const club = access.find((item) => item.clubId === selectedClub) ?? access[0];
  const season =
    club?.seasons.find((item) => item.id === selectedSeason) ??
    club?.seasons[0];
  const enabled = Boolean(user?.id && canReadLicences && club && season);
  const list = useQuery({
    queryKey: [
      preview ? "licence-read-preview-list" : "licence-read-list",
      user?.id,
      club?.clubId,
      season?.id,
    ],
    queryFn: () => {
      if (!club || !season) throw new Error("Saison non sélectionnée.");
      return preview
        ? licenceReadService.previewList(club.clubId, season.id)
        : licenceReadService.followupList(club.clubId, season.id);
    },
    enabled,
    retry: false,
    gcTime: 0,
    staleTime: 0,
    refetchOnWindowFocus: "always",
  });
  const rows =
    enabled && !list.isError && !list.isFetching ? (list.data ?? []) : [];
  const matches = filters.find((item) => item.id === filter)?.matches;
  const visible = rows.filter(
    (row) =>
      matches?.(row) &&
      normalize(
        `${row.lastName} ${row.firstName} ${row.licenceNumber ?? ""}`,
      ).includes(normalize(search)),
  );

  return (
    <section className="licence-read">
      <h1>Suivi des licences</h1>
      {loading ? (
        <p role="status">Vérification de l'accès…</p>
      ) : error || !canReadLicences ? (
        <p role="alert">Vous n'avez pas accès au suivi des licences.</p>
      ) : (
        <>
          <p>
            Lecture seule : licenciés de la saison précédente, licences
            enregistrées et nouvelles demandes de la saison sélectionnée. Le
            justificatif est le certificat médical ou, pour une première
            licence, le formulaire FFPB.
          </p>
          <div className="licence-read__filters">
            <label>
              Club
              <select
                value={club?.clubId ?? ""}
                onChange={(event) => {
                  setSelectedClub(event.target.value);
                  setSelectedSeason("");
                  setSearch("");
                  setFilter("all");
                }}
              >
                {access.map((item) => (
                  <option key={item.clubId} value={item.clubId}>
                    {item.clubName}
                  </option>
                ))}
              </select>
            </label>
            <label>
              Saison
              <select
                value={season?.id ?? ""}
                onChange={(event) => {
                  setSelectedSeason(event.target.value);
                  setFilter("all");
                }}
              >
                {club?.seasons.map((item) => (
                  <option key={item.id} value={item.id}>
                    {item.name}
                  </option>
                ))}
              </select>
            </label>
            <label>
              Rechercher
              <input
                type="search"
                value={search}
                onChange={(event) => setSearch(event.target.value)}
                placeholder="Nom, prénom, licence"
              />
            </label>
            <button
              type="button"
              className="secondary"
              disabled={!enabled || list.isFetching}
              onClick={() => void list.refetch()}
            >
              Actualiser
            </button>
          </div>
          {!season ? (
            <p>Aucune campagne de licences pour ce club.</p>
          ) : list.isFetching || list.isPending ? (
            <p role="status">Chargement des dossiers…</p>
          ) : list.isError ? (
            <p role="alert">Liste indisponible ou accès retiré.</p>
          ) : (
            <section className="licence-read__panel">
              <div className="licence-read__quick-filters">
                {filters.map((item) => (
                  <button
                    key={item.id}
                    type="button"
                    aria-pressed={filter === item.id}
                    className={filter === item.id ? "active" : "secondary"}
                    onClick={() => setFilter(item.id)}
                  >
                    {item.label} ({rows.filter(item.matches).length})
                  </button>
                ))}
              </div>
              <p role="status">{visible.length} ligne(s) affichée(s)</p>
              <LicenceTable rows={visible} />
            </section>
          )}
        </>
      )}
    </section>
  );
}

export function LicenceReadPage() {
  const { access, loading, error } = useLicenceReadAccess();
  return (
    <UserSpaceShell>
      <LicenceReadView access={access} loading={loading} error={error} />
    </UserSpaceShell>
  );
}
