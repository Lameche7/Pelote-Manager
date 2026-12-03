import { useEffect, useMemo, useRef, useState, type FormEvent } from "react";
import {
  BadgeCheck,
  CreditCard,
  Download,
  FileCheck2,
  FileUp,
  RefreshCcw,
} from "lucide-react";
import { UserSpaceShell } from "@/features/user-space/components/UserSpaceShell";
import {
  RequiredFieldMark,
  RequiredFieldsNotice,
} from "@/shared/components/forms/RequiredField";
import { useAuth } from "@/shared/hooks/useAuth";
import {
  licenceService,
  type LicenceClubOption,
  type LicencePaymentMode,
  type LicencePortal,
  type LicenceRequestStatus,
} from "../services/licenceService";
import "./MyLicencePage.css";

const euro = (cents: number) =>
  new Intl.NumberFormat("fr-FR", {
    style: "currency",
    currency: "EUR",
  }).format(cents / 100);

const STATUS_LABELS: Record<LicenceRequestStatus, string> = {
  pending_documents: "Document à fournir",
  pending_payment: "Paiement à effectuer",
  ready_for_review: "Dossier complet · en attente de validation",
  document_rejected: "Document à remplacer",
  approved: "Dossier validé par le club",
  licensed: "Licence enregistrée",
  cancelled: "Demande annulée",
};

export function MyLicencePage() {
  const { profile } = useAuth();
  const [portal, setPortal] = useState<LicencePortal | null>(null);
  const [clubOptions, setClubOptions] = useState<LicenceClubOption[]>([]);
  const [selectedClubId, setSelectedClubId] = useState("");
  const [paymentMode, setPaymentMode] = useState<LicencePaymentMode>("test");
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");
  const [uploading, setUploading] = useState(false);
  const [retryFile, setRetryFile] = useState<File | null>(null);
  const uploadLock = useRef(false);
  const documentReady = Boolean(
    portal?.request?.documentPath &&
    portal.request.documentUploadedAt &&
    portal.request.status !== "document_rejected",
  );

  const load = async (preferredClubId?: string) => {
    setLoading(true);
    setError("");
    setPortal(null);
    setRetryFile(null);
    try {
      const nextClubOptions = await licenceService.listMyClubs();
      const selectedClub =
        nextClubOptions.find((club) => club.clubId === preferredClubId) ??
        nextClubOptions.find((club) => club.isDefault) ??
        nextClubOptions.find((club) => club.memberId !== null) ??
        nextClubOptions[0];

      setClubOptions(nextClubOptions);
      setSelectedClubId(selectedClub?.clubId ?? "");

      if (!selectedClub) {
        setPortal(null);
        setPaymentMode("test");
        return;
      }

      const nextPortal = await licenceService.getMyPortal(selectedClub.clubId);
      setPortal(nextPortal);
      setPaymentMode(nextPortal.campaign?.paymentMode ?? "test");
    } catch (caught) {
      setError(
        caught instanceof Error
          ? caught.message
          : "Impossible de charger votre licence.",
      );
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    void load();
  }, []);

  const amount = useMemo(() => {
    if (!portal?.campaign) return 0;
    return portal.recommendedType === "renewal"
      ? portal.campaign.renewalPriceCents
      : portal.campaign.firstApplicationPriceCents;
  }, [portal]);

  const startRenewal = async () => {
    setBusy(true);
    setError("");
    try {
      await licenceService.startMyRequest(selectedClubId);
      await load(selectedClubId);
    } catch (caught) {
      setError(
        caught instanceof Error
          ? caught.message
          : "Impossible de démarrer la demande.",
      );
    } finally {
      setBusy(false);
    }
  };

  const startFirstApplication = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    const form = new FormData(event.currentTarget);
    setBusy(true);
    setError("");
    try {
      await licenceService.startMyRequest(selectedClubId, {
        firstName: String(form.get("firstName") || ""),
        lastName: String(form.get("lastName") || ""),
        birthDate: String(form.get("birthDate") || ""),
        gender: String(form.get("gender") || ""),
        phone: String(form.get("phone") || ""),
      });
      await load(selectedClubId);
    } catch (caught) {
      setError(
        caught instanceof Error
          ? caught.message
          : "Impossible de démarrer la demande.",
      );
    } finally {
      setBusy(false);
    }
  };

  const downloadTemplate = async () => {
    if (!portal?.campaign?.applicationFormPath) return;
    setBusy(true);
    setError("");
    try {
      window.open(
        await licenceService.getTemplateUrl(
          portal.campaign.applicationFormPath,
        ),
        "_blank",
        "noopener,noreferrer",
      );
    } catch (caught) {
      setError(
        caught instanceof Error
          ? caught.message
          : "Impossible d’ouvrir le formulaire.",
      );
    } finally {
      setBusy(false);
    }
  };

  const uploadDocument = async (file: File) => {
    const request = portal?.request;
    if (!request || busy || uploadLock.current) return;
    uploadLock.current = true;
    setUploading(true);
    setBusy(true);
    setError("");
    setMessage("");
    setRetryFile(file);
    try {
      await licenceService.uploadMyDocument(request.id, file);
      const refreshed = await licenceService.getMyPortal(selectedClubId);
      if (
        refreshed.request?.id !== request.id ||
        !refreshed.request.documentPath ||
        !refreshed.request.documentUploadedAt ||
        refreshed.request.documentOriginalName !== file.name.trim() ||
        refreshed.request.status === "document_rejected"
      ) {
        throw new Error("Le dépôt n’a pas pu être confirmé. Réessayez.");
      }
      setPortal(refreshed);
      setRetryFile(null);
      setMessage("Document transmis au club.");
    } catch (caught) {
      setError(
        caught instanceof Error
          ? caught.message
          : "Impossible d’envoyer le document.",
      );
    } finally {
      uploadLock.current = false;
      setUploading(false);
      setBusy(false);
    }
  };

  const simulatePayment = async (paymentId: string) => {
    const accepted = window.confirm(
      "MODE TEST — Aucun paiement réel ne sera effectué.\n\nOK : simuler un paiement accepté\nAnnuler : choisir un refus ou une annulation",
    );

    let outcome: "paid" | "failed" | "cancelled" = "paid";
    if (!accepted) {
      const refused = window.confirm(
        "Simuler un paiement refusé ?\n\nOK : paiement refusé\nAnnuler : paiement abandonné",
      );
      outcome = refused ? "failed" : "cancelled";
    }

    await licenceService.simulatePayment(paymentId, outcome);

    if (outcome === "paid") {
      setMessage("Paiement simulé accepté. Le dossier a été mis à jour.");
    } else if (outcome === "failed") {
      setMessage("Paiement simulé refusé. Vous pouvez réessayer.");
    } else {
      setMessage("Paiement simulé annulé. Vous pouvez réessayer.");
    }
    await load(selectedClubId);
  };

  const pay = async () => {
    if (
      !portal?.request ||
      busy ||
      uploading ||
      uploadLock.current ||
      portal.request.payment?.status === "paid" ||
      ["approved", "licensed", "cancelled"].includes(portal.request.status)
    )
      return;
    setBusy(true);
    setError("");
    setMessage("");
    try {
      const prepared = await licenceService.preparePayment(portal.request.id);
      if (prepared.alreadyPaid) {
        await load(selectedClubId);
        setMessage("Paiement déjà reçu. Aucun nouveau règlement nécessaire.");
        return;
      }
      if (prepared.mode === "test") {
        await simulatePayment(prepared.paymentId);
        return;
      }
      if (!prepared.redirectUrl) {
        throw new Error("Lien HelloAsso introuvable.");
      }
      window.location.assign(prepared.redirectUrl);
    } catch (caught) {
      setError(
        caught instanceof Error
          ? caught.message
          : "Impossible de lancer le paiement.",
      );
    } finally {
      setBusy(false);
    }
  };

  return (
    <UserSpaceShell>
      <section className="my-licence" aria-labelledby="my-licence-title">
        <header className="my-licence__header">
          <div>
            <p>Mon espace</p>
            <h1 id="my-licence-title">Ma licence</h1>
            <span>
              Demandez ou renouvelez votre licence directement auprès du club.
            </span>
          </div>
          <button
            type="button"
            className="secondary"
            onClick={() => void load(selectedClubId)}
            disabled={loading || busy}
          >
            <RefreshCcw aria-hidden="true" /> Actualiser
          </button>
        </header>

        {clubOptions.length > 1 && (
          <label className="my-licence__club-picker">
            <span>Club concerné</span>
            <select
              value={selectedClubId}
              disabled={loading || busy}
              onChange={(event) => {
                setMessage("");
                void load(event.target.value);
              }}
            >
              {clubOptions.map((club) => (
                <option key={club.clubId} value={club.clubId}>
                  {club.clubName} · {club.seasonName}
                </option>
              ))}
            </select>
          </label>
        )}

        {error && (
          <p
            className="my-licence__alert my-licence__alert--error"
            role="alert"
          >
            {error}
          </p>
        )}
        {message && (
          <p className="my-licence__alert" role="status">
            {message}
          </p>
        )}

        {loading ? (
          <p role="status">Chargement de votre situation…</p>
        ) : !portal?.campaign ? (
          <article className="my-licence__card">
            <h2>Aucune campagne ouverte</h2>
            <p>
              Le club n’a pas encore ouvert les demandes de licence pour une
              nouvelle saison.
            </p>
          </article>
        ) : portal.licensedForCampaign ? (
          <article className="my-licence__card my-licence__card--success">
            <BadgeCheck aria-hidden="true" />
            <div>
              <h2>Licence {portal.campaign.seasonName} valide</h2>
              <p>Votre licence est déjà enregistrée pour cette saison.</p>
              {portal.member && (
                <strong>N° {portal.member.licenceNumber}</strong>
              )}
            </div>
          </article>
        ) : !portal.campaign.isOpen ? (
          <article className="my-licence__card">
            <h2>Campagne {portal.campaign.seasonName}</h2>
            <p>
              La campagne est configurée mais n’est pas ouverte actuellement.
            </p>
          </article>
        ) : !portal.request ? (
          portal.recommendedType === "renewal" ? (
            <article className="my-licence__card">
              <div className="my-licence__badge">Renouvellement</div>
              <h2>Renouveler ma licence {portal.campaign.seasonName}</h2>
              <p>
                Pour un renouvellement, il vous suffit de déposer votre
                certificat médical et régler la licence, dans l’ordre de votre
                choix.
              </p>
              <div className="my-licence__price">{euro(amount)}</div>
              {portal.campaign.instructions && (
                <p>{portal.campaign.instructions}</p>
              )}
              <button
                type="button"
                disabled={busy}
                onClick={() => void startRenewal()}
              >
                Commencer mon renouvellement
              </button>
            </article>
          ) : (
            <article className="my-licence__card">
              <div className="my-licence__badge">Première licence</div>
              <h2>Demander une première licence</h2>
              <p>
                Téléchargez d’abord le formulaire FFPB, complétez-le et
                faites-le viser si nécessaire. Vous pourrez ensuite le déposer
                ici. Vous pouvez régler votre licence avant ou après le dépôt.
              </p>
              <div className="my-licence__actions">
                <button
                  type="button"
                  className="secondary"
                  disabled={busy || !portal.campaign.applicationFormPath}
                  onClick={() => void downloadTemplate()}
                >
                  <Download aria-hidden="true" /> Télécharger le formulaire
                </button>
                <strong>{euro(amount)}</strong>
              </div>
              <form
                className="my-licence__form"
                onSubmit={(event) => void startFirstApplication(event)}
              >
                <RequiredFieldsNotice />
                <label>
                  Prénom <RequiredFieldMark />
                  <input
                    name="firstName"
                    required
                    defaultValue={profile?.firstName ?? ""}
                  />
                </label>
                <label>
                  Nom <RequiredFieldMark />
                  <input
                    name="lastName"
                    required
                    defaultValue={profile?.lastName ?? ""}
                  />
                </label>
                <label>
                  Date de naissance <RequiredFieldMark />
                  <input name="birthDate" type="date" required />
                </label>
                <label>
                  Sexe <RequiredFieldMark />
                  <select name="gender" required>
                    <option value="">Choisir</option>
                    <option value="female">Femme</option>
                    <option value="male">Homme</option>
                  </select>
                </label>
                <label>
                  Téléphone
                  <input name="phone" type="tel" />
                </label>
                <button disabled={busy}>Créer ma demande</button>
              </form>
            </article>
          )
        ) : (
          <div className="my-licence__stack">
            <article className="my-licence__card">
              <div className="my-licence__request-head">
                <div>
                  <div className="my-licence__badge">
                    {portal.request.type === "renewal"
                      ? "Renouvellement"
                      : "Première licence"}
                  </div>
                  <h2>{portal.campaign.seasonName}</h2>
                </div>
                <strong>{STATUS_LABELS[portal.request.status]}</strong>
              </div>
              {portal.request.rejectionReason && (
                <p className="my-licence__alert my-licence__alert--error">
                  Document refusé : {portal.request.rejectionReason}
                </p>
              )}
            </article>

            <div className="my-licence__steps">
              {portal.request.type === "first_application" && (
                <article className="my-licence__card">
                  <Download aria-hidden="true" />
                  <h3>1. Formulaire FFPB</h3>
                  <p>
                    Téléchargez le formulaire de première demande et
                    complétez-le avant de le déposer.
                  </p>
                  <button
                    type="button"
                    className="secondary"
                    disabled={busy || !portal.campaign.applicationFormPath}
                    onClick={() => void downloadTemplate()}
                  >
                    Télécharger
                  </button>
                </article>
              )}

              <article className="my-licence__card">
                {portal.request.documentPath ? (
                  <FileCheck2 aria-hidden="true" />
                ) : (
                  <FileUp aria-hidden="true" />
                )}
                <h3>
                  {portal.request.type === "renewal"
                    ? "Certificat médical"
                    : "Formulaire complété"}
                </h3>
                <p>
                  {portal.request.documentOriginalName ??
                    "Aucun document transmis"}
                </p>
                {documentReady && !uploading && !retryFile && (
                  <p
                    className="my-licence__alert my-licence__alert--success"
                    role="status"
                  >
                    ✓ Document transmis au club
                  </p>
                )}
                {portal.request.status !== "approved" &&
                  portal.request.status !== "licensed" &&
                  portal.request.status !== "cancelled" && (
                    <div className="my-licence__form">
                      <label>
                        {portal.request.documentPath
                          ? "Remplacer le document"
                          : "Choisir un document"}{" "}
                        <RequiredFieldMark />
                        <input
                          name="document"
                          type="file"
                          disabled={busy}
                          accept="application/pdf,image/jpeg,image/png,image/webp,.pdf,.jpg,.jpeg,.png,.webp"
                          onChange={(event) => {
                            const file = event.currentTarget.files?.[0];
                            event.currentTarget.value = "";
                            if (file) void uploadDocument(file);
                          }}
                        />
                      </label>
                      {retryFile && (
                        <p className="my-licence__upload-filename">
                          {retryFile.name}
                        </p>
                      )}
                      {uploading && (
                        <div
                          className="my-licence__upload-progress"
                          role="status"
                        >
                          Envoi du document en cours…
                          <progress aria-label="Téléchargement du document" />
                        </div>
                      )}
                      {retryFile && !uploading && (
                        <button
                          type="button"
                          disabled={busy}
                          onClick={() => void uploadDocument(retryFile)}
                        >
                          Réessayer le dépôt
                        </button>
                      )}
                    </div>
                  )}
              </article>

              <article className="my-licence__card">
                <CreditCard aria-hidden="true" />
                <h3>Paiement</h3>
                <div className="my-licence__price">
                  {euro(portal.request.amountCents)}
                </div>
                {!documentReady &&
                  portal.request.status !== "cancelled" && (
                    <p className="my-licence__alert my-licence__alert--error">
                      {portal.request.payment?.status === "paid"
                        ? "Votre paiement est reçu, mais votre dossier reste incomplet. Transmettez un justificatif pour permettre au club de valider votre licence."
                        : "Vous pouvez payer dès maintenant. Votre licence ne pourra être validée qu’après réception et contrôle de votre justificatif."}
                    </p>
                  )}
                {portal.request.payment?.status === "paid" ? (
                  <strong>✓ Paiement reçu</strong>
                ) : portal.request.status === "approved" ||
                  portal.request.status === "licensed" ? null : (
                  <button
                    type="button"
                    disabled={busy || portal.request.status === "cancelled"}
                    onClick={() => void pay()}
                  >
                    {paymentMode === "test"
                      ? "Simuler le paiement (mode test)"
                      : "Payer avec HelloAsso"}
                  </button>
                )}
              </article>
            </div>
          </div>
        )}
      </section>
    </UserSpaceShell>
  );
}
