# HelloAsso partenaire — trajectoire multiclub

## Périmètre et état actuel
Stripe est connecté par club pour les tournois. HelloAsso historique utilise les variables serveur HELLOASSO_CLIENT_ID, HELLOASSO_CLIENT_SECRET, HELLOASSO_ORGANIZATION_SLUG et HELLOASSO_ENVIRONMENT dans create-helloasso-checkout (licences et réservations). Le webhook historique appelle apply_helloasso_payment_event. La préférence helloasso_enabled de club_payment_policies ne prouve ni une connexion ni l'autorisation de collecter. Aucun changement de comportement existant dans ce chantier préparatoire.

## Cible
- Une liaison partenaire par club et environnement, avec identifiant d'association vérifié côté serveur, statut de connexion, capacité d'encaissement et statut de remboursement distincts.
- Les secrets et jetons restent côté serveur, chiffrés au repos, jamais retournés par les RPC administrateur.
- Autorisation explicite payments.manage pour le club cible (super-admin via autorisation explicite dédiée).
- Ne jamais déduire le compte bénéficiaire du navigateur, d'un slug fourni par le joueur ou du club par défaut.
- Un prestataire par opération, choisi selon la politique du club et les capacités vérifiées; le prestataire et le bénéficiaire sont figés pour toute tentative existante.
- Le paiement manuel reste possible seulement si le club l'autorise. Aucun fonds ne transite par Pilotoki.

## OAuth et cycle de vie
La mire partenaire utilise authorization_code avec PKCE S256, state aléatoire à usage unique, callback HTTPS sur domaine autorisé. L'état serveur doit lier l'acteur, le club, l'environnement et l'expiration; vérifier de nouveau les permissions avant de finaliser. Ne jamais journaliser code, verifier, jetons ou secret. L'échange retourne organization_slug. Vérifier l'organisation et sa capacité de collecte avant activation. Stocker l'identité stable de l'organisation si disponible, traiter les changements de slug. Renouveler les jetons de façon régulière avec verrou de concurrence, rotation atomique et reprise après erreur; access token 30 min, refresh token 30 jours d'après la documentation. Prévoir reconnexion et désactivation sans supprimer l'historique. Paramétrage sandbox distinct de production.

## Paiement et réconciliation
Déterminer côté serveur le montant, l'équipe ou la demande, le club et le bénéficiaire. Autorisation du payeur, verrou par objet métier, absence de double paiement, conservation de l'inscription après expiration. Une tentative ouverte doit être vérifiée auprès du prestataire avant une nouvelle tentative; interdire la relance d'un règlement en cours de confirmation. Ne jamais valider à partir de la seule URL de retour. Vérifier par API le checkout et rapprocher organisation, identifiant, montant, devise et état; événements idempotents, tolérants aux doublons et à l'ordre d'arrivée. Séparer webhooks partenaires et historiques au départ; confirmer les mécanismes d'authentification disponibles. Un remboursement cible uniquement la transaction et l'association d'origine, selon les permissions obtenues; ne pas présumer que le remboursement partiel est disponible.

## Étapes et conditions de sortie
1. Préparation sans identifiants: contrat de capacités, tests unitaires, plan de migration et interface non activable.
2. Après accord partenaire: confirmer URLs sandbox, identifiants, autorisations, règles de notifications, rôle remboursement, modalités de rotation. Développer persistance privée et OAuth avec tests d'isolation entre clubs.
3. Checkout tournoi sandbox: nouvelle tentative, expiration, reprise, retour, paiement simultané, webhook en double, remboursement autorisé, mauvais bénéficiaire refusé.
4. Activer explicitement un club pilote après tests; migrer les flux historiques seulement après preuve de non-régression et validation de l'association bénéficiaire. Garder les anciennes tentatives sur leur ancien routage.
5. Contrôler les erreurs, les rapprochements, les jetons proches de l'expiration et la capacité de collecte. Prévoir arrêt des nouvelles tentatives sans bloquer la réconciliation des anciennes.

## Documentation officielle
- https://dev.helloasso.com/docs/mire-autorisation
- https://dev.helloasso.com/docs/choisir-sa-m%C3%A9thode-de-connexion-aux-associations
- https://dev.helloasso.com/docs/validation-de-vos-paiements
- https://dev.helloasso.com/docs/notifications-webhook
- https://dev.helloasso.com/docs/privil%C3%A8ges-et-r%C3%B4les

Aucune activation réelle, aucun secret, aucune migration de production dans la première étape.


## Recette partenaire — conditions de passage obligatoires

Ce protocole concerne exclusivement la sandbox et un jeu de données jetable.
Les tests CI ne remplacent ni la validation du contrat partenaire ni un appel
réel au prestataire. Aucune case ci-dessous ne doit être considérée comme
validée sur la seule base des tests synthétiques.

### 0. Prérequis contractuels et techniques
- [ ] Obtenir l'accord partenaire et les identifiants sandbox par un canal sécurisé.
- [ ] Confirmer auprès de HelloAsso les endpoints, redirect URI autorisées, PKCE,
  paramètres OAuth, scopes, identité stable de l'organisation et conditions de révocation.
- [ ] Confirmer la rotation effective des jetons, leurs durées de validité, les
  erreurs récupérables et le comportement en cas de réponse de renouvellement perdue.
- [ ] Confirmer les contrats checkout, consultation, remboursement intégral,
  statuts, montants, pagination, limites API, identification et authentification
  des notifications, politique de réémission et traitement des doublons.
- [ ] Utiliser deux associations sandbox distinctes A et B et un environnement
  applicatif et PostgreSQL isolé, sans accès aux secrets historiques ni à la base métier réelle.
- [ ] Revoir les SQL expérimentaux avant conversion en migrations dédiées ;
  vérifier les propriétaires, droits RLS et dépendances sur le schéma cible.
  Ne jamais exécuter directement les fixtures ou les scripts CI sur une base réelle.
- [ ] Utiliser des secrets serveur séparés par environnement et des comptes
  techniques distincts pour utilisateur, webhook et maintenance. Aucun jeton dans le navigateur.
- [ ] CI entièrement verte sur le SHA exact soumis à recette ; enregistrer ce SHA.

### 1. Matrice de recette réelle

| ID | Action en sandbox | Critère d'acceptation |
|---|---|---|
| O01 | Autoriser A puis B avec deux administrateurs distincts | Chaque connexion correspond exclusivement à son association et à son club |
| O02 | Annuler l'autorisation, rejouer state, modifier le club cible | Aucun rattachement ni jeton supplémentaire |
| O03 | Révoquer les droits de l'administrateur avant le callback | Finalisation refusée, aucune connexion activée |
| O04 | Expiration proche et renouvellement simultané pour A et B | Un renouvellement par connexion, rotation atomique, aucune confusion de bénéficiaire |
| O05 | Simuler timeout pendant renouvellement | Pas de réutilisation aveugle du jeton potentiellement révoqué ; reconnexion ou réconciliation explicite |
| P01 | Sélectionner HelloAsso pour le tournoi A | Nouveau checkout A seulement ; B et les autres activités inchangés |
| P02 | Inscrire une équipe fictive et payer le montant attendu | Le checkout affiche la bonne association, le montant serveur et la devise attendue |
| P03 | Lancer deux demandes concurrentes pour la même équipe | Une seule tentative active et au plus un checkout créé chez le prestataire |
| P04 | Interrompre la navigation ou perdre la réponse API de création | Reprise ou état incertain ; aucune nouvelle collecte sans preuve suffisante |
| P05 | Revenir du checkout sans avoir payé | Aucune validation financière fondée sur le retour navigateur |
| P06 | Terminer le paiement et réconcilier par API | Correspondance club, association, tentative, paiement, commande, montant et devise ; confirmation unique |
| P07 | Rejouer, retarder ou envoyer hors ordre une notification authentique | Réconciliation idempotente, pas de régression de statut |
| P08 | Présenter une notification invalide ou appartenant à B | Aucun changement de transaction A ; rejet ou absence de mise en file selon contrat |
| P09 | Présenter une incohérence d'identité ou de montant via un test contrôlé | Aucun paiement confirmé ; anomalie visible et réconciliable |
| P10 | Désactiver le choix HelloAsso après création d'un checkout | Les nouveaux checkouts sont bloqués ; l'ancien reste consultable selon le contrat |
| P11 | Tester le routage avec une tentative Stripe existante | Prestataire initial conservé ou blocage explicite ; aucun deuxième paiement |
| R01 | Demander le remboursement intégral d'un paiement confirmé A | Autorisation vérifiée, transaction et montant d'origine conservés |
| R02 | Répéter ou soumettre simultanément la demande | Un seul appel de soumission autorisé, même identifiant de remboursement |
| R03 | Simuler une perte de réponse lors du remboursement | État incertain, pas de nouvelle soumission ; consultation du prestataire uniquement |
| R04 | Confirmer le remboursement par la preuve API prévue | Confirmation idempotente, montant et identité rapprochés, historique conservé |
| R05 | Utiliser l'administrateur B, une autre équipe ou retirer le droit financier | Demande refusée, aucun appel de remboursement |
| R06 | Déconnecter A après une demande en cours | Historique disponible ; anomalie à réconcilier sans changer d'association |
| N01 | Rejouer les tests des licences HelloAsso historiques et des tournois Stripe | Aucun changement de comportement des parcours existants dans les environnements de test |
| N02 | Vérifier les logs, réponses HTTP et accès des rôles techniques | Aucun secret, aucun accès direct au registre financier, aucune écriture de production |
| N03 | Vérifier les totaux et états des inscriptions | Aucune transaction sandbox comptabilisée comme recette réelle |

### 2. Preuves et décision de recette

Pour chaque scénario, enregistrer : identifiant du scénario, date UTC, SHA,
environnement, club fictif, identifiants de corrélation non secrets, attendu,
observé, résultat PASS / FAIL / BLOCKED et référence de preuve expurgée.
Ne jamais stocker de code OAuth, token, secret, contenu chiffré, URL contenant
un jeton ou données personnelles de payeur dans les tickets et journaux.
Utiliser les outils officiels sandbox ou des injections contrôlées dans un
environnement jetable pour les scénarios de panne ; ne pas provoquer de
transactions ambiguës sur les associations réelles.

Toute divergence financière, confusion entre clubs, absence de preuve,
capacité partenaire non confirmée, ou CI non verte bloque la mise en service.
Le passage à la préparation d'un club pilote nécessite une validation explicite
du responsable Pilotoki et du club concerné. Aucun déploiement, fusion ou
activation implicite n'est autorisé par la réussite de la CI.


## Mise en service progressive — procédure opératoire

Cette procédure est un plan, pas une autorisation de déploiement. La version
actuelle est préparatoire : les adaptations de production et les migrations
revues restent à réaliser après la recette partenaire. Ne jamais activer le
routage sandbox sur une inscription réelle.

### Phase A — préparation et décision GO/NO-GO

1. Obtenir les accords Pilotoki, HelloAsso et club pilote ; identifier les
   responsables du suivi et de l'arrêt d'urgence.
2. Exiger les 25 scénarios de recette PASS sur la version candidate, un
   contrôle des droits sur le schéma cible, une CI verte et une revue indépendante
   des écritures financières. Tout BLOCKED ou FAIL financier impose NO-GO.
3. Vérifier les dépendances des migrations, les verrous, contraintes,
   propriétaires SQL, politiques RLS et procédures de sauvegarde/restauration
   sur une copie de test. Préparer les migrations versionnées et non destructives.
4. Capturer l'état initial des routages et capacités par club, sans exporter
   de secrets. Identifier les tentatives en cours et les remboursements non
   rapprochés. Ne pas déplacer une tentative existante d'un prestataire à l'autre.
5. Vérifier que les parcours historiques Lourdes (licences HelloAsso) et
   Morlaàs (tournois Stripe) n'utilisent ni les nouvelles clés ni les nouveaux
   traitements. Les conserver inchangés durant le pilote.
6. Prévoir des contrôles serveur distincts pour autoriser les nouvelles
   collectes par club/environnement/activité, les remboursements et les tâches
   de rapprochement. Leur existence effective et leur comportement sont des
   prérequis, pas des capacités présumées.

### Phase B — déploiement inactif

Après autorisation explicite, déployer d'abord le schéma et les services
compatibles, fonctionnalités partenaires désactivées. Vérifier les parcours
existants, l'absence de nouvelles collectes partenaires et les permissions.
Les migrations ne doivent ni importer les anciennes clés globales, ni changer
les bénéficiaires, ni convertir les historiques Stripe ou HelloAsso.
Configurer les secrets uniquement via le coffre serveur approprié.
Ne pas mettre de secret dans GitHub, les logs, les tickets ou le navigateur.

### Phase C — un seul club pilote, une seule activité

- Rattacher le club volontaire à son association vérifiée, en production,
  par le flux partenaire validé. Le club pilote n'est pas choisi par ce document.
- Vérifier l'identité du bénéficiaire, les capacités de collecte et de
  remboursement, la disponibilité des jetons et le fonctionnement du worker.
- Activer explicitement les nouveaux paiements de tournois du seul club
  pilote. Préférer un tournoi test maîtrisé et convenu avec le club ; ne pas
  basculer une compétition en cours sans rapprochement préalable.
- Vérifier un premier paiement réel autorisé par le club et rapprocher sa
  référence, son montant et son bénéficiaire dans les deux systèmes.
  Ne pas inventer de transaction ni rembourser automatiquement pour tester.
- Activer la capacité de remboursement seulement après validation distincte
  du contrat et du parcours de remboursement. Maintenir les anciennes
  transactions sur leur prestataire initial.
- Étendre à un autre club uniquement après décision explicite documentée,
  rapprochement des transactions du pilote et absence d'anomalie bloquante.

### Surveillance et seuils d'arrêt

Les indicateurs ci-dessous sont à instrumenter et à vérifier avant activation.
Les seuils sont des critères opérationnels proposés, à valider avec le club
et HelloAsso, et non des engagements de disponibilité du prestataire.

| Indicateur | Signal d'arrêt ou d'investigation |
|---|---|
| Bénéficiaire, montant, devise, identité de transaction | Toute incohérence : arrêt immédiat des nouvelles collectes du périmètre affecté |
| Double paiement ou double remboursement | Toute suspicion : arrêt immédiat et rapprochement |
| Accès hors club ou secret exposé | Arrêt du périmètre concerné, confinement et procédure d'incident |
| Tentative ou remboursement incertain | Pas de resoumission ; rapprochement individuel, alerte si l'état perdure au-delà du délai contractuel |
| Webhooks non traités / file de vérification | Alerter sur l'âge des éléments, les erreurs répétées et l'absence de progression |
| Renouvellement des jetons | Alerter avant expiration ; reconnexion si rotation incertaine ; suspendre la collecte si nécessaire |
| Totaux financiers | Comparer les transactions confirmées, remboursements et écarts par club ; exclure toute transaction sandbox |
| Parcours historiques | Toute régression bloque l'extension du pilote et déclenche analyse |

Conserver des traces expurgées : SHA déployé, club, environnement, identifiants
de corrélation non secrets, transitions d'état, erreurs classifiées, heure UTC.
Ne pas exposer les charges utiles contenant des données personnelles ou tokens.
Les alertes et tableaux de rapprochement doivent être testés avant le pilote.

### Arrêt d'urgence et reprise

1. Désactiver les **nouvelles** collectes et, si nécessaire, les nouvelles
   demandes de remboursement du club concerné au niveau serveur. En cas de
   fuite de secrets ou d'isolation compromise, étendre le confinement au
   périmètre affecté et révoquer les accès compromis.
2. Préserver les données de paiement, les identifiants immuables, l'historique
   et les traitements de rapprochement sûrs. Si un worker est lui-même
   compromis, suspendre ce worker et conserver sa file pour reprise contrôlée.
3. Identifier les opérations en cours, ouvertes, incertaines ou remboursées ;
   vérifier leur état par les moyens autorisés du prestataire. Ne jamais
   marquer arbitrairement une transaction comme échouée pour autoriser un
   second paiement. Ne pas transférer une tentative HelloAsso vers Stripe.
4. Si nécessaire, revenir à la version applicative compatible précédente
   après vérification de sa compatibilité avec les données et le schéma.
   Ne pas supprimer les tables ou restaurer aveuglément une sauvegarde :
   cela pourrait effacer la preuve d'une transaction réelle.
5. Réconcilier les anomalies avec le club et HelloAsso. Conserver un relevé
   des écarts et des décisions. Les autres clubs ne doivent pas être basculés
   par défaut.
6. Réactiver uniquement après correction, CI verte, validation des scénarios
   concernés, vérification financière et accord explicite du responsable.

### Registre de décision

Pour chaque étape consigner : date UTC, club, activité, SHA, environnement,
responsable, accord du club, preuves de recette, contrôles de rapprochement,
état des opérations ouvertes, décision GO/NO-GO, action de retour arrière
et résultat. Ne pas stocker les valeurs des secrets.

Statut initial : **NO-GO production**. Accord et accès partenaire, recette
réelle, migrations cibles revues, contrôles de mise en service effectifs et
autorisation explicite restent indispensables.
