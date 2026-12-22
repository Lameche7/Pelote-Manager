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

## Campagne de disponibilités avant génération

L'administrateur ouvre une campagne de 24 à 168 heures (72 par défaut),
clôturable manuellement. La date de clôture est limitée au début de la première
permanence à venir. Une réouverture préserve les réponses pour les mêmes horaires
et la même version d'habilitation. Les bénévoles désignés répondent individuellement
(et peuvent indiquer « disponible », « indisponible » ou laisser sans réponse)
dans Mes missions. Les autres comptes n'ont ni droit de lecture ni droit de saisie.
Une permanence dont les horaires changent redevient sans réponse. Les réponses
négatives ou manquantes ne sont jamais utilisées par le moteur comme positives.

La composition automatique est déclenchée après clôture ; elle conserve les
équipes manuelles et forme les nouvelles à partir d'une permanence publiée et
des réponses positives à celle-ci. Le moteur propose une rotation utilisant les
équipes complètes habilitées et dont tous les membres sont disponibles, en donnant
la priorité aux permanences les moins flexibles et en évitant les chevauchements
internes à cette proposition. Il s'agit d'une heuristique conservative, pas d'une
preuve d'optimalité globale. Les permanences non couvertes restent à traiter.
Les réponses sont privées, liées au compte, à l'intervalle exact et à la version
d'habilitation ; l'administration voit les compteurs. Aucune notification, aucun
contrôle des matches/arbitrages officiels et aucune publication de missions à ce stade.

## Conflits sportifs et publication (draft)

Les réponses positives restent enregistrées comme telles, mais sont écartées
lorsque la permanence chevauche un match de tournoi réellement publié, un
championnat lié à l'identité sportive (date seule : journée entière), un arbitrage
rattaché à un match encore présent au calendrier ou une autre mission active.
Un compte n'est pas assimilé à un joueur uniquement parce qu'il a inscrit une
équipe. Les conflits inter-clubs ne sont exposés à l'administrateur que sous forme
de catégorie, jamais de noms d'adversaires, de clubs ou de détails du match.
Les postes bénévoles « Arbitrage » restent des missions de présence, sans
écriture dans le registre des arbitres officiels.

La publication exige la clôture de la campagne, un brouillon enregistré de même
révision, une équipe complète par permanence à venir, toutes ses disponibilités
confirmées, ses habilitations actuelles et aucun conflit détecté. Le serveur
revalide le calendrier exact et verrouille les affectations par compte ; en cas
d'échec aucune ancienne mission n'est supprimée. Les publications successives
remplacent uniquement les missions futures du même tournoi. Les API manuelles
des manifestations indépendantes ne peuvent pas modifier les missions publiées
d'un tournoi. Un changement ultérieur de partie, horaire ou disponibilité signale
la mission « à vérifier » sans la déplacer implicitement. Les joueurs voient leur
équipe et uniquement leurs missions. La publication ne modifie aucun match ni
arbitrage officiel. Les notifications restent hors de ce lot ; la détection des
modifications se fait à la lecture, sans réservation atomique dans les modules
sportifs qui peuvent toujours changer après publication. Une validation sur le
schéma réel hors production et une revue de performance restent indispensables.

## Notifications et relances ciblées (draft)

- La campagne ouverte avertit les comptes bénévoles désignés qui ont des
  réponses à donner. Une modification de l'échéance conserve le même cycle ; une
  réouverture crée un nouveau cycle. Les notifications ne sont pas des annonces
  générales du club et n'utilisent pas la licence comme critère.
- Rappel automatique H-24 (pour une campagne courte, à la moitié de la durée),
  uniquement pour les réponses manquantes. La relance manuelle est limitée à une
  par campagne et par compte et n'est pas envoyée à moins de six heures d'une
  notification récente. Les campagnes clôturées et réponses complètes ne sont
  jamais relancées. Les avis de campagne obsolètes sont archivés.
- Publication/modification : comparaison du planning personnel effectif avant et
  après, et pas des identifiants générés. Une republication identique n'entraîne
  aucun nouvel avis ; les bénévoles retirés d'un planning sont avertis s'ils sont
  toujours habilités. Les avis non encore envoyés sont remplacés si le planning
  change encore. Rappel de mission H-24, une fois par intervalle exact et compte,
  sans rappeler une mission annulée ou devenue conflictuelle, ni juste après une
  publication.
- File privée idempotente et traitement toutes les cinq minutes (pg_cron à
  installer seulement après validation). La publication des missions enregistre
  les avis à traiter dans la même transaction, sans appel réseau ; chaque avis
  est revalidé avant émission, puis inséré dans les communications Pilotoki avec
  une livraison au seul compte destinataire. Une erreur d'envoi n'annule pas
  le planning et les échecs de traitement sont bornés et tracés par SQLSTATE.
  Le lien structuré renvoie vers `/mon-espace/missions` dans l'application et le
  dispatcher push. Aucun e-mail n'est envoyé par ce lot. Le webhook push et le
  cron de production ne sont pas déployés et doivent faire l'objet d'une recette.

## Échanges et remplacements après publication (draft)

Un bénévole peut proposer sa mission future à un autre compte désigné sur
le même tournoi. Les possibilités proposées sont soit un remplacement simple,
soit un échange réciproque avec une mission publiée du destinataire. Les deux
affectations entrantes doivent être compatibles avec la réponse positive à
la permanence exacte, les postes habilités et les engagements sportifs
ou bénévoles existants. Un bénévole ne voit que ses propositions et les
options compatibles avec sa propre mission, sans adresse e-mail ni calendrier
privé de tiers.

Le destinataire accepte ou refuse ; l'administrateur du club valide ensuite
ou refuse. Le demandeur peut annuler avant validation. La décision finale
verrouille le tournoi, les comptes et les habilitations, revalide les versions
d'affectation et les disponibilités, puis échange les missions dans la même
transaction. Toute proposition périmée est non applicable. Un changement
d'horaires, d'habilitation ou de publication invalide les anciennes propositions.
Une republication qui écraserait des échanges validés exige une confirmation
explicite. Les équipes du brouillon restent inchangées ; les personnes réellement
affectées font foi pour les missions publiées.

Le destinataire reçoit une notification ciblée de proposition (si elle est
encore applicable lors du traitement). Les changements validés utilisent la
file existante des notifications de planning. Les statuts sont visibles par
les deux bénévoles et l'administrateur ; le refus est consultable dans
l'application, sans notification dédiée à ce stade. Aucun match ni arbitrage
officiel n'est modifié. Exécution du SQL de test après les drafts de publication,
notifications et routes ; pas de migration ni activation en production.

## Interface avec les arbitrages officiels (draft)

Après publication des équipes, le responsable possédant à la fois
`settings.manage` et `championships.manage` peut prévisualiser puis affecter
les créneaux libres. Le poste « Arbitrage » (sans distinction de casse) sert
de vivier ; seuls les comptes déjà éligibles au véritable arbitrage du tournoi
(membre affilié ou joueur vérifié) sont retenus, avec disponibilité confirmée,
mission publiée actuelle et absence de conflit. Aucune nouvelle permission
sportive générale n'est créée. Le calendrier publié **et** le résolveur officiel
doivent désigner exactement le même créneau non ambigu, sans résultat enregistré.
Les parties simultanées exigent des arbitres distincts. L'heuristique
choisit le compte ayant le moins d'arbitrages futurs ; les trous restent visibles.

L'action ajoute uniquement les créneaux libres dans
`public.referee_slot_assignments`, sous les verrous existants de créneau et
de compte, sans déplacer une partie ni écraser un arbitre existant.
L'affectation est donc lue par les modules d'arbitrage, calendrier et score
existants. Le lien privé identifie la ligne officielle générée et sa version :
elle ne constitue pas un conflit avec sa propre permanence. Un changement
manuel d'arbitre prime toujours sur ce lien. Une republication des équipes
ou un échange concernant un arbitre lié impose de retirer préalablement les
arbitrages générés ; le bouton ne retire que les lignes futures encore
strictement identiques à leur version générée. Un changement ou une révocation
de l'habilitation bénévole retire également ces seules lignes à venir.
Les arbitrages déjà commencés et les arbitrages indépendants sont conservés.
Les nouveaux arbitrages apparaissent dans Mes missions (lien Mes arbitrages).
Pas de notification spécifique de ce pont dans ce lot.

La prévisualisation est recalculée lors de la validation. Le module officiel
existant peut modifier les équipes/horaires/arbitres après celle-ci ; le pont
ne remplace pas ses mécanismes de concurrence et ne modifie pas ses RPC.
Les tests utilisent une fixture du contrat du résolveur canonique : recette
sur une copie du véritable schéma impérative avant migration et déploiement.

## Planning général imprimable (draft)

L'administration lit un instantané du planning effectivement publié, jamais
le brouillon de rotation. Les affectations actives après échanges et
remplacements approuvés sont listées par permanence et par poste, avec effectif
réel / attendu, trous de couverture et alertes de modification du calendrier.
Une nouvelle permanence sportive non couverte apparaît séparément. Les
permanences déjà terminées peuvent être incluses : il s'agit de l'état actuel
des affectations, pas d'un registre d'archives immuable. Le document porte le
club, le tournoi, la date d'édition et la dernière publication. Aucune adresse
e-mail ni donnée de disponibilité brute n'est exportée.

Les filtres journée (Europe/Paris), poste, permanences terminées et arbitrages
officiels sont communs à l'écran et à l'impression. Les arbitrages officiels
sont une section optionnelle distincte, limitée aux administrateurs disposant
également de `championships.manage` ; aucune proposition non validée n'est
affichée. L'export est autorisé par le serveur pour le club et le tournoi
explicites, et la lecture est renouvelée à l'ouverture du document.
La fenêtre dédiée ne contient aucun script incorporé, aucune ressource externe,
et les valeurs textuelles sont échappées. La mise en page A4 paysage est
imprimable et convertible en PDF via la boîte d'impression du navigateur ;
aucun fichier PDF n'est créé ou envoyé par le serveur. Le document est un
instantané : il doit être réédité en cas de modification.

## Recette d'installation et prérequis (18/12/2026)

Le fichier `tests/sql/volunteer-planning-preflight.sql` ne lit que les
catalogues système : colonnes/types attendus, signatures, collisions, présence
de pg_cron et empreinte de la version de `list_my_notifications_v2` que le
patch préserve. Avant toute migration, il doit retourner zéro blocage.
La lecture du catalogue de production a trouvé **un blocage** : le
RPC `public.my_club_has_permission(uuid,text)` est absent. La migration
existante `20261112180000_explicit_club_permission_guard.sql` n'est pas
enregistrée dans l'historique de la base réelle. Ses tables de référence
sont présentes. Il faudra valider et appliquer ce prérequis de sécurité
séparément ; ne pas le contourner en utilisant un rôle global ou une
permission de plateforme. Aucune modification n'a été effectuée en production.

La CI utilise PostgreSQL 17 (production : 17.6), les énumérations réelles
des statuts sportifs et les contraintes/défauts de communication observés.
Le script candidat `tests/sql/volunteer-planning-install-candidate.sql`
installe tous les drafts en une transaction sur cette base jetable, après
avoir vérifié le garde de permission et la signature du corps précédent
des notifications. De nouvelles assertions couvrent les anciens liens de
notification. Les cas fonctionnels s'exécutent ensuite sur le schéma final.
Le cron et le webhook distant restent désactivés dans cette recette.

Cette projection est volontairement limitée aux contrats utilisés, et
ne constitue pas une restauration intégrale de Supabase : les données
sont fictives, les résolveurs sportifs sont simulés et les appels réseau
ne sont pas déclenchés. Il reste à faire une recette sur un vrai
environnement isolé Supabase avant toute mise en service. L'ancien projet
de test est inactif ; ne pas le réactiver ni créer une branche facturée
sans accord préalable.

### Scénario de charge fonctionnelle

La CI clone la base jetable dans `volunteer_scenario` et crée un tournoi
synthétique de 324 parties : douze soirées, trois terrains, neuf créneaux
de trente minutes par terrain et par soirée. Soixante-quinze comptes
désignés et un compte non désigné sont fictifs. Chaque permanence requiert
trois arbitres, une personne au bar, une en cuisine et une à l'accueil.

Le scénario JavaScript charge le JSON des vrais RPC avec le rôle
`authenticated`, ouvre la campagne de 72 h, saisit les réponses de chaque
compte, clôture la campagne, enregistre quatre équipes manuelles,
puis appelle exactement le moteur de génération et de rotation de
l'interface pour obtenir les huit équipes restantes. Il vérifie la
conservation des équipes manuelles, les réponses négatives/absentes,
un conflit avec une partie sportive, la publication serveur des douze
permanences, les missions personnelles, les avis et les droits interclubs.

Le pont d'arbitrage prévisualise puis affecte les 324 créneaux officiels ;
le test contrôle l'absence de double affectation simultanée, l'intégrité
du calendrier et l'instantané imprimable. Ce scénario n'appelle ni le
webhook réel ni Supabase : le résolveur reste une fixture contractuelle,
et une recette sur une véritable branche Supabase est encore requise.

### Arbitrage des grands tournois

Le premier scénario complet (324 parties) a réussi, mais la phase
arbitrage a pris plusieurs dizaines de secondes sur le runner.
Le catalogue de production confirme un `statement_timeout` de 8 s
pour `authenticated` et `authenticator`. Aucun délai global n'est changé.
Le RPC de découverte propose des lots de six heures de début publiées
au maximum (les parties simultanées restent ensemble) et le client les
traite automatiquement. Chaque lot revalide les autorisations, les
créneaux, la disponibilité, les conflits et les arbitrages existants.
La prévisualisation transmet ses précédentes propositions uniquement
comme contraintes de non-chevauchement et d'équité ; ces données ne
peuvent jamais autoriser une écriture. L'application utilise les lignes
officielles déjà enregistrées. Les lots déjà confirmés sont conservés
en cas d'interruption ; relancer l'action ne crée pas de doublon.
La recette impose explicitement le délai de 8 s par requête authentifiée
et mesure chaque lot dans le journal CI.

### Recette HTTP isolée (sans projet Supabase supplémentaire)

L'utilisateur préfère rester sur GitHub Actions sans engager de frais
Supabase supplémentaires. Le projet de test antérieur reste inactif ;
ni restauration, ni branche Supabase facturée ne sont lancées.

Après le scénario de 324 parties, la CI démarre PostgREST v14.18 sur
la base jetable, avec un rôle de connexion sans privilège propriétaire,
les rôles `authenticated` et `anon`, un délai de 8 s et des JWT
éphémères signés exclusivement pour le test. La fonction de fixture
`auth.uid()` lit les claims JSON de PostgREST comme Supabase. L'API
expose uniquement le schéma `public`, pas `volunteer_private`.

La recette envoie les mêmes arguments JSON nommés que l'interface :
droits administrateur/bénévole, accès et retrait d'un compte désigné,
lecture des missions et notifications personnelles, refus interclubs,
refus des accès directs au schéma privé et aux routes de notification,
lecture du planning, du brouillon et de l'instantané imprimable,
réouverture d'une campagne de 72 h, saisie par le bénévole, clôture,
enregistrement du brouillon et republication du planning, puis prévisualisation,
retrait et réaffectation d'un lot d'arbitrages.
Elle ne contacte aucune URL distante et ne crée aucun compte réel.

La CI ne constitue toujours pas une copie intégrale des services
hébergés de production : Auth est simulé par des JWT émis localement,
le contrat sportif reste synthétique et le webhook distant est désactivé.

### Dossier de mise en service et retour arrière (recette GitHub uniquement)

La CI construit l'artefact `volunteer-release-candidate` à partir des
douze scripts existants, sans créer de migration exécutable automatiquement
dans `supabase/migrations`. Les fichiers sont vérifiables via `SHA256SUMS`.
Le SQL d'installation, sans commandes propres à psql, est appliqué en une
transaction sur la base de recette avant les tests SQL et HTTP.

**Ne pas appliquer en production sans décision explicite.**

1. Vérifier la révision de la PR, les résultats CI et les empreintes des fichiers.
   Planifier une fenêtre de maintenance, un point de restauration conforme au
   forfait existant, et identifier le dernier déploiement Vercel sain.
2. Exécuter uniquement `00_preflight.sql` (catalogue, lecture seule) et
   examiner chaque anomalie. La lecture précédente a constaté l'absence de
   `public.my_club_has_permission(uuid,text)`. Le fichier
   `01_permission_prerequisite.sql` encapsule la migration existante
   `20261112180000_explicit_club_permission_guard.sql`, non une nouvelle
   définition à imposer : réconcilier d'abord l'historique de migrations,
   comparer les permissions en place et appliquer cette dépendance séparément
   si l'absence est confirmée. Ne jamais marquer une migration appliquée par
   simple supposition. Refaire le précontrôle après correction.
3. Après autorisation, intégrer à la PR de déploiement le fichier de
   migration nommé par la CLI Supabase (`supabase migration new`) dans
   l'artefact, identique au SQL validé de `02_install_candidate.sql`,
   vérifier le plan de migrations et déployer avant le frontend. Le candidat refuse une base sans la garde explicite
   ou dont le corps du RPC historique de notifications a changé. La file
   de rappels est installée désactivée; aucune tâche cron n'est créée.
4. Contrôler les droits de comptes de recette explicitement convenus,
   l'absence de fuite interclub, la visibilité de « Mes missions » et les
   fonctions historiques. Déployer l'interface seulement ensuite. La
   confirmation en environnement Supabase hébergé et les essais sur des
   comptes de production ne font pas partie de cette recette GitHub.
5. Pour suspendre, revenir au déploiement frontend précédent, puis appliquer
   `03_pause_preserve_data.sql` après validation du préflight local à la
   version et de l'empreinte du RPC de notification. La transaction attend le
   verrou du worker, désactive durablement celui-ci, désinscrit uniquement
   la tâche cron des bénévoles si elle existe, révoque les droits des RPC
   du module et restaure le corps exact du RPC de notification antérieur
   sans modifier ses ACL. Si ce dernier a changé depuis, le script refuse
   de l'écraser et exige une intervention revue. Les arbitrages officiels,
   équipes, disponibilités, missions, échanges, files d'attente et avis
   déjà délivrés sont conservés. Une notification déjà envoyée ne peut
   pas être annulée; le déploiement frontend précédent retire les liens
   spécifiques aux missions côté expéditeur.
6. Pour reprendre après analyse, appliquer `04_resume_without_notices.sql`
   puis restaurer le frontend compatible. Les droits explicites et le
   routage des missions sont rétablis, mais le worker reste désactivé et
   la tâche cron n'est pas recréée. La CI refait deux cycles sur la base
   synthétique remplie et compare le contenu de toutes les tables du module
   (hors l'interrupteur), les parties, l'arbitrage et les notifications.
7. Le fichier `05_enable_notices_OPTIONAL.sql` est une décision distincte :
   vérifier en amont l'extension pg_cron, le webhook et l'expéditeur de
   notifications; après accord, lancer le worker et enregistrer uniquement
   sa tâche dédiée. La CI vérifie son refus lorsque pg_cron manque mais
   ne simule pas de livraison externe ni de planification cron réelle.
   Les rappels encore en attente sont revalidés lors d'un passage du worker.

Il s'agit d'une suspension sans perte de données, pas d'une désinstallation
destructrice. En cas de retour arrière complet de la base, conserver le point
de restauration et analyser les écritures intervenues depuis celui-ci avant
de restaurer; ne pas supprimer automatiquement les tables ou les arbitrages
officiels. Aucune opération ci-dessus n'est exécutée sur la production par
la CI.

### Réconciliation ciblée et durcissement avant activation

Le 18 décembre 2026, la lecture du catalogue de la base métier a confirmé
que le précontrôle ne détecte que la garde de permission explicite manquante.
La migration `20261112180000` est également absente de l'historique :
367 versions sont enregistrées, dont 111 postérieures. L'intégration
Supabase indique toujours `MIGRATIONS_FAILED` pour la branche principale,
alors que le projet est actif. Ni le schéma ni l'historique n'ont été modifiés.
Ne pas lancer une remontée automatique de toutes les migrations manquantes,
ni marquer cette version comme appliquée avant vérification effective.

Le dossier de recette inclut désormais un wrapper transactionnel
`01_permission_prerequisite.sql` de la migration canonique existante.
Il ne peut pas écraser une définition différente ou un droit anonyme
inattendu. Le candidat d'installation contrôle non seulement l'existence
de la fonction, mais aussi l'empreinte de son corps, son type de retour,
son caractère stable, l'exécution en tant que propriétaire, son chemin de
recherche vide et ses droits d'exécution. La CI teste le refus sans
création du module lorsque la garde manque, a été falsifiée ou est
exécutable par un rôle anonyme, puis l'installation idempotente de la
définition canonique. Le wrapper n'enregistre aucune migration.

Le catalogue hébergé confirme aussi des ACL par défaut en schéma public
sur les tables et les fonctions. La recette les reproduit avant
l'installation, retire l'exécution des RPC bénévoles au rôle
`service_role` et borne son accès à la table de routage à la lecture
seulement. Ce rôle conserve ses droits historiques sur la boîte à
notifications existante. Les RPC bénévoles restent réservés aux rôles
authentifiés et aux contrôles métier internes.

Enfin, la CLI Supabase à version fixée crée le nom du fichier de migration
dans un répertoire temporaire non lié. Le contenu est exactement celui
de `02_install_candidate.sql`, vérifié octet par octet et par somme SHA-256,
puis ce fichier nommé par la CLI est réellement installé sur PostgreSQL
jetable. Il n'est PAS ajouté au répertoire de migrations du dépôt.
L'artefact contient aussi l'inventaire des versions Git pour comparer
les historiques, sans récupération de données applicatives.

Après accord explicite de mise en service : refaire le rapprochement
des historiques, appliquer uniquement la dépendance manquante selon
la procédure approuvée, confirmer sa définition avant toute régularisation
de l'historique, refaire le précontrôle, puis intégrer le fichier nommé par
la CLI dans une PR de déploiement. Aucun `link`, `db push`,
`migration repair` ni déploiement Vercel n'est lancé par cette CI.

### Compatibilité avec l'intégration mutualisée (PR #718)

Le futur candidat 03 modifie `my_club_has_permission` ; la garde historique de l'installateur reste intentionnellement stricte et doit refuser cette nouvelle empreinte. Ne pas rejouer le lot d'installation initial ni son prérequis sur un module déjà installé et migré. L'intégration utilise un lot d'évolution séparé et la recette existante teste l'enchaînement 03/04 après installation du module. La suspension/reprise globale et le cycle de vie multiclub devront être validés ensemble avant déploiement.
