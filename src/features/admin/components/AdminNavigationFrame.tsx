import { useEffect, useState, type ReactNode } from "react";
import {
  BarChart3,
  CalendarDays,
  ChevronDown,
  CircleHelp,
  CreditCard,
  FlaskConical,
  House,
  LayoutDashboard,
  Megaphone,
  Menu,
  PanelLeftClose,
  PanelLeftOpen,
  Radio,
  Search,
  Settings,
  Trophy,
  Users,
  X,
} from "lucide-react";
import { Link, useLocation } from "react-router-dom";

export type AdminNavigationLink = {
  label: string;
  to: string;
  active: boolean;
};

export type AdminNavigationGroup = {
  label: string;
  links: AdminNavigationLink[];
};

export type AdminNavigationItem = AdminNavigationLink | AdminNavigationGroup;

const icons = {
  "Tableau de bord": LayoutDashboard,
  Club: House,
  Réservations: CalendarDays,
  Licenciés: Users,
  Évènements: CalendarDays,
  Tournois: Trophy,
  "Laboratoire de planification": FlaskConical,
  Championnats: Trophy,
  Arbitrage: Users,
  "Recherche licenciés": Search,
  Communication: Megaphone,
  Statistiques: BarChart3,
  Paiements: CreditCard,
  "Pilotoki Live": Radio,
  Paramètres: Settings,
} as const;

function readPreference<T>(key: string, fallback: T): T {
  try {
    const value = localStorage.getItem(key);
    return value === null ? fallback : (JSON.parse(value) as T);
  } catch {
    return fallback;
  }
}

function savePreference(key: string, value: unknown) {
  try {
    localStorage.setItem(key, JSON.stringify(value));
  } catch {
    // Navigation remains usable if storage is unavailable.
  }
}

export function AdminNavigationFrame({
  clubName,
  items,
  children,
  superAdmin = false,
}: {
  clubName: string;
  items: AdminNavigationItem[];
  children: ReactNode;
  superAdmin?: boolean;
}) {
  const location = useLocation();
  const storageKey = "pilotoki:admin-navigation";
  const [collapsed, setCollapsed] = useState(
    () => readPreference<boolean>(storageKey + ":collapsed", false) === true,
  );
  const [openGroups, setOpenGroups] = useState<string[]>(() => {
    const stored = readPreference<unknown>(storageKey + ":groups", []);
    return Array.isArray(stored)
      ? stored.filter((value): value is string => typeof value === "string")
      : [];
  });
  const [mobileOpen, setMobileOpen] = useState(false);
  const activeGroup = items.find(
    (item) => "links" in item && item.links.some((link) => link.active),
  )?.label;
  const currentLabel =
    items
      .flatMap((item) => ("links" in item ? item.links : [item]))
      .find((link) => link.active)?.label ?? "Administration";

  useEffect(() => {
    setMobileOpen(false);
  }, [location.pathname, location.search]);

  useEffect(() => {
    if (activeGroup) {
      setOpenGroups((previous) =>
        previous.includes(activeGroup) ? previous : [...previous, activeGroup],
      );
    }
  }, [activeGroup, location.pathname, location.search]);

  useEffect(() => {
    savePreference(storageKey + ":collapsed", collapsed);
    savePreference(storageKey + ":groups", openGroups);
  }, [collapsed, openGroups]);

  const renderLink = (link: AdminNavigationLink, nested = false) => {
    const Icon = icons[link.label as keyof typeof icons] ?? House;
    return (
      <Link
        key={link.to}
        to={link.to}
        title={link.label}
        aria-label={link.label}
        aria-current={link.active ? "page" : undefined}
        className={`admin-shell__link${link.active ? " admin-shell__link--active" : ""}`}
        onClick={() => setMobileOpen(false)}
      >
        {!nested && <Icon aria-hidden="true" size={18} />}
        <span className="admin-shell__nav-label">{link.label}</span>
      </Link>
    );
  };

  return (
    <div
      className={`admin-shell${collapsed ? " admin-shell--collapsed" : ""}`}
      onKeyDown={(event) => {
        if (event.key === "Escape") setMobileOpen(false);
      }}
    >
      <div className="admin-shell__mobile-bar">
        <div>
          <span>Administration · {clubName}</span>
          <strong>{currentLabel}</strong>
        </div>
        <button
          type="button"
          className="admin-shell__menu-toggle"
          aria-label={mobileOpen ? "Fermer le menu" : "Ouvrir le menu"}
          aria-controls="admin-navigation"
          aria-expanded={mobileOpen}
          onClick={() => setMobileOpen((open) => !open)}
        >
          {mobileOpen ? <X aria-hidden="true" /> : <Menu aria-hidden="true" />}
          <span>{mobileOpen ? "Fermer" : "Menu"}</span>
        </button>
      </div>
      <aside
        id="admin-navigation"
        className={`admin-shell__sidebar${mobileOpen ? " admin-shell__sidebar--open" : ""}`}
      >
        <header>
          <span className="admin-shell__nav-label">
            {superAdmin ? "Super Admin" : "Back Office"}
          </span>
          <strong className="admin-shell__nav-label">Administration</strong>
          <small className="admin-shell__nav-label">{clubName}</small>
          <button
            type="button"
            className="admin-shell__collapse"
            aria-label={collapsed ? "Agrandir le menu" : "Réduire le menu"}
            title={collapsed ? "Agrandir le menu" : "Réduire le menu"}
            aria-expanded={!collapsed}
            onClick={() => setCollapsed((value) => !value)}
          >
            {collapsed ? (
              <PanelLeftOpen aria-hidden="true" size={20} />
            ) : (
              <PanelLeftClose aria-hidden="true" size={20} />
            )}
          </button>
        </header>
        <nav aria-label="Navigation de l’administration">
          {items.map((item, index) => {
            if (!("links" in item)) return renderLink(item);
            const Icon = icons[item.label as keyof typeof icons] ?? House;
            const expanded = openGroups.includes(item.label);
            const id = `admin-navigation-group-${index}`;
            return (
              <section key={item.label} className="admin-shell__group">
                <button
                  type="button"
                  className={`admin-shell__group-toggle${activeGroup === item.label ? " admin-shell__group-toggle--active" : ""}`}
                  aria-label={item.label}
                  title={item.label}
                  aria-expanded={expanded}
                  aria-controls={id}
                  onClick={() => {
                    if (
                      collapsed &&
                      window.matchMedia("(min-width: 50.01rem)").matches
                    ) {
                      setCollapsed(false);
                      setOpenGroups((previous) =>
                        previous.includes(item.label)
                          ? previous
                          : [...previous, item.label],
                      );
                    } else {
                      setOpenGroups((previous) =>
                        previous.includes(item.label)
                          ? previous.filter((label) => label !== item.label)
                          : [...previous, item.label],
                      );
                    }
                  }}
                >
                  <Icon aria-hidden="true" size={18} />
                  <span className="admin-shell__nav-label">{item.label}</span>
                  <ChevronDown
                    className="admin-shell__chevron"
                    aria-hidden="true"
                    size={15}
                  />
                </button>
                <div
                  id={id}
                  className="admin-shell__group-links"
                  hidden={!expanded}
                >
                  {item.links.map((link) => renderLink(link, true))}
                </div>
              </section>
            );
          })}
          <details className="admin-shell__help">
            <summary title="Aide à la navigation">
              <CircleHelp aria-hidden="true" size={18} />
              <span className="admin-shell__nav-label">Aide</span>
            </summary>
            <p>
              Ouvrez une rubrique pour accéder à ses fonctions. Réduisez le menu
              pour agrandir votre espace de travail.
            </p>
          </details>
        </nav>
      </aside>
      <main className="admin-shell__content">{children}</main>
    </div>
  );
}
