import { useEffect, useRef, useState, type CSSProperties } from "react";
import {
  clubBrandingUploadService,
  type BrandingImageKind,
} from "../services/clubBrandingUploadService";
import { clubAdminService, type Club } from "../services/clubAdminService";
import "./ClubPages.css";
import "./ClubBranding.css";

/**
 * Scoped information editor. Mount only after server-side lease issuance has
 * been confirmed by the caller. The RPC independently checks the lease on
 * every read and write; the selected club id never grants access by itself.
 *
 * Branding images use a dedicated lease-scoped upload and update operation.
 * Other media management, publishing and legacy administration stay excluded.
 */
export function PlatformClubInformationEditor({ clubId }: { clubId: string }) {
  const [club, setClub] = useState<Club | null>(null);
  const currentClubId = useRef(clubId);
  currentClubId.current = clubId;
  const [error, setError] = useState("");
  const [saving, setSaving] = useState(false);
  const [uploading, setUploading] = useState<BrandingImageKind | null>(null);
  const [loading, setLoading] = useState(true);
  const [success, setSuccess] = useState("");

  useEffect(() => {
    let active = true;
    setClub(null);
    setError("");
    setSuccess("");
    setUploading(null);
    setSaving(false);
    setLoading(true);
    clubAdminService
      .getClubForPlatformLease(clubId)
      .then((result) => {
        if (active) setClub(result);
      })
      .catch(() => {
        if (active) setError("Accès au club refusé ou autorisation expirée.");
      })
      .finally(() => {
        if (active) setLoading(false);
      });
    return () => {
      active = false;
    };
  }, [clubId]);

  if (loading) return <p role="status">Vérification de l’autorisation…</p>;
  if (!club) return <p role="alert">{error || "Club indisponible."}</p>;

  const fields: Array<{ key: keyof Club; label: string; type?: string }> = [
    { key: "name", label: "Nom du club" },
    { key: "affiliationNumber", label: "Numéro d’affiliation" },
    { key: "email", label: "E-mail", type: "email" },
    { key: "phone", label: "Téléphone", type: "tel" },
    { key: "website", label: "Site internet", type: "url" },
    { key: "socialLinks", label: "Réseaux sociaux" },
    { key: "address", label: "Adresse" },
    { key: "notes", label: "Informations diverses" },
    { key: "foundedYear", label: "Année de création" },
    { key: "tagline", label: "Slogan du club" },
    { key: "presentationTitle", label: "Titre de présentation" },
  ];
  const update = (key: keyof Club, value: string) => {
    setClub((previous) => {
      if (!previous || previous.id !== clubId) return previous;
      return { ...previous, [key]: value };
    });
  };

  const colors = [
    { key: "primaryColor", label: "Couleur principale" },
    { key: "secondaryColor", label: "Couleur secondaire" },
    { key: "accentColor", label: "Couleur d’accent" },
    { key: "neutralColor", label: "Couleur neutre" },
  ] as const;
  const disabled = saving || uploading !== null;
  const updateBranding = async (kind: BrandingImageKind, file: File | null) => {
    if (disabled || club.id !== clubId) return;
    setUploading(kind);
    setError("");
    setSuccess("");
    try {
      const url = await clubBrandingUploadService.setForPlatformLease(
        clubId,
        kind,
        file,
      );
      if (currentClubId.current !== clubId) return;
      update(kind === "logo" ? "logoUrl" : "heroImageUrl", url);
      setSuccess(file ? "Image enregistrée." : "Image retirée.");
      window.dispatchEvent(new CustomEvent("club-branding-updated"));
    } catch (error: unknown) {
      if (currentClubId.current !== clubId) return;
      setError(
        error instanceof Error
          ? error.message
          : "Image non enregistrée. Vérifiez votre autorisation.",
      );
    } finally {
      if (currentClubId.current === clubId) setUploading(null);
    }
  };

  return (
    <section className="admin-page">
      <header className="admin-page__header">
        <h1>Informations du club sélectionné</h1>
        <p className="admin-page__lead">
          Personnalisez les coordonnées, le logo, la photo d’accueil et les
          couleurs du club sélectionné.
        </p>
      </header>
      <form
        className="admin-card club-form"
        onSubmit={async (event) => {
          event.preventDefault();
          if (disabled || !club || club.id !== clubId) return;
          setSaving(true);
          setError("");
          setSuccess("");
          try {
            await clubAdminService.updateClubForPlatformLease(club);
            if (currentClubId.current !== clubId) return;
            const refreshed =
              await clubAdminService.getClubForPlatformLease(clubId);
            if (currentClubId.current !== clubId) return;
            setClub(refreshed);
            setSuccess("Informations enregistrées.");
            window.dispatchEvent(new CustomEvent("club-branding-updated"));
          } catch {
            if (currentClubId.current !== clubId) return;
            setClub(null);
            setError(
              "Modification refusée ou autorisation expirée. Rechargez l’accès.",
            );
          } finally {
            if (currentClubId.current === clubId) setSaving(false);
          }
        }}
      >
        {fields.map(({ key, label, type }) => (
          <label key={key}>
            {label}
            <input
              type={type ?? "text"}
              value={String(club[key])}
              disabled={disabled}
              onChange={(event) => update(key, event.target.value)}
              pattern={key === "foundedYear" ? "[0-9]{4}" : undefined}
            />
          </label>
        ))}
        <label className="club-form__wide">
          Texte de présentation
          <textarea
            value={club.presentationText}
            maxLength={3000}
            disabled={disabled}
            onChange={(event) => update("presentationText", event.target.value)}
          />
        </label>
        <div className="club-form__section club-form__wide">
          <h2>Identité visuelle</h2>
          <p>
            Les images sont appliquées immédiatement. Enregistrez les couleurs
            pour les appliquer.
          </p>
        </div>
        {(["logo", "hero"] as const).map((kind) => {
          const label =
            kind === "logo" ? "Logo du club" : "Photo d’arrière-plan";
          const url = kind === "logo" ? club.logoUrl : club.heroImageUrl;
          return (
            <div
              className="club-form__wide"
              key={kind}
              style={{ display: "grid", gap: 10 }}
            >
              <strong>{label}</strong>
              <p>PNG, JPG ou WebP — 2 Mo maximum.</p>
              {url && (
                <img
                  src={url}
                  alt={label}
                  style={{
                    maxWidth: 260,
                    maxHeight: 140,
                    objectFit: "contain",
                  }}
                />
              )}
              <label>
                {uploading === kind
                  ? "Téléversement en cours…"
                  : url
                    ? "Remplacer l’image"
                    : "Choisir une image"}
                <input
                  type="file"
                  accept="image/png,image/jpeg,image/webp"
                  disabled={disabled}
                  onChange={(event) => {
                    const file = event.currentTarget.files?.[0];
                    event.currentTarget.value = "";
                    if (file) void updateBranding(kind, file);
                  }}
                />
              </label>
              {url && (
                <button
                  type="button"
                  disabled={disabled}
                  onClick={() => void updateBranding(kind, null)}
                >
                  Retirer l’image
                </button>
              )}
            </div>
          );
        })}
        <div className="club-branding-colors club-form__wide">
          {colors.map(({ key, label }) => (
            <label key={key}>
              <span>{label}</span>
              <div className="club-branding-color-input">
                <input
                  type="color"
                  aria-label={`${label} — sélecteur`}
                  value={
                    /^#[0-9a-f]{6}$/i.test(club[key]) ? club[key] : "#000000"
                  }
                  disabled={disabled}
                  onChange={(event) => update(key, event.target.value)}
                />
                <input
                  type="text"
                  aria-label={`${label} — code hexadécimal`}
                  pattern="#[0-9A-Fa-f]{6}"
                  required
                  value={club[key]}
                  disabled={disabled}
                  onChange={(event) => update(key, event.target.value)}
                />
              </div>
            </label>
          ))}
        </div>
        <div
          className="club-branding-preview club-form__wide"
          style={
            {
              "--preview-primary": club.primaryColor,
              "--preview-secondary": club.secondaryColor,
              "--preview-accent": club.accentColor,
              "--preview-neutral": club.neutralColor,
              "--preview-hero": club.heroImageUrl
                ? `url("${club.heroImageUrl}")`
                : "none",
            } as CSSProperties
          }
        >
          <div className="club-branding-preview__hero">
            {club.logoUrl && <img src={club.logoUrl} alt="" />}
            <span>{club.name}</span>
            <strong>Bienvenue</strong>
          </div>
          <div className="club-branding-preview__palette">
            <span title="Principale" />
            <span title="Secondaire" />
            <span title="Accent" />
            <span title="Neutre" />
          </div>
        </div>
        <button type="submit" disabled={disabled}>
          {saving ? "Enregistrement…" : "Enregistrer"}
        </button>
        {error && <p role="alert">{error}</p>}
        {success && <p role="status">{success}</p>}
      </form>
    </section>
  );
}
