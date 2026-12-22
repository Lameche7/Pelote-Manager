ADR-001 : Un seul alias TypeScript est utilisé dans tout le projet : @/, pointant vers src/. Aucun alias spécifique (@components, @services, etc.) n'est créé.
ADR-002

Titre : Un seul client Supabase dans toute l'application

Décision

Le projet possède une seule instance du client Supabase.

Cette instance est créée dans :

src/lib/supabase.ts

Aucun autre fichier ne doit appeler createClient().

Tous les services, composants et moteurs utilisent cette instance.

Pourquoi ?

une seule configuration ;
une seule source de vérité ;
maintenance simplifiée ;
facilité de test.

ADR-003 — Tant que TypeScript requiert baseUrl pour les alias paths, nous le conservons. Les avertissements de dépréciation sont gérés via ignoreDeprecations. Cette décision sera réévaluée lors d'une migration vers TypeScript 7.
ADR-004 — Les fonctionnalités sont développées dans l'ordre du parcours utilisateur

On ne développe jamais une fonctionnalité isolée.

On suit toujours le parcours naturel :

Connexion

↓

Paramètres

↓

Tournoi

↓

Équipes

↓

Disponibilités

↓

Poules

↓

Planning

↓

Résultats

↓

Réservations

↓

Mode TV

Autrement dit, on construit Pelote Manager comme un utilisateur l'utilise, et non comme une liste de composants techniques. Cela rend le développement plus cohérent et facilite les tests à chaque étape.

ADR-005 — Une seule navigation

Le logiciel possède une seule navigation principale.

Cette navigation évolue selon le rôle de l'utilisateur.

On ne développe jamais deux applications distinctes (Admin/Public).

Le shell est unique.
DR-006 — Toute l'application est initialisée depuis src/app/.
ADR-007

Toutes les routes de l'application sont déclarées dans un seul fichier : src/app/router.tsx
---

# Décisions d'architecture V2.1

Statut : Acceptées
Version : 2.1
Date : 2026-07-27

## ADR-008 — Calendar utilise Occupation

Le Calendrier manipule des Occupations génériques et non les objets métier Réservation, Match ou Entraînement.

## ADR-009 — Huit domaines officiels

La Domain Map fixe les huit domaines métier officiels.

## ADR-010 — Administration n'est pas un domaine métier

L'administration est une interface et un ensemble de cas d'usage transverses soumis aux autorisations.

## ADR-011 — Personne distincte du compte

Personne, compte utilisateur, adhésion et rôle de joueur ont des cycles de vie distincts.

## ADR-012 — Série activée explicitement

Une série utilise un booléen ou état explicite et jamais `capacity = 0` comme activation.

## ADR-013 — Publication atomique du planning

La publication crée toutes les Occupations du planning ou aucune.

## ADR-014 — Classements dérivés

Les résultats validés sont persistés ; les classements sont recalculables.

## ADR-015 — Une seule navigation applicative

Une seule application et un seul shell sont adaptés selon les droits. Cette décision confirme ADR-005.

## ADR-016 — Domaine dans `src/domain`

Le domaine pur est placé dans `src/domain`.

## ADR-017 — Routes dans les features

Les écrans routables appartiennent à leurs features ; la composition du routeur reste centralisée dans `src/app`.

## ADR-018 — Les créneaux permanents matérialisent leurs occurrences dans le Calendrier

Un créneau permanent est une règle récurrente appartenant au domaine Réservations/Calendrier. Ses occurrences futures sont matérialisées par des Occupations `private_use` afin de conserver le Calendrier comme autorité unique sur les conflits.

Une occurrence est occupée par défaut. La libération ponctuelle annule son Occupation sans la supprimer. Une reprise par le titulaire réactive cette même Occupation uniquement en l'absence de conflit. Les droits de gestion sont liés au compte PILOTOKI et non au statut de licencié.

## ADR-019 — Une convention unique signale les champs obligatoires

Tous les formulaires PILOTOKI utilisent la même convention visuelle pour distinguer les champs obligatoires : une étoile rouge associée au libellé, une mention « Champs obligatoires » dans les formulaires concernés et une mise en évidence légère des contrôles HTML `required`.

Les écrans réutilisent les composants partagés de `src/shared/components/forms/RequiredField.tsx` et les styles de `src/styles/forms.css`. Une obligation conditionnelle n'est affichée comme telle que lorsque sa condition métier est satisfaite ; la règle métier côté service ou serveur reste l'autorité finale.

## Planning opérationnel et laboratoire

Le calcul avancé, le rattrapage des parties non placées et les contrôles des échanges reposent sur le même moteur de domaine. Les poules validées sont fixes. Le calcul opérationnel conjoint conserve les identifiants réels et les contraintes de terrain et de joueur ; les plannings officiels existants restent des contraintes externes. Un candidat moins bon ne remplace pas un planning valide. Les brouillons incomplets sont conservés par compte et tournoi sur l’appareil, puis revalidés au chargement ; l’enregistrement officiel reste réservé à un planning complet et ne publie pas les parties.

## Déverrouillage d’un planning non publié

Un administrateur autorisé peut déverrouiller un planning généré : les placements sont archivés dans l’audit puis retirés, les parties repassent à programmer et le tournoi revient aux poules validées. Les poules, les équipes, les disponibilités et leurs identifiants sont conservés. Une confirmation portant sur les placements officiels exacts est obligatoire ; les plannings publiés, joués ou notifiés sont exclus. Cette action permet de reprendre les corrections des équipes sans rouvrir les inscriptions.

### 2026-12-22 – Échéance de poules par série (programmation réelle)

- `tournament_series.pool_ends_on_override` est nullable : sans exception, la date générale demeure applicable. L'organisateur peut anticiper ou prolonger une série jusqu'à la veille des finales (dans la période du tournoi). Aucun changement des dates d'inscription ni des disponibilités.
- Le workspace opérationnel propose l'union des créneaux existants admissibles, et le moteur applique la borne de chaque match. Au-delà de la date globale, seuls les créneaux ordinaires réellement générés et les disponibilités déclarées sont utilisables ; les créneaux spéciaux des finales sont exclus.
- La sauvegarde et les déplacements vérifient la borne côté serveur. Les phases finales d'une série prolongée ne peuvent commencer avant le lendemain de sa date limite ; les terrain occupés par les poules ne peuvent être attribués aux finales. Les autres règles de programmation sont conservées.
- La modification des dates est réservée à l'administrateur autorisé avant publication. Si elle rend un planning officiel invalide, déverrouiller explicitement avant de modifier. Aucun réarrangement automatique ni notification lors de la modification. Le laboratoire reste inchangé.

### 2026-12-22 – Repos de 24 h par joueur dans le moteur opérationnel

- Les créneaux de poules exigent 24 heures complètes entre la fin et le début des rencontres d'un même joueur, même inscrit dans plusieurs équipes ou tournois du club. Tous les contrôles d'identité existants demeurent ; le nom/prénom normalisé constitue également une correspondance prudente quand le contact diffère.
- Le workspace inclut les engagements déjà programmés dans les autres tournois ; le calcul, les échanges et les déplacements manuels excluent les créneaux incompatibles. Les intervalles absolus tiennent compte du changement d'heure.
- Les écritures de placement sont sérialisées au niveau du club et contrôlées dans l'état final de la transaction ; la publication refuse un planning préexistant qui ne respecterait pas la règle. Les phases finales sont concernées lorsqu'elles entrent en conflit avec une rencontre de poules.

## Tableaux principal et secondaire par série

- La page Qualifications existante, accessible depuis Publication dès la préparation du planning, configure deux nombres de qualifiés facultatifs. Les deux tableaux utilisent le classement général officiel, sans modifier la série d'inscription ni les poules.
- Le tableau secondaire possède une identité interne de série non ouverte aux inscriptions, reliée à sa série d'origine (un seul tableau secondaire). Son nom, sa couleur et sa date de fin de poules suivent le parent. Les mêmes fonctions de génération, de programmation, de publication, de résultats et de progression restent utilisées.
- La génération attend tous les résultats validés de la série et refuse les égalités non départagées aux deux seuils. Les deux tableaux sont générés dans une seule transaction. Une fois générés, les paramètres de qualification ne peuvent plus changer.
- Toutes les équipes peuvent être qualifiées (principal + secondaire = équipes de poules), ou une partie seulement. Aucun choix n'est appliqué automatiquement aux tournois existants.
