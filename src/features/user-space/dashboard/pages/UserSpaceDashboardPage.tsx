import { useEffect, useState } from "react";
import type { ComponentType, SVGProps } from "react";
import type { LucideIcon } from "lucide-react";
import { WhistleIcon } from "@/features/refereeing/components/WhistleIcon";
import {
  BadgeCheck,
  BarChart3,
  Bell,
  CalendarDays,
  Clock3,
  CreditCard,
  HandHeart,
  Trophy,
  TrendingUp,
  UserRound,
} from "lucide-react";
import { Link } from "react-router-dom";
import { supabase } from "@/infrastructure/supabase/client";
import { permanentSlotService } from "@/features/reservations/services/permanentSlotService";
import { UserSpaceShell } from "@/features/user-space/components/UserSpaceShell";
import { getGreeting } from "@/features/user-space/domain/userSpace";
import { ROUTES } from "@/shared/config";
import { useVolunteerAccess } from "@/features/volunteers/useVolunteerAccess";
import { useLicenceReadAccess } from "@/features/licences/services/useLicenceReadAccess";
import { useAuth } from "@/shared/hooks/useAuth";
import "./UserSpaceDashboardPage.css";

type DashboardCard = {
  title: string;
  description?: string;
  icon: LucideIcon | ComponentType<SVGProps<SVGSVGElement>>;
  to?: string;
};

const standardCards: DashboardCard[] = [
  {
    title: "Mes réservations",
    description: "Consulter, reprendre un paiement ou annuler une réservation.",
    icon: CalendarDays,
    to: ROUTES.myReservations,
  },
  {
    title: "Ma licence",
    description:
      "Demander ou renouveler votre licence et suivre votre dossier.",
    icon: BadgeCheck,
    to: ROUTES.myLicence,
  },
  {
    title: "Mon profil",
    description: "Consulter vos informations personnelles.",
    icon: UserRound,
    to: ROUTES.myProfile,
  },
  {
    title: "Mes tournois",
    description:
      "Retrouver votre équipe, votre poule et vos prochaines parties.",
    icon: Trophy,
    to: ROUTES.myTournaments,
  },
  { title: "Mes paiements", icon: CreditCard },
  {
    title: "Notifications",
    description: "Lire les informations et alertes publiées par le club.",
    icon: Bell,
    to: ROUTES.myNotifications,
  },
  {
    title: "Mes championnats",
    description:
      "Consulter votre équipe, vos parties, vos résultats et votre poule.",
    icon: TrendingUp,
    to: ROUTES.myChampionships,
  },
  {
    title: "Arbitrage",
    description:
      "Voir les parties à arbitrer et prendre un arbitrage à domicile.",
    icon: WhistleIcon,
    to: ROUTES.myRefereeing,
  },
  {
    title: "Mes statistiques",
    description:
      "Analyser vos résultats de championnats et tournois avec des filtres détaillés.",
    icon: BarChart3,
    to: ROUTES.myStatistics,
  },
];

const permanentSlotCard: DashboardCard = {
  title: "Mes créneaux permanents",
  description:
    "Maintenir ou libérer ponctuellement vos créneaux réservés à l’année.",
  icon: Clock3,
  to: ROUTES.myPermanentSlots,
};

const missionCard: DashboardCard = {
  title: "Mes missions",
  description: "Retrouver vos habilitations et missions bénévoles.",
  icon: HandHeart,
  to: ROUTES.myMissions,
};

const licenceReadCard: DashboardCard = {
  title: "Suivi des licences",
  description: "Consulter les listes des licences payées du club.",
  icon: BadgeCheck,
  to: ROUTES.myLicenceRead,
};

function Card({ card }: { card: DashboardCard }) {
  const Icon = card.icon;
  const content = (
    <>
      <span className="user-dashboard__icon">
        <Icon aria-hidden="true" />
      </span>
      <div>
        <h2>{card.title}</h2>
        {card.description ? (
          <p>{card.description}</p>
        ) : (
          <span className="user-dashboard__soon">Bientôt disponible</span>
        )}
      </div>
      {card.to && (
        <span className="user-dashboard__arrow" aria-hidden="true">
          →
        </span>
      )}
    </>
  );
  return card.to ? (
    <Link className="user-dashboard__card" to={card.to}>
      {content}
    </Link>
  ) : (
    <article
      className="user-dashboard__card user-dashboard__card--disabled"
      aria-disabled="true"
    >
      {content}
    </article>
  );
}

export function UserSpaceDashboardPage() {
  const { profile } = useAuth();
  const { canAccess } = useVolunteerAccess();
  const { canReadLicences } = useLicenceReadAccess();
  const [hasPermanentSlots, setHasPermanentSlots] = useState(false);
  const [birthday, setBirthday] = useState(false);
  const [birthdayDismissed, setBirthdayDismissed] = useState(false);

  useEffect(() => {
    let active = true;
    permanentSlotService
      .hasPermanentSlots()
      .then((hasSlots) => {
        if (active) setHasPermanentSlots(hasSlots);
      })
      .catch(() => undefined);
    return () => {
      active = false;
    };
  }, []);

  useEffect(() => {
    let active = true;
    supabase.rpc("my_pilotoki_birthday").then(
      ({ data, error }) => {
        if (!active || error || !data || typeof data !== "string") return;
        const parts = new Intl.DateTimeFormat("en-US", {
          timeZone: "Europe/Paris",
          month: "2-digit",
          day: "2-digit",
        }).formatToParts(new Date());
        const month = parts.find((part) => part.type === "month")?.value;
        const day = parts.find((part) => part.type === "day")?.value;
        setBirthday(data.slice(5, 10) === `${month}-${day}`);
      },
      () => undefined,
    );
    return () => {
      active = false;
    };
  }, []);

  const cards = hasPermanentSlots
    ? [standardCards[0], permanentSlotCard, ...standardCards.slice(1)]
    : standardCards;

  return (
    <UserSpaceShell>
      <section className="user-dashboard" aria-labelledby="user-space-title">
        <header>
          <p className="user-dashboard__eyebrow">Mon espace</p>
          <h1 id="user-space-title">{getGreeting(profile?.firstName)}</h1>
          <p>Bienvenue dans votre espace personnel.</p>
        </header>
        {birthday && !birthdayDismissed && (
          <aside
            className="user-dashboard__birthday"
            aria-label="Joyeux anniversaire"
          >
            <span className="user-dashboard__birthday-emoji" aria-hidden="true">
              🎂 🎉 🥳
            </span>
            <div>
              <h2>
                Joyeux anniversaire
                {profile?.firstName ? ` ${profile.firstName}` : ""} !
              </h2>
              <p>
                Toute l’équipe de Pilotoki te souhaite une superbe journée,
                pleine de beaux points et de victoires ! 🎾
              </p>
            </div>
            <button
              type="button"
              onClick={() => setBirthdayDismissed(true)}
              aria-label="Fermer le message d’anniversaire"
            >
              ×
            </button>
          </aside>
        )}
        <div className="user-dashboard__grid">
          {[
            ...cards,
            ...(canAccess ? [missionCard] : []),
            ...(canReadLicences ? [licenceReadCard] : []),
          ].map((card) => (
            <Card key={card.title} card={card} />
          ))}
        </div>
      </section>
    </UserSpaceShell>
  );
}
