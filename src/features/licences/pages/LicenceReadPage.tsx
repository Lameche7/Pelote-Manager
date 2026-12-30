import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { useAuth } from "@/shared/hooks/useAuth";
import { UserSpaceShell } from "@/features/user-space/components/UserSpaceShell";
import {
  licenceReadService,
  type PaidLicenceRow,
} from "../services/licenceReadService";
import { useLicenceReadAccess } from "../services/useLicenceReadAccess";
import "./LicenceReadPage.css";

function LicenceList({
  title,
  rows,
  total,
}: {
  title: string;
  rows: PaidLicenceRow[];
  total: number;
}) {
  return (
    <section className="licence-read__panel">
      <h2>
        {title} ({total})
      </h2>
      {rows.length === 0 ? (
        <p>Aucun dossier à afficher.</p>
      ) : (
        <div className="licence-read__table">
          <table>
            <thead>
              <tr>
                <th scope="col">Nom</th>
                <th scope="col">Prénom</th>
                <th scope="col">N° licence</th>
                <th scope="col">Justificatif</th>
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
                    {row.type === "renewal"
                      ? "Certificat médical"
                      : "Formulaire FFPB"}
                    {row.documentStatus === "rejected"
                      ? " · Refusé"
                      : row.documentStatus === "missing"
                        ? " · Attendu"
                        : " · Reçu"}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </section>
  );
}

export function LicenceReadPage() {
  const { user } = useAuth();
  const { access, canReadLicences, loading, error } = useLicenceReadAccess();
  const [selectedClub, setSelectedClub] = useState("");
  const [selectedSeason, setSelectedSeason] = useState("");
  const [search, setSearch] = useState("");
  const club = access.find((item) => item.clubId === selectedClub) ?? access[0];
  const season =
    club?.seasons.find((item) => item.id === selectedSeason) ??
    club?.seasons[0];
  const enabled = Boolean(user?.id && canReadLicences && club && season);
  const list = useQuery({
    queryKey: ["paid-licence-read-list", user?.id, club?.clubId, season?.id],
    queryFn: () => {
      if (!club || !season) throw new Error("Saison non sélectionnée.");
      return licenceReadService.paidList(club.clubId, season.id);
    },
    enabled,
    retry: false,
    gcTime: 0,
    staleTime: 0,
    refetchOnWindowFocus: "always",
  });
  const rows =
    enabled && !list.isError && !list.isFetching ? (list.data ?? []) : [];
  const received = rows.filter((row) => row.documentStatus === "received");
  const missing = rows.filter((row) => row.documentStatus !== "received");
  const normalize = (value: string) =>
    value
      .normalize("NFD")
      .replace(/\p{Diacritic}/gu, "")
      .toLocaleLowerCase("fr")
      .trim();
  const filter = (items: PaidLicenceRow[]) =>
    items.filter((row) =>
      normalize(
        `${row.lastName} ${row.firstName} ${row.licenceNumber ?? ""}`,
      ).includes(normalize(search)),
    );

  return (
    <UserSpaceShell>
      <section className="licence-read">
        <h1>Suivi des licences</h1>
        {loading ? (
          <p role="status">Vérification de l'accès…</p>
        ) : error || !canReadLicences ? (
          <p role="alert">Vous n'avez pas accès au suivi des licences.</p>
        ) : (
          <>
            <p>
              Consultation uniquement des dossiers payés. Pour une première
              licence, le justificatif est le formulaire FFPB.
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
                  onChange={(event) => setSelectedSeason(event.target.value)}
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
              <>
                <LicenceList
                  title="Licences payées avec justificatif"
                  rows={filter(received)}
                  total={received.length}
                />
                <LicenceList
                  title="Licences payées sans justificatif utilisable"
                  rows={filter(missing)}
                  total={missing.length}
                />
              </>
            )}
          </>
        )}
      </section>
    </UserSpaceShell>
  );
}
