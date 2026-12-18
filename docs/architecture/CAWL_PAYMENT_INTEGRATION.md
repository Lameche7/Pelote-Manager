# CAWL (Crédit Agricole) — troisième prestataire Pilotoki

## Périmètre du premier lot

Transport API exclusivement sandbox, sans point d'entrée HTTP, sans écran actif,
sans migration et sans modification des paiements existants. Les tests utilisent
un faux transport et aucune clé réelle. La route de retour est réservée : elle
n'existe pas encore. Le code ne permet pas de confirmer une inscription.

La création demande un checkout hébergé avec débit direct en EUR, référence
unique d'une tentative persistée, signature HMAC et identifiant d'idempotence.
Une réponse inattendue impose un rapprochement ; aucune relance automatique.
Le support exact de l'idempotence pour CreateHostedCheckout doit être validé en
recette, notamment après perte de la réponse. Le contrôle de capture est
conservateur : il exige les trois statuts concordants et la référence, la devise
et le montant attendus. Confirmer le contrat exact des champs et les statuts
auprès du prestataire en sandbox avant de poursuivre.

## Architecture cible multi-club

1. Chaque club souscrit son contrat d'acceptation de paiement à distance chez
   Crédit Agricole/CAWL. Le compte bénéficiaire appartient au club. Pilotoki ne
   reçoit et ne redistribue pas les fonds.
2. Créer une connexion privée par club et environnement (PSPID/merchantId et
   clés API, clés webhook distinctes), avec droits explicites `payments.manage`,
   chiffrement au repos, rotation et révocation. Jamais de secret ni de compte
   bénéficiaire choisi par le navigateur. Vérifier le rattachement au club
   avant toute activation.
3. Ajouter CAWL au contrat de routage commun avec Stripe et HelloAsso, en
   coordination avec la PR partenaire #665. Une tentative reste liée à son
   club, activité, connexion, prestataire et environnement d'origine ; aucune
   bascule implicite. Ne pas modifier le routage existant dans ce premier lot.
4. Tournois en priorité : autoriser le payeur, calculer le montant serveur,
   verrouiller la tentative avant l'appel, conserver le checkout ID avant
   redirection. Si la réponse est perdue, bloquer toute nouvelle tentative
   tant que le paiement précédent n'est pas rapproché. Les retours navigateur
   ne sont jamais une preuve de règlement.
5. Webhooks : vérifier signature sur les octets bruts avec clé identifiée,
   vérifier le merchantId, conserver un événement durable et idempotent avant
   acquittement. Relire l'état auprès de l'API du marchand concerné, vérifier
   montant/devise/référence, et appliquer une transition atomique au paiement.
   Gérer expiration et changement de payment.id lors des opérations ultérieures.
6. Remboursements : vérifier le droit et la transaction d'origine, verrouiller
   le montant restant, rapprocher les statuts asynchrones et opérations liées.
   Pas de remboursement jugé acquis sur la seule réponse POST.
7. Écran de configuration et état de connexion par club ; activation séparée
   par activité. Licences et réservations après la recette tournoi et les tests
   de non-régression des autres prestataires.

## Recette obligatoire avant production

- Deux comptes de test distincts, deux clubs et deux administrateurs ; refus
  de toute tentative, modification de connexion ou remboursement interclubs.
- Checkout réussi/refusé/annulé, abandon, expiration, authentification forte,
  retour falsifié, montants différents, devises différentes, deux demandes
  simultanées, erreur réseau après acceptation, webhook dupliqué et désordonné.
- Remboursement, erreur et rapprochement après délai ; absence de double débit
  et de double remboursement, reprise si réponse inconnue.
- Valider les méthodes de paiement effectivement disponibles, la mise à jour
  des états et le crédit au compte bénéficiaire du club pilote.
- Valider d'abord un environnement isolé sans secrets ni données de production.
  Aucune fusion ni activation avant revue explicite et CI verte.

## Questions au conseiller CA / CAWL

- Éligibilité de l'association au contrat VAD e-commerce et tarifs exacts :
  commission, montant fixe, minimum mensuel les mois sans transaction,
  installation, remboursement, contestations et modalités de versement.
- Accès à la sandbox, PSPID, API key/secret, autorisations de lecture et de
  remboursement, clés webhook. Modalités d'onboarding d'un logiciel tiers
  multi-club, conditions contractuelles et rotation/révocation des accès.

Documentation :

- https://docs.ecommerce.cawl-solutions.fr/fr/integration/basic-integration-methods/hosted-checkout-page
- https://docs.ecommerce.cawl-solutions.fr/fr/integration/api-developer-guide/manual-authentication
- https://docs.ecommerce.cawl-solutions.fr/fr/integration/api-developer-guide/authorisation-and-directsale
- https://docs.ecommerce.cawl-solutions.fr/en/integration/api-developer-guide/statuses
- https://docs.ecommerce.cawl-solutions.fr/en/integration/api-developer-guide/webhooks
- https://www.cawl.fr/tarifs/
