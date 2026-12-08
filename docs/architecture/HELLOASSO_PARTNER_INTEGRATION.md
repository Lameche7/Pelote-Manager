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
