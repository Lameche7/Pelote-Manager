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
