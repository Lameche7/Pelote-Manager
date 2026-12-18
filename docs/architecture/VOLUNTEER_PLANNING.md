# Bénévoles et planning des missions

Premier lot : désignation de comptes existants par un administrateur du club,
postes personnalisables, habilitation permanente ou temporaire liée à une
manifestation (avec ou sans tournoi). L'accès personnel est vérifié par compte
et non par statut de licence. Aucun rôle sportif ou administratif n'est changé.
Les administrateurs dotés de `settings.manage` pour le club cible peuvent gérer
les habilitations. L'accès super-admin inter-clubs reste hors périmètre de ce lot.

Un compte local est recherchable par nom ou adresse. Pour un compte extérieur,
l'administrateur doit connaître son adresse de connexion confirmée : la recherche
par adresse exacte ne fournit aucun annuaire global. L'habilitation s'applique
uniquement au club et, lorsqu'elle est temporaire, à la manifestation sélectionnée.
La validité inclut le dernier jour au fuseau Europe/Paris. Le retrait conserve
une trace minimale et retire l'accès ; un compte avec une autre habilitation
active conserve naturellement l'espace personnel. Aucune actualisation périodique.

## État de la livraison

- Interface administration et entrée conditionnelle « Mes missions ».
- SQL expérimental dans `tests/sql/volunteer-access.draft.sql`, aucun changement de
  base de production. Les requêtes serveur contrôlent l'acteur et le club cible.
- Les tests CI SQL utilisent une PostgreSQL jetable, avec deux clubs et des acteurs
  différents. Vérifier la feuille de route et le contrat du schéma réel avant de
  convertir le SQL en migration officielle avec le CLI Supabase ; installation
  et revue de sécurité avant activation du frontend. Ne pas fusionner au stade draft.
- Planning manuel par événement : créneaux, poste libre, effectif, affectation et
  annulation. Couverture et missions personnelles. Les attributions utilisent le
  compte, la version de son habilitation et le poste : une modification ou
  révocation invalide les anciennes affectations sans les ressusciter. Capacité
  et chevauchements entre missions sont vérifiés en base. Les conflits avec les
  parties/arbitrages existants ne sont pas encore vérifiés et aucun arbitrage
  officiel n’est créé par un poste bénévole nommé « Arbitrage ».

## Lots suivants

1. Disponibilités des bénévoles, conflit de créneaux, détection des parties et
   arbitrages existants ; aucune duplication des affectations d'arbitre existantes.
2. Proposition automatique, échanges de missions, rappel des missions et
   publication ciblée ; export et impression. Intégrer le mode super-admin avec
   périmètre explicite et bail valide, sans assouplir les protections historiques.

## Planning d'un tournoi : composition mixte

Pour un tournoi, la saisie manuelle des horaires est interdite, y compris via
l'ancien RPC. Les événements indépendants gardent leur fonctionnement initial.
La source est le calendrier publié (liaison match → événement → occupation du
terrain), pour poules et finales. Les créneaux contigus ou chevauchants d'une
même journée locale sont regroupés en permanences ; les trous sont conservés.
Le nombre d'équipes est libre et indépendant du nombre de permanences. Une équipe
est multi-postes. L'administrateur définit les besoins par équipe et peut créer
une partie des équipes manuellement. La génération complète seulement le nombre
restant et ne modifie jamais les équipes manuelles, même incomplètes ; une équipe
automatique peut être verrouillée et retravaillée manuellement. Une personne
n'occupe qu'un poste dans la même équipe, mais peut appartenir à plusieurs équipes
(pour permettre les rotations avec un petit effectif). Le moteur maximise le
nombre de postes couverts dans chaque nouvelle équipe et répartit les charges
selon les habilitations ; les besoins restant à couvrir sont visibles.

Le brouillon est enregistré avec contrôle de révision et habilitations
revalidées côté serveur. Les équipes et leur rotation prévisionnelle ne créent
aucune mission personnelle à ce stade. La validation des disponibilités,
la gestion des conflits sportifs et inter-équipes, l'affectation officielle des
arbitres et la publication des missions sont nécessaires avant toute activation.
Une rotation simple est affichée sur les permanences à venir, recalculée depuis
le calendrier courant ; elle ne constitue pas un planning validé.
