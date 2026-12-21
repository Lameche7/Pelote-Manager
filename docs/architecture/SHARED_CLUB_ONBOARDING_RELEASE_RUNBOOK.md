# Livraison mutualisée — procédure de revue

État au 22 décembre 2026. PR #718, branche feat/shared-club-onboarding-custom-modules. Ce document n'autorise ni fusion, ni déploiement, ni création d'un club réel.

## Résultats constatés

- Run 50925890276 : recette des deux bases, reprises après interruption, première connexion, lot plateforme généré et lot métier consolidé réussis. Le lot métier a été exécuté sur un schéma réduit, avec substitution du seul précontrôle hébergé dans une copie en mémoire. L'artefact de livraison n'a pas été modifié.
- Catalogue hébergé : 96 ancres, 102 fonctions et 13 politiques vérifiées en lecture seule. Aucun écart lors de la dernière vérification.
- Précontrôles de base métier et plateforme sans blocage. Les deux mappings d'intégration sont encore absents.
- Tarbes : candidature approuvée, rattachement plateforme cohérent, compte confirmé unique, aucune adhésion préexistante, aucun club en conflit, job initial pending/requested à zéro tentative et sans worker. Aucun choix de module ni rattachement réel effectué.
- Historique : 458 fichiers métier pour 370 versions enregistrées et 8 fichiers plateforme pour 2 versions enregistrées. Les différences de numéros ne prouvent pas l'absence des objets. Ne pas lancer db push global, migration repair en masse, ni rejouer l'installateur historique des bénévoles.

## Conditions avant toute écriture réelle

1. Obtenir l'accord explicite de livraison ciblée ; aucune autorisation implicite de créer ou facturer Tarbes.
2. Vérifier la tête exacte de la PR, l'absence de conflit avec main et les trois workflows réussis au même commit.
3. Vérifier les sauvegardes/restaurations disponibles pour les deux projets existants et la procédure de retour arrière. Ne pas commander de branche ou de ressource payante.
4. Recette sur le schéma métier complet encore à faire : la recette réduite et les empreintes n'en sont pas un substitut. Privilégier une copie isolée sans données personnelles et sans frais supplémentaires ; si elle ne peut pas être obtenue, expliciter le risque résiduel et ne pas traiter le test réduit comme une recette complète.
5. Contrôler les secrets existants côté plateforme, uniquement leur présence et leur portée, sans afficher leurs valeurs. Les variables BUSINESS_SUPABASE_URL et BUSINESS_SUPABASE_SERVICE_ROLE_KEY doivent viser le projet métier existant. Ne pas les mettre dans Vercel côté navigateur. Vérifier les autorisations du déploiement Edge.
6. Préparer l'artefact review-only du même commit et vérifier SHA256SUMS. Exécuter les deux précontrôles en lecture seule ; zéro ligne attendue. Si l'état du catalogue a changé, revoir le diff des objets concernés, sans rafraîchir mécaniquement les empreintes.

## Ordre de livraison proposé

- Maintenir PLATFORM_SHARED_ONBOARDING_ENABLED et PLATFORM_SHARED_ACCESS_ENABLED désactivés. Préparer les migrations ciblées via la CLI Supabase ; ne pas inventer ni réparer des versions historiques. Examiner leurs contenus et l'historique avant application. Aucun changement dans la PR HelloAsso #665.
- Installer le lot métier transactionnel dans le projet métier existant, jamais dans le projet plateforme. Arrêt immédiat en cas d'erreur. Vérifier les signatures, ACL, RLS et fonctions de référence ainsi que les parcours historiques Lourdes/Morlaàs (consultation, administration, calendrier, tournois, paiements et bénévoles).
- Installer le lot plateforme dans le projet plateforme existant. Vérifier les contraintes, les RPC exclusivement service_role et les protections du worker historique.
- Déployer la fonction platform-shared-onboarding sur le projet plateforme uniquement, JWT vérifié, deux drapeaux toujours désactivés. Vérifier que les appels anonymes/non-super-admin sont refusés et que l'inspection est sans écriture.
- Livrer le frontend via la PR, après compatibilité des deux schémas. Contrôler la session super-admin et la fiche de Tarbes ; aucun clic de création, aucun appel de provisionnement. Contrôler la navigation des clubs existants.
- Activer uniquement PLATFORM_SHARED_ONBOARDING_ENABLED après validation et autorisation. Laisser PLATFORM_SHARED_ACCESS_ENABLED désactivé. La pause technique et le statut commercial sont distincts ; aucune activation de facturation.
- Dans la fiche de Tarbes, l'administrateur plateforme choisit manuellement les modules (12 choix initialement à false) et confirme la création. Vérifier le mapping unique, le job terminé, la phase ready, le compte administrateur, l'absence de droits sur les autres clubs, les choix exacts et les réglages par défaut. Ne pas envoyer de message au club sans accord.

## Limites fonctionnelles à signaler

La création du club n'active ni installation sportive, ni saison, ni tarifs, ni compte de paiement, ni chaîne vidéo. Le module sélectionné n'est pas une garantie qu'une intégration externe est configurée. HelloAsso mutualisé relève du travail séparé #665 ; le compte historique ne doit jamais être utilisé pour Tarbes. Pilotoki Live reste indisponible pour les nouveaux clubs tant que l'isolation des intégrations vidéo n'est pas prête. Les douze choix restent personnalisables. La suspension commerciale et la facturation ne font pas partie de cette livraison.

## Arrêt et retour arrière

En cas de régression, couper les deux drapeaux et suspendre les nouvelles créations ; ne pas supprimer un club, des utilisateurs ou des paiements. Revenir au frontend précédent si nécessaire, en considérant que ce retour ne rétablit pas les corps SQL historiques. Les deux bases sont indépendantes : un lot métier validé et un lot plateforme non installé constituent une livraison partielle, pas une transaction distribuée. Préparer une restauration ciblée des objets SQL à partir d'une sauvegarde vérifiée et analyser les écritures intervenues avant tout retour arrière. Une récupération d'un club déjà créé reprend les identifiants et modules enregistrés ; elle ne réattribue pas automatiquement un compte dont les droits ont été retirés. Aucun retour arrière destructif, aucune réinitialisation de l'historique, aucun déploiement automatique dans ce document.

## Recette distante en lecture seule, sans branche payante

La CI générale du commit e7f134c0a8fa13aeaf3afce079861f338f019851 et sa recette d'intégration sont vertes. Le projet métier est PostgreSQL 17.6, avec extensions Supabase spécifiques ; seule la branche principale existe et reste MIGRATIONS_FAILED. Le workflow manuel de sauvegarde déjà présent sur main est étendu sur la branche de revue avec un mode schema_rehearsal. Le secret de connexion n'est utilisé que pour la lecture distante et le dump de structure ; aucune donnée, aucun abonnement de réplication, aucun fichier brut n'est publié. Le conteneur de restauration est sans réseau. Les rôles de recette sont NOLOGIN et ne copient ni les mots de passe ni les appartenances ; les propriétaires ne sont pas reproduits. Le précontrôle hébergé est vérifié sur la vraie base avant export ; seule sa partie non portable est retirée d'une copie temporaire locale du candidat. La procédure nécessite un déclenchement manuel et éventuellement l'approbation de l'environnement GitHub ; les outils actuels ne permettent pas de déclencher workflow_dispatch ou de vérifier le secret. Ce nouveau mode n'a pas encore été exécuté. Si la restauration des schémas gérés échoue, traiter la cause ; ne pas assimiler ce test à une restauration fonctionnelle intégrale. Le détail est dans docs/manual-production-backup.md.
