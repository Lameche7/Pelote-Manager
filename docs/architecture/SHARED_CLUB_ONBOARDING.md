# Intégration mutualisée d'une candidature Network — recette

## Décision

Lourdes, Morlaàs et les nouveaux clubs partagent le projet métier et le
déploiement applicatif. Le registre commercial reste indépendant. Une formule
commerciale n'est pas une autorisation : le super-administrateur choisit
explicitement le profil complet des douze modules connus, indépendamment du prix.
Aucun abonnement, paiement, service payant ou projet fournisseur n'est créé.

Les deux projets ont été inspectés en lecture seule. La fiche de Tarbes dispose
d'une demande approuvée et d'un ancien job jamais traité. Aucun club métier
Tarbes n'existe encore. Le contact correspond à un compte confirmé sans
rattachement d'administration à un autre club. Il n'est pas nécessaire de
créer un autre compte pour ce cas.

## Parcours

1. Inspecter une fiche centrale issue d'une candidature. Le formulaire de
   sélection commence sans module activé. Les préréglages sont facultatifs.
2. Confirmer les modules et le rattachement au contact confirmé.
3. Le serveur vérifie la session plateforme et le super-admin actif. Le SQL
   central réserve le profil et convertit exclusivement un ancien job vierge
   (ou crée un job partagé directement), sans commande d'infrastructure.
4. Le SQL métier vérifie la candidature approuvée et son identifiant central,
   crée le club, son profil de modules et ses rôles dans une transaction,
   sans copier les données d'un club existant.
5. Le premier administrateur est rattaché uniquement à ce nouveau club si un
   compte Auth confirmé et son profil correspondent à la candidature et
   qu'aucune autre administration n'existe pour ce compte. Sinon, le club
   reste en attente du premier administrateur. La reprise conserve les
   modules choisis ; un retry ne réactive jamais un droit révoqué.
6. Finaliser le lien central par UUID métier. La fiche passe en essai lorsque
   le premier administrateur a été rattaché. Aucun paiement n'est déclenché.

Un échec entre les deux bases n'est pas une transaction distribuée : la
configuration préalable est durable et le même appel est rejouable. Le
worker dédié ne doit plus pouvoir traiter un job associé à un onboarding
partagé. Le statut commercial de suspension n'est pas utilisé comme une
révocation métier : il reste bloqué pour ce nouveau parcours jusqu'à la
livraison d'une suspension réellement appliquée côté métier.

## Limites / conditions avant passage en production

- Les scripts dans `supabase/onboarding/` sont délibérément des brouillons
  hors du répertoire des migrations automatiques. Générer les migrations
  officielles avec Supabase CLI dans un environnement isolé après recette.
  Ne pas les appliquer à la mauvaise base.
- Vérifier les tests GitHub et la compatibilité avec les schémas **réels**,
  notamment les triggers, le catalogue public, les paramètres par défaut
  (saisons, installations, etc.) ainsi que les opérations de reprise et
  concurrence. Les fixtures SQL ne reproduisent pas tout le produit.
- Les modules existants couvrent la navigation et des restrictions métier
  déjà livrées ; ne pas assimiler le profil de modules à une garantie
  d'isolation de chaque fonctionnalité. Auditer les routes/RPC publiques et
  métier de chacun des modules, notamment les modules hors catalogue
  (bénévoles), avant d'ouvrir la capacité réelle. L'administrateur local utilise
  le rôle canonique du club, sans rôle global.
- Le contact sans compte confirmé nécessite un parcours d'invitation
  sécurisé ; cette PR n'envoie aucun mail. Pour Tarbes, le compte existant
  permet un rattachement sans invitation Auth. La notification bienvenue
  et la relance d'invitation restent à construire.
- Déployer la fonction `platform-shared-onboarding` uniquement sur le projet
  plateforme, vérifier le JWT, les secrets serveur existants et laisser
  `PLATFORM_SHARED_ONBOARDING_ENABLED` désactivé jusqu'à la validation.
- Aucun changement en production pendant la recette : pas de création
  d'environnement Tarbes, pas de mail, pas de rôle, pas de ressource payante.

## Premier verrou des permissions métier

Le brouillon `03_business_shared_permission_gate.draft.sql` intersecte les
droits attribués au compte avec le profil de modules courant, exclusivement
pour les nouveaux clubs mutualisés. Les deux fonctions de vérification des
permissions et la liste des droits utilisateur utilisent cette règle. Un profil
manquant refuse les droits, et un rôle d'un autre club n'est jamais accepté.
Les droits existants de Lourdes et Morlaàs ne sont pas filtrés par ce nouveau
mécanisme. Les contrôles SQL sont rejoués dans la base jetable GitHub.

**Limites de ce premier verrou :** les droits de réservation couvrent aussi
les horaires/fermetures indispensables aux compétitions ; le droit championnat
sert également à l'arbitrage. Ils restent donc ouverts lorsque l'un des modules
consommateurs est actif. Les RPC spécifiques doivent contrôler le module exact.
Les opérations de paiement autorisées par d'autres droits (settings ou tournois),
les accès joueurs/publics, les sous-modules (inscriptions, planning, arbitrage),
les licences, les médias et les bénévoles nécessitent encore un contrôle dédié.
Le module bénévoles partage actuellement settings.manage ; ne pas désactiver
cette permission générique pour supprimer les bénévoles. Prévoir un interrupteur
distinct et vérifier les RPC d'administration, missions, disponibilités et échanges.
Ne pas activer l'onboarding réel tant que ces points ne sont pas validés.

## Module bénévoles à la carte

Le douzième choix `volunteers` est obligatoire pour les nouvelles candidatures. Les profils historiques à onze clés continuent de fonctionner (bénévoles historiquement disponibles), sans mise à jour des données. Le SQL `04_business_shared_volunteer_gate.draft.sql` ajoute des gardes aux opérations administratives et aux accès personnels (missions, campagnes et échanges) en conservant les vérifications d’identité et d’appartenance existantes. La CI bénévoles teste le refus et la réactivation avec les vrais RPC dans une base jetable. Reste à vérifier le worker de notifications, les rappels et les interactions avec les arbitrages déjà publiés avant mise en production.

### Notifications des bénévoles

Le worker utilise déjà les gardes des bénévoles pour écarter les avis en attente et archiver les avis devenus inactifs. Le contrôle `volunteer_push_delivery_allowed` (service_role uniquement) protège aussi les push déjà préparés, avec revalidation du destinataire et du module juste avant chaque envoi. Déployer le SQL avant la nouvelle version du service push. La recette vérifie les avis publiés avant désactivation, la file d'attente et la conservation des missions. Une notification déjà transmise au fournisseur ne peut pas être rappelée ; un changement concurrent après la dernière vérification reste possible. Les messages ordinaires ne passent pas par cette garde. Les arbitrages officiels et le cloisonnement des autres modules restent à vérifier séparément.

## Sous-modules des tournois

Le SQL `05_business_shared_tournament_gate.draft.sql` exige le module parent Tournois et le sous-module exact pour les cinq versions de l'inscription en ligne, la configuration du code d'accès et douze RPC principaux de planning (poules/finales, lecture, écriture, publication, dépublication). Il conserve les corps et ACL existants, refuse une signature ou un point d'insertion incompatible, et ne modifie aucune donnée historique. Les deux prédicats centraux sont testés avec des données synthétiques ; les 18 signatures sont testées avec des doubles de contrat, pas les moteurs métier complets. La recette intégrée avec les véritables RPC reste nécessaire. Les équipes administrées manuellement, la consultation historique, les reports, les accès directs aux tables, les paiements et les accès publics ne sont pas déclarés intégralement protégés par ce seul verrou. Laisser l'activation réelle bloquée.

## Arbitrage indépendant

Le candidat `06_business_shared_refereeing_gate.draft.sql` distingue les autorisations par origine de la partie : Tournois + Arbitrage des tournois, ou Championnats. Il protège les affectations administratives, propositions et retraits personnels, saisie de résultats et contexte de score, listes dédiées et intégration du module bénévoles. Il ne modifie pas les affectations existantes ni les créneaux, et conserve le droit de désactiver l'option d'arbitrage dans un tournoi. Les clubs historiques gardent leurs droits. La recette utilise quatre corps réels de mutation avec un schéma réduit et des doubles de contrat pour les autres fonctions ; une recette complète des accès publics, des vues, des notifications d'arbitrage et des moteurs de scores/bénévoles est encore requise. Ne pas déployer sur cette seule base.

## Réservations classiques et championnats

Le candidat `07_business_shared_reservation_gate.draft.sql` ajoute quatre refus anticipés aux entrées de réservation classique (joueur/admin, paiement, aperçu), et un contrôle différé sur la ligne de réservation finale. Les deux parcours championnat au tarif normal créent d'abord une réservation ordinaire avant de la rattacher à la partie dans la même transaction : le contrôle final autorise ce flux si Championnats est actif, même sans Réservations. Les créations, changements de créneau et conversions sont filtrés selon leur catégorie ; les annulations et la régularisation des paiements existants restent possibles. Le calendrier des tournois et les clubs historiques ne sont pas filtrés par ce déclencheur. Les transferts interclubs impliquant un club nouvellement intégré sont refusés. Les tests isolés portent sur le vrai déclencheur, une table réduite et quatre doubles de contrat. Il reste à vérifier les moteurs complets, les RPC de consultation/labels, les notifications, les transactions concurrentes et les flux de paiement de bout en bout ; pas de déploiement sur cette seule recette. L'activation/désactivation simultanée d'un module et d'une réservation nécessite une recette de concurrence dédiée.

## Paiements et licences — garde transitoire

L'Edge Function actuelle `create-helloasso-checkout` utilise une seule organisation via ses variables serveur. Le brouillon `08_business_shared_payment_licence_gate.draft.sql` refuse donc les nouveaux clubs mutualisés dans ce circuit, même lorsque Paiements et Licences sont sélectionnés. Il bloque les entrées de création de paiement HelloAsso, les nouvelles ouvertures de campagne (y compris le mode simulation), et la simulation d'un paiement de licence ; il ne touche pas aux campagnes historiques. La création de dossier exige le module Licences. Stripe conserve la connexion vérifiée propre au club et les contrôles d'identité existants, avec garde Tournois + Paiements lors de la connexion, de son achèvement, de l'activation et du checkout. Les deux RPC Stripe invoker restent réservés au rôle serveur. Aucune clé n'est lue ni copiée. Les webhooks et la comptabilisation des remboursements ne sont pas modifiés ; le droit de lancer un remboursement côté administrateur local après désactivation de Paiements doit encore être testé (le droit générique est filtré par 03). Les licences payantes et réservations payantes des nouveaux clubs restent bloquées tant que la PR partenaire HelloAsso n'est pas intégrée et testée. Les tests utilisent des doubles pour les points d'insertion et les vrais prédicats ; aucune transaction réelle, pas de test de bout en bout fournisseur. La compatibilité des clubs historiques ne constitue pas un audit de leur ancien routage global. Ne pas déployer sur cette seule base.

## Mode TV et Live — contrôles des accès RPC

Le brouillon `09_business_shared_tv_live_gate.draft.sql` filtre neuf RPC TV (administration, rotation de jeton, écran public, médias, durée et décorations), et cinq RPC Live. La désactivation TV conserve les jetons et les réglages, mais les lectures publiques protégées renvoient un statut désactivé ou des résultats vides. Les nouveaux clubs mutualisés ne sont pas autorisés à utiliser la chaîne YouTube partagée, même si Live est sélectionné : ce module nécessite une politique de diffusion multiclub explicite. Les RPC historiques et les données de Lourdes/Morlaàs sont conservés. Les tests exécutent les prédicats et deux RPC TV représentatifs sur un schéma réduit, ainsi que des doubles de contrat pour les autres points d'insertion. Reste à auditer le stockage et les accès directs aux médias TV, le catalogue vidéo public, les opérations des services vidéo qui n'utilisent pas ces RPC, la fin des flux déjà en cours, les réglages initiaux TV des nouveaux clubs et la recette intégrée. Ne pas considérer la vidéo multiclub comme opérationnelle. Aucun changement de production.

## Première connexion et paramètres initiaux — recette intermédiaire

Le schéma hébergé a été inspecté en lecture seule : les triggers de création initialisent les réservations et les réservations de championnat ; les réglages TV et politiques de paiement doivent aussi exister. Le parcours crée quatre lignes de configuration idempotentes, sans activer le paiement en ligne ni les écrans TV. Aucune installation, saison, campagne ni connexion fournisseur n'est copiée. Les saisons actives de Lourdes et Morlaàs ont des calendriers différents ; leur choix reste propre au nouveau club. La fixture de première connexion crée un club et un compte fictifs avec le rôle serveur, puis utilise les vrais corps des RPC `admin_current_club_id` et `admin_get_club_modules` sous le rôle authentifié. Elle vérifie les permissions activées, les refus interclubs et les paramètres initiaux.

### Bloquant d'isolation détecté sur le catalogue hébergé

Six politiques RLS historiques et plusieurs RPC utilisent encore `is_profile_admin()` sans vérifier le club de la ligne. Le candidat 10 refuse ce rôle global aux nouveaux administrateurs locaux (et à tout compte mixte portant une adhésion partagée), sans leur enlever les permissions scoped. Il ne rend pas les anciens RPC utilisables par ces administrateurs, et **ne corrige pas encore l'accès des administrateurs historiques aux données des futurs clubs**. Les RPC non scopés doivent être remplacés par des versions explicitement rattachées au club ; les politiques RLS historiques doivent être isolées dans les deux sens et testées sur le schéma complet. Le test RLS est représentatif, pas une recette exhaustive. Le paramétrage saison/installations, l'édition des modules après création, la reprise entre les deux bases, l'accès navigateur et les fournisseurs doivent encore être validés en recette intégrée. L'activation réelle reste bloquée.

## Cloisonnement des six anciennes politiques et des RPC de réservation

Le candidat 11 remplace les six politiques RLS globales identifiées sur le catalogue hébergé par des prédicats à l'échelle du club propriétaire (ressource, réservation ou demande de licence). Les droits de propriétaire individuel et les lectures publiques du calendrier restent inchangés. Les administrateurs historiques perdent intentionnellement l'accès administratif aux lignes des autres clubs ; ils gardent celui de leur propre club. Les paiements orphelins et les anciens journaux sans parent sont refusés. Cinq RPC historiques de listes, statistiques, créneaux et modification de statut sont scopés séparément car ils contournent RLS. Le test exécute leurs corps réels dans un schéma réduit et teste les deux sens sous authenticated. Les échanges de créneaux, notifications, diagnostics globaux, expiration des réservations et triggers de profil restent à auditer et à adapter ; la politique de lecture publique des occupations et les accès médias doivent également être examinés. L'activation réelle reste bloquée.

## Échanges et fermetures de créneaux

Le candidat 12 supprime le contrôle administrateur global de sept RPC de gestion du calendrier, en conservant les autorisations du club actif et les contraintes existantes. L'échange classique exige deux terrains du club actif et le module Réservations ; l'échange mixte exige aussi les modules et droits correspondants à chaque occupation. La publication des avis vérifie les deux occupations de l'audit et laisse les avis en attente si Communication est désactivée. Les fermetures restent disponibles pour le planning. La recette utilise les corps réels des échanges classiques et des trois RPC de fermeture dans un schéma réduit, ainsi que des doubles pour les chemins complexes. Les échanges mixtes et l'envoi réel doivent encore être exercés sur le schéma complet ; l'expiration globale, les diagnostics, les triggers de profil et les accès médias restent à traiter. Aucun déploiement.

## Entretien des réservations et diagnostics push

Le candidat 13 ferme l'accès anonyme à l'expiration des réservations. Le bouton administrateur reste limité au club actif ; le rôle serveur de confiance peut nettoyer tous les clubs, y compris après désactivation d'un module. Aucun job pg_cron appelant cette fonction n'a été trouvé dans le catalogue hébergé. Les diagnostics push sont maintenant calculés par club à partir des destinataires de communications, ce qui change volontairement le sens des compteurs : ils ne représentent plus l'ensemble de la plateforme ni tous les abonnés n'ayant jamais reçu de communication du club. La recette couvre les deux administrateurs, l'accès anonyme et le rôle serveur. Correction également du conflit de nom PL/pgSQL (alias a) révélé par la recette 12. Les triggers de profil, l'accès aux médias et les scénarios complets interclubs restent à valider. Aucun déploiement.

## Protection des profils partagés

Le candidat 14 supprime le contournement historique des triggers de profil par le rôle administrateur global. Les liens membre/joueur sont aussi contrôlés à la création du profil (les deux triggers d'origine ne contrôlaient que UPDATE). Les RPC existants `link_profile_to_member`, `admin_link_unlicensed_profile`, `admin_review_licence_request` et la synchronisation du joueur utilisent déjà des flags transactionnels après vérification ; ces parcours restent autorisés par les triggers. Aucun RPC métier modifiant directement les champs globaux `membership_validated_at/by` n'a été identifié dans le catalogue. Le serveur de confiance conserve son accès et les champs ordinaires restent éditables par leur propriétaire. La recette vérifie les créations, modifications, deux catégories d'administrateurs et la compatibilité des flags, pas le rapprochement complet des licences. Les politiques du stockage licence-document sont déjà fondées sur la demande et le club, avec bucket privé ; les buckets club-media et club-tv-media sont publics. Le module TV ne rend donc pas les URL d'images existantes privées. Les droits d'administration des médias doivent être traités séparément. Aucun déploiement.

## Administration des médias et documents

Le candidat 15 ajoute la garde TV aux trois politiques de métadonnées et aux trois politiques Storage du bucket club-tv-media, sans élargir les droits d'origine. Le bucket public reste public par choix de compatibilité : les affiches et publicités sont des contenus publics, les liens anciens ne sont pas révoqués par RLS. Les deux services front actuels utilisent getPublicUrl. Une future diffusion de médias confidentiels nécessite un bucket privé et un mécanisme d'URL à durée limitée, pas un changement silencieux de visibilité. Le bucket licence-documents reste privé ; la politique UPDATE joueur vérifie désormais également la demande destination et son statut, pour empêcher un déplacement vers un dossier tiers, absent ou clos. La recette vérifie les politiques RLS sur tables réduites, les deux clubs, la désactivation/réactivation TV et le remplacement de documents ; elle ne teste pas le CDN, les appels HTTP Storage ou les vrais documents. La CI précédente a échoué sur le relais FFmpeg (code 69), alors que SQL onboarding et bénévoles ont réussi ; ne pas assimiler cela à une validation globale.

## Lots de livraison — revue uniquement

Le générateur `tests/sharedOnboardingRelease.mjs` produit deux candidats atomiques par base, avec ordre explicite des 15 brouillons, prérequis partiels et SHA256 des fichiers. Les workflows isolés publient le dossier après réussite. Il ne crée ni migration appliquée, ni historique, ni ressource payante ; il n'exécute pas le lot consolidé contre le vrai schéma hébergé. Les prérequis interdisent notamment l'écrasement d'une empreinte de permissions inattendue et une réinstallation après création de la table de mapping. Les anciens scripts d'installation des bénévoles conservent leur garde stricte : après migration multiclub, ne pas les rejouer, sous peine de réinstaller des fonctions obsolètes. Les scripts pause/reprise actuels ne réinstallent pas la garde de permissions ; leur compatibilité future doit être rejouée avec le nouveau schéma. La recette bénévoles existante installe désormais 03 puis 04 ensemble sur le module déjà installé. Avant mise en production : recette complète du schéma, empreintes des autres fonctions sensibles, réconciliation des historiques métier/plateforme, gestion de la révocation d'administrateur et cycle de vie, approbation explicite. Laisser le drapeau d'activation désactivé.

## Reprise après interruption et révocation du premier administrateur

La lecture service-only `business_get_shared_onboarding_readiness` vérifie le mapping exact, l'adhésion courante, le rôle administrateur du club, la permission settings.manage, la confirmation Auth, la présence du profil de modules et l'absence de rattachement administratif à un autre club. La reprise ne renvoie plus true sur la seule présence historique de first_admin_id. Elle ne réattribue jamais un rôle supprimé. L'inspection de l'espace super-admin confronte maintenant l'état commercial au rattachement métier réel ; un club déjà marqué ready mais dont le premier administrateur n'est plus valide affiche une alerte de revue manuelle. Le statut commercial historique n'est pas réécrit automatiquement. Une reprise avant la finalisation conserve first_admin_pending si le droit a été révoqué. La création sérialise aussi les candidatures de même nom normalisé. Ces vérifications restent ponctuelles : pas de verrou distribué entre les bases, pas de révocation des sessions existantes et pas de cycle de suspension complet. Les nouveaux tests couvrent les appels SQL et la révocation ; le scénario HTTP complet avec interruption et le cycle de vie restent à tester.

## Suspension métier réversible — première brique, non exposée

Les brouillons 01/03/04/08 introduisent un état métier access_paused et une révision séparés de la configuration commerciale des 12 modules. Les RPC service-only lisent et modifient cet état uniquement pour le mapping exact plateforme/métier ; la mutation compare la révision sous verrou et accepte uniquement une reprise idempotente de la dernière transition. Une réactivation exige la validité courante du premier administrateur. Les prédicats génériques de permissions et de modules, y compris bénévoles, refusent les accès d'un club partagé en pause, sans supprimer les adhésions, les données ni les réglages. Les tests exercent les RPC sous service_role, les droits sous authenticated, l'absence de régression du club historique et le rejet des requêtes obsolètes. Ce n'est pas encore une suspension commerciale complète : des lectures publiques et anciens accès directs peuvent subsister, les services externes et opérations déjà en cours ne sont pas interrompus, et les remboursements/obligations existantes nécessitent une politique explicite. Le verrou plateforme qui interdit la suspension commerciale directe est conservé. Ne pas appeler ces RPC en production avant la coordination versionnée des deux bases, l'audit des points d'entrée et la recette complète. Aucun déploiement.

## Journal central des transitions d'accès — non activé

Le brouillon 02 enregistre l'intention d'accès et sa révision avant toute modification métier. Un appel de reprise doit conserver la même intention ; une transition opposée ou une confirmation obsolète est refusée. Le coordinateur serveur devra lire le résultat métier, puis confirmer uniquement le mapping, l'état et la révision attendus. La confirmation est idempotente et auditée. Les tests simulent les interruptions et les confirmations incorrectes dans la base plateforme ; ils ne constituent pas encore un test réseau distribué. Les deux RPC sont service-only et exigent un super-admin actif. Le statut commercial et les boutons restent volontairement verrouillés : le journal ne suffit pas à garantir l'arrêt complet des accès, des traitements externes et des nouveaux encaissements. Il reste à intégrer le coordinateur, à contrôler les écritures non couvertes et les obligations existantes, puis à effectuer la recette de bout en bout. Aucun déploiement.

## Coordinateur d'accès et observation de l'état réel

Le module serveur `accessTransition.ts` enregistre l'intention centrale, lit l'état métier, applique la révision attendue si nécessaire, relit l'état validé et confirme le journal central. Une réponse perdue après confirmation centrale est récupérable uniquement pour la dernière transition correspondante ; une révision plus ancienne est refusée. La recette GitHub exécute les vrais RPC dans les deux bases PostgreSQL isolées, avec pertes de réponses simulées après les transactions, contrôle des audits et conservation des modules. L'inspection super-admin compare en lecture seule le journal au métier et distingue les transitions en attente et les divergences. Le coordinateur n'est volontairement pas exposé en mutation HTTP : aucun bouton commercial n'est activé, et aucun statut commercial n'est changé. Restent l'audit des accès non couverts, la gestion des obligations de paiement et la recette HTTP sur schéma complet avant autorisation de la suspension commerciale. Aucun déploiement.

## Paiements existants et suspension

Le candidat 08 ajoute une exception strictement limitée aux deux RPC de remboursement de tournoi (Stripe et manuel) : un droit payments.manage réellement attribué au club demeure utilisable pour rembourser un paiement ou reçu existant, même lorsque le module est désactivé ou que le club est en pause. Les contrôles d'appartenance, plafonds, statut du paiement d'origine, idempotence et bail super-admin restent inchangés. Cette exception ne rend pas les autres fonctions de paiement accessibles, et disparaît si le droit est retiré. Le nouvel encaissement manuel exige également les modules Tournois et Paiements, même avec un bail plateforme. L'activation des réservations payantes via HelloAsso historique est refusée pour les nouveaux clubs, y compris le mode test. Le test utilise les corps réels des RPC sur tables réduites, sans appel fournisseur. Les parcours UI de remboursement en pause, les écritures de régularisation des encaissements reçus hors plateforme, les sessions Stripe déjà ouvertes et leurs webhooks doivent encore être revus ; aucun remboursement effectif n'est déclenché. La CI de la recette précédente a réussi les quatre interruptions des deux bases mais a échoué sur le formatage de quatre fichiers ; ce commit reprend le diff Prettier exact du job. Aucun déploiement.

## Sessions Stripe en cours — blocage conservatoire de la pause

Le candidat 01 refuse une pause si un paiement ou diagnostic Stripe du club est en statut creating, open ou processing (live ou test). Il ne clôture pas de session, n'expire pas de paiement selon une horloge locale et ne modifie aucun encaissement. Le candidat 08 prend un verrou partagé sur le mapping lors de la préparation du checkout (y compris la réutilisation d'une tentative) et lors des insertions de tentatives de paiement/diagnostic. Le verrou exclusif de la transition métier sérialise ces opérations sous READ COMMITTED. Les règlements et webhooks existants restent traitables ; les remboursements restent autorisés par leur garde spécifique. La recette vérifie chaque statut bloquant, l'absence de changement après refus, la reprise après régularisation, le refus des insertions en pause et l'indépendance du club historique. Elle simule les statuts fournisseur, ne contacte pas Stripe et ne constitue pas encore un test concurrent multi-session. Il faudra prévoir une régularisation explicite des sessions et de l'intention centrale en attente, pour qu'un refus de pause n'empêche pas indéfiniment les autres décisions. Aucun déploiement.

## Actions des joueurs en cas de pause

Le candidat 05 couvre six entrées supplémentaires vérifiées sur les signatures et ancres du catalogue hébergé : saisie du résultat par un joueur (module Tournois), création et décision d'une demande de report, recherche des options de report, et deux versions de modification des disponibilités de finales (Tournois + Planning). Les contrôles existants d'identité, appartenance et validation sportive sont conservés. Le blocage ne supprime pas les résultats, ne modifie pas les calendriers et ne change pas les fonctions d'annulation des demandes de report. La recette utilise des doubles PL/pgSQL exécutables aux ancres exactes dans le schéma isolé, et non le moteur sportif complet. L'audit des autres endpoints historiques, du catalogue public, des statuts affichés et des écritures via bail plateforme reste à compléter. Aucun déploiement.

## Cohérence des inscriptions et paiements affichés

Les deux catalogues publics renvoient can_register calculé par le prédicat SQL existant, sans réécrire le statut sportif ni supprimer le tournoi. Le catalogue d'accueil hérite de cette propriété. Les écrans accueil, réseau et liste générale tiennent compte du refus explicite du serveur ; une réponse d'une ancienne version sans propriété conserve le comportement antérieur. Le détail public utilisait déjà ce prédicat. Le candidat 08 masque les nouveaux modes de paiement Stripe et manuels lorsque les modules Tournois/Paiements sont désactivés ou le club en pause, sans effacer les sommes reçues ni les remboursements. Les recettes SQL exercent les ancres sur des réponses réduites et les véritables prédicats ; elles ne reproduisent pas tout le moteur de catalogage ni les vrais historiques financiers. Un test frontend vérifie que le refus serveur prime sur les dates. Le verrou de suspension commerciale est conservé. Aucun déploiement.

## Commande de pause métier avec double verrou serveur

L'action HTTP setAccess réutilise le contrôle de session et super-admin, et exige les deux drapeaux PLATFORM_SHARED_ONBOARDING_ENABLED et PLATFORM_SHARED_ACCESS_ENABLED (non configurés en production). La commande est calculée côté serveur à partir de la révision centrale confirmée, de l'intention éventuelle en attente, de l'état métier lu et du nombre de sessions Stripe non régularisées. Le navigateur doit confirmer explicitement le sens et la révision proposés ; aucun identifiant métier ni acteur fourni par le navigateur n'est accepté. Une divergence bloque les mutations ; une intention déjà appliquée est reprise dans le même sens. Un précontrôle en lecture seule compte les sessions bloquantes, avec une seconde vérification sous verrou lors de la mutation. Le panneau affiche le nombre et permet l'actualisation ou la reprise après régularisation, sans communiquer de données bancaires. Le statut commercial et la facturation restent inchangés ; les anciens boutons commerciaux restent verrouillés. La recette vérifie les contrôles SQL et la dérivation de commande au sein du test réel des deux bases, mais pas encore les appels HTTP Edge Functions ni l'ensemble des droits résiduels. Une session créée entre le précontrôle et la mutation peut encore imposer une reprise ultérieure : aucune annulation automatique de l'intention centrale n'est prévue. Aucun déploiement.

## Recette de création inter-bases et profil explicite

Le candidat 01 protège les profils de modules des clubs mutualisés contre la suppression, le déplacement et la perte du douzième choix (volunteers) après création. La contrainte existante conserve le contrôle des onze autres clés et de leurs types ; les profils historiques à onze clés restent valides. Une identité Auth ambiguë ne doit pas recevoir un rattachement choisi arbitrairement : la création reste en attente si le rapprochement normalisé ne trouve pas exactement un compte confirmé. La nouvelle recette inter-bases crée une candidature synthétique distincte, rejoue préparation/création/confirmation, attend la confirmation du contact, puis vérifie la première lecture des modules sous le rôle authenticated. Les tests ne contactent ni le vrai club, ni Auth HTTP, ni Vercel. Les quatre défauts de formatage de la CI précédente sont corrigés d'après le diff du job. Les lots restent review-only, sans application en production, sans paiement et sans activation de la pause commerciale.

## Contrôle du catalogue hébergé avant livraison (22 décembre 2026)

Lecture seule de la base métier : 96 ancres de modification attendues, 102 fonctions existantes et 13 politiques identifiées par empreintes. Aucun écart lors du contrôle de la capture. Le fichier `supabase/onboarding/hosted-business-preflight.sql` est intégré au prérequis métier du lot généré. Une fonction ou politique modifiée, manquante ou dont les droits ont changé bloque l'installation ; la capture est spécifique à cette base (certains identifiants PostgreSQL ne sont pas portables). Ces empreintes ne certifient pas la compatibilité fonctionnelle de tous les corps SQL ou du schéma complet ; elles figent l'état examiné. Ne pas les régénérer automatiquement en cas de divergence. Le test de profil absent est adapté : il vérifie d'abord le refus de suppression, puis simule une corruption en désactivant temporairement le trigger dans la base jetable sous le propriétaire du schéma. Aucune désactivation de trigger ou écriture en production. La recette complète et la vérification des historiques restent requises.

## Inventaire de livraison du 22 décembre 2026

La nouvelle recette inter-bases est passée (run 50924308578) : création d'une demande distincte, confirmation du contact et première connexion avec les choix exacts. La CI générale n'avait plus qu'un défaut Prettier, corrigé ici d'après le diff du job. Les historiques réels ont été lus sans modification : 370 versions métier et 2 versions plateforme, la version métier 20261112180000 reste non enregistrée. La capture des numéros (sans données applicatives) est comparée aux noms des fichiers dans le checkout CI et l'inventaire JSON est joint à l'artefact de revue. Les divergences de noms ne prouvent ni qu'une migration est absente du schéma ni qu'elle doit être rejouée : aucune réparation automatique, aucun db push global. La recette plateforme installe maintenant le véritable lot généré, précontrôle inclus, dans la base jetable, avec les trois contraintes de statut et d'étape vérifiées sur le catalogue hébergé. Le lot métier consolidé reste à tester sur un schéma complet ; les tests actuels chargent ses brouillons individuellement. La configuration JWT explicite de la nouvelle Edge Function est prête pour un déploiement plateforme uniquement. Aucun déploiement, aucune activation commerciale et aucun frais supplémentaire.

## Recette du lot métier consolidé en base jetable

Le run 50925429943 valide le lot plateforme généré et le parcours de création. L'inventaire relève 458 noms de migrations métier dans le dépôt contre 370 versions enregistrées (431 noms non enregistrés sous le même numéro et 347 numéros enregistrés sans nom correspondant), et 8 fichiers plateforme contre 2 versions enregistrées. Cela confirme qu'un db push global n'est pas une stratégie de livraison sûre. Le nouveau test compose un schéma réduit à partir des prérequis des fixtures existantes, complète les types et tables nécessaires aux bénévoles et utilise une troisième base PostgreSQL jetable. Il vérifie d'abord que le lot réel refuse cette base (empreintes hébergées différentes), puis remplace uniquement le précontrôle dans une copie en mémoire afin d'exécuter à l'identique tous les blocs DDL du lot dans une transaction. Il vérifie la création, la première connexion et la pause/reprise. Les dépendances bénévoles de cette compilation sont des doubles, leurs tests fonctionnels restent dans la CI spécifique. Ce test n'est pas une restauration du schéma hébergé complet ni une autorisation de déploiement. Aucun changement sur les bases réelles.

## Dernière recette et procédure de livraison

Le run 50925890276 confirme la réussite du lot consolidé sur schéma réduit, du lot plateforme et des tests de création inter-bases. Les précontrôles hébergés sont toujours sans blocage, et la candidature de Tarbes est éligible sans conflit ni adhésion préexistante (lecture seule). Les deux défauts Prettier du run 50925890311 sont corrigés. La procédure de revue et les limites sont décrites dans [SHARED_CLUB_ONBOARDING_RELEASE_RUNBOOK.md](./SHARED_CLUB_ONBOARDING_RELEASE_RUNBOOK.md). Aucun choix de module réel, aucune migration, aucune activation et aucun frais supplémentaire engagés.
