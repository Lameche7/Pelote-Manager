// Keep administrative placeholders separate from real financial dossiers.
type RequestIdentity = {
  id: string;
  memberId: string | null;
  firstName: string;
  lastName: string;
  licenceNumber: string | null;
  email: string;
  status: string;
};

type MemberIdentity = {
  id: string;
  firstName: string;
  lastName: string;
  licenceNumber: string;
  registered: boolean;
};

export type LicenceRosterFilter =
  | "all"
  | "initiated"
  | "no_dossier"
  | "in_progress"
  | "pending_documents"
  | "pending_payment"
  | "ready_for_review"
  | "document_rejected"
  | "approved"
  | "licensed"
  | "cancelled";

type RosterRow<R extends RequestIdentity, M extends MemberIdentity> =
  { kind: "request"; request: R } | { kind: "member"; member: M };

export const buildLicenceRoster = <
  R extends RequestIdentity,
  M extends MemberIdentity,
>(
  requests: readonly R[],
  members: readonly M[],
): RosterRow<R, M>[] => {
  const linked = new Set(
    requests.flatMap((request) => (request.memberId ? [request.memberId] : [])),
  );
  return [
    ...requests.map((request) => ({ kind: "request" as const, request })),
    ...members
      .filter((member) => !linked.has(member.id))
      .map((member) => ({ kind: "member" as const, member })),
  ];
};

const normalize = (value: string) =>
  value
    .normalize("NFD")
    .replace(/\p{Diacritic}/gu, "")
    .trim()
    .toLowerCase();

export const licenceRosterRows = <
  R extends RequestIdentity,
  M extends MemberIdentity,
>(
  rows: readonly RosterRow<R, M>[],
  filter: LicenceRosterFilter,
  search: string,
  ascending = true,
) => {
  const term = normalize(search);
  return rows
    .filter((row) => {
      const matchesFilter =
        filter === "all" ||
        (row.kind === "member"
          ? filter === "no_dossier" ||
            (filter === "licensed" && row.member.registered)
          : filter === "initiated" ||
            (filter === "in_progress"
              ? !["approved", "licensed", "cancelled"].includes(
                  row.request.status,
                )
              : row.request.status === filter));
      if (!matchesFilter) return false;
      const person = row.kind === "request" ? row.request : row.member;
      return normalize(
        [
          person.lastName,
          person.firstName,
          person.firstName,
          person.lastName,
          person.licenceNumber,
          row.kind === "request" ? row.request.email : "",
        ]
          .filter(Boolean)
          .join(" "),
      ).includes(term);
    })
    .sort((a, b) => {
      const x = a.kind === "request" ? a.request : a.member;
      const y = b.kind === "request" ? b.request : b.member;
      const order =
        x.lastName.localeCompare(y.lastName, "fr") ||
        x.firstName.localeCompare(y.firstName, "fr") ||
        x.id.localeCompare(y.id);
      return ascending ? order : -order;
    });
};
