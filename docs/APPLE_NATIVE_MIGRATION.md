# KUTANA: migration vers des services Apple uniquement

La branche est un chantier de migration, pas une version distribuable. Le catalogue CloudKit en lecture constitue le premier lot. Pour le vérifier sur une installation de développement signée avec le conteneur KUTANA, lancer l’argument `-kutanaNativePrototype` en Debug. Aucun chemin Release ne sélectionne cette vue. Ne pas fusionner la bascule avant la recette complète. Les systèmes historiques ne sont ni réactivés ni supprimés.

## Frontières de données

- **Catalogue public CloudKit** : uniquement les offres/annonces publiées, identifiant opaque, prix, lieu, texte destiné à la publication et photos de l'annonce. Exiger une connexion iCloud pour publier. Prévoir les index CloudKit pour `state` (queryable), `expiresAt` (queryable) et `publishedAt` (sortable). Les profils privés, favoris, brouillons, CV, messages, e-mails et identifiants du fournisseur n'y entrent jamais. Valider la visibilité et les droits directement depuis deux comptes et un appareil sans iCloud ; filtrer côté client **n'est pas** une permission.
- **Espace privé** : favoris, brouillons et réglages dans la base privée. Partager une conversation ou une candidature uniquement avec les comptes iCloud identifiés, via une invitation dédiée, sans lien public. Ne pas importer d'anciens messages ou CV tant que les comptes et les droits n'ont pas été raccordés et vérifiés. Ne pas inclure dans une même zone partagée des dossiers ayant des destinataires différents.
- **Identité** : le compte iCloud est celui qui autorise l'accès CloudKit. Sign in with Apple ne doit ni masquer l'absence de ce compte ni servir de raccourci pour attribuer les données d'un ancien compte. Le parcours cible ne conserve pas Google ou le mot de passe Supabase.

## Conditions avant une bascule

1. Créer un conteneur distinct pour KUTANA, définir les types/roles et vérifier le développement ; préparer ensuite le schéma destiné à TestFlight. Ne pas pointer vers les conteneurs d'une autre app.
2. Obtenir une sauvegarde autorisée de la source existante, fichiers compris. Le projet historique est inactif ; sans export ou sauvegarde récupérable, aucune affirmation de migration ou de conservation complète. Ne pas remplacer les données historiques par du contenu de démonstration.
3. Valider la correspondance d'identité, migrer les publications et les photos avec inventaire et contrôles d'intégrité, puis les éléments privés avec validation à deux comptes. Ne pas mettre de CV, de messages, de fichiers de migration ou de clés dans GitHub.
4. Vérifier lecture sans compte, écriture iCloud, droits de modification, expiration, candidature et messagerie, notifications, et migration/reprise sur erreur. Prévoir une bascule réversible et conserver la source non modifiée jusqu'à validation. Aucun envoi App Store dans ce chantier.


## Prototype natif vérifiable indépendamment

Le bouton Apple du mode Debug utilise AuthenticationServices et conserve uniquement l’identifiant opaque dans le trousseau local. La session Apple et l’état du compte iCloud restent deux contrôles distincts ; ils ne donnent pas accès aux anciennes données par simple correspondance d’e-mail. Les tests avec des enregistrements fictifs vérifient que les zones privées sont disjointes et que les liens publics restent désactivés. L’écran ne crée ni n’envoie aucune invitation réelle.

Pour préserver les droits d’édition, le projet de messagerie utilise deux flux sortants en lecture seule pour leur destinataire au lieu de donner l’écriture aux deux comptes sur une zone commune. Un CV a son propre partage en lecture seule. Les vrais échanges, les permissions et le retrait d’accès restent à tester avec plusieurs comptes avant toute mise en ligne. Aucune donnée privée n’est utilisée dans le simulateur.

## Publication publique : essai isolé, désactivé en Release

Le brouillon reste local. L’adaptateur n’enregistre que la version immuable vérifiée et confirmée, et seulement si iCloud est disponible. Une répétition vise le même identifiant, sans écrasement après conflit. Le nom de créateur CloudKit est vérifié dans la réponse ; une réponse incohérente n’est pas un succès et doit être rapprochée de la publication d’origine avant une nouvelle tentative. L’identité publique affichée n’est jamais un droit de modification.

Avant de brancher l’écran, configurer et vérifier les rôles serveur sur `PublicListing` et `PublicJob` : lecture publique, création authentifiée, modification/suppression réservées au créateur. Tester refus d’écriture et de suppression depuis un autre compte, y compris après modification des champs visibles. Un opérateur qui importe la sauvegarde ne peut pas devenir silencieusement propriétaire de toutes les annonces : définir et vérifier un parcours de réattribution propriétaire avant l’import. Aucun enregistrement réel n’est créé à ce stade.

L’écriture du partage privé est isolée dans le second adaptateur. Après confirmation, CloudKit résout un seul destinataire identifié et crée une racine vide dans une zone privée dédiée, avec un partage en lecture seule. Cet adaptateur n’envoie aucune invitation ni donnée privée. Il ne doit pas être branché tant que la recette physique n’a pas validé les droits, la réconciliation des tentatives incertaines, le retrait d’accès et le parcours de réception.

## Configuration CloudQA

`CloudQA` lance directement le prototype, sans démarrer la session historique. Elle utilise l’identifiant distinct `fr.yaroconsulting.kutana.cloudqa` et l’environnement CloudKit `Development`. L’identifiant, les droits et le parcours Release d’origine restent inchangés. La CI vérifie cette séparation ainsi que la compilation non signée. Ne pas envoyer CloudQA à TestFlight.

L’installation physique exige un identifiant CloudQA Apple Developer, l’association du conteneur KUTANA à cet identifiant uniquement, un profil de développement et un appareil autorisé. Ces étapes ne sont pas effectuées par la CI. Le Sign in with Apple de cette installation est un test du mécanisme, pas une preuve de restauration de compte sur l’identifiant qui sera distribué.

## Direction produit et premier parcours

KUTANA doit permettre à quelqu’un de repérer vite un emploi ou une annonce locale sans créer de compte. On garde l’identité bleue du K déjà validée et les repères iOS (barre d’onglets, titres larges, recherche système, SF Symbols, apparences claire et sombre). Le premier écran CloudQA sépare Emploi, Annonces et Compte ; la recherche et les filtres portent sur les 50 dernières publications chargées et ne sont pas encore une recherche exhaustive. Dans les résultats, ville, contrat, catégorie ou prix sont lisibles avant d’ouvrir la fiche. Les états de chargement, d’absence de résultat et d’erreur sont distincts, sans fausses annonces. Les mouvements restent natifs et servent la navigation ; pas d’animation décorative bloquant la recherche.

Les références officielles Indeed et HelloWork montrent l’intérêt de filtres, alertes et suivi de candidature ; Leboncoin montre la valeur du dépôt simple et de la messagerie séparée. À reprendre par étapes, sans recopier l’interface : recherche sur catalogue entier, pagination, puis publication avec confirmation, favoris/alertes, suivi des candidatures et messagerie privée avec signalement. Avant d’ouvrir ces parcours au public : validation iPhone à une main, VoiceOver, texte agrandi, réduction des animations, mode sombre et réseau lent, ainsi qu’une recette d’accès aux documents depuis deux comptes.

Le motif K en aplats bleus est dessiné en SwiftUI, directement dans l’app, sans image distante ni décor derrière les textes sensibles. L’animation n’affecte que l’ornement et respecte « Réduire les animations » ; l’ornement est retiré aux grandes tailles d’accessibilité. Visual QA lance la vraie app sur un iPhone simulé en clair et sombre avec des exemples fictifs : le mode est disponible seulement dans CloudQA sur simulateur, les données ne sont jamais compilées pour un appareil et aucune connexion CloudKit n’est initiée dans ce mode. Ces captures ne sont pas les visuels App Store.

Les fiches distinguent clairement l’information clé, la description et l’action « Enregistrer en favori », avec retour haptique système. Le favori est un identifiant public conservé sur l’appareil, pas une transmission CloudKit ; le compte affiche les favoris disponibles dans le catalogue chargé. Pas de bouton de candidature ou de discussion fictif. La CI capture les deux fiches sur simulateur sans données réelles.

**Direction visuelle révisée après retour utilisateur :** le grand bandeau de la première version a été retiré. Le K reste une signature discrète. L'identité visuelle vient des vrais contenus, des filtres utiles, de typographies système et d'un traitement distinct pour Emploi et Annonces. Aucune image fictive ne remplace une vraie photo d'annonce.

Le catalogue charge la suite avec les curseurs CloudKit et conserve la recherche et le filtre en cours. Tant qu’il reste un curseur, l’absence de correspondance concerne seulement les pages chargées ; ce n’est pas une recherche globale. Les favoris sont relus par identifiants publics indépendamment de la première page ; un résultat retiré ou arrivé à expiration n’est pas affiché. Les essais CloudQA doivent couvrir un résultat au-delà de la première page et un favori plus ancien avant la bascule. Les captures de développement utilisent un exemple fictif d’électroménager d’occasion situé à Brazzaville.

Une suite XCUITest de développement vérifie deux gestes complets au-delà des captures : filtrer les CDD, ouvrir une offre puis retrouver le filtre au retour ; enregistrer une annonce, relancer l’app et retirer le favori. Elle s’exécute sur CloudQA avec des identifiants fictifs stables. Elle ne prouve pas les permissions CloudKit ni l’accessibilité complète sur un téléphone réel.

Recherche native : les mots normalisés et les filtres sont envoyés à la requête CloudKit de catalogue, avec temporisation et protection contre les réponses obsolètes. `searchPrefixes` dérive uniquement du titre et des métadonnées publiques pertinentes ; ni description ni document privé n’est indexé. Pour l’environnement CloudKit de test, créer `searchPrefixes` en liste de chaînes avec index QUERYABLE, `contract`/ `category` QUERYABLE et vérifier les requêtes de préfixes à plusieurs termes, l’authentification anonyme et la pagination. Les données importées devront obtenir cet index dérivé avant mise en service. Les tests locaux vérifient la normalisation, la portée et les prédicats Foundation ; ils ne prouvent pas la disponibilité de l’index sur un vrai conteneur.

Le parcours « Déposer une annonce » en CloudQA reprend la sélection native de cinq photos. Il permet de choisir la couverture, de retirer un élément et de vérifier la fiche et la galerie avant publication. Les photos sélectionnées sont redimensionnées et réencodées localement, sans recopier les métadonnées EXIF/GPS, avec versions galerie et vignette distinctes. Pas d’envoi depuis cet aperçu. Pour la suite : confirmer explicitement, matérialiser des CKAsset temporaires, puis afficher d’abord la vignette publique et ne charger la galerie que depuis la fiche. Aucune URL de photo historique n’est recopiée.

Le transport natif d’images prépare des CKAsset ordonnés à partir de la version nettoyée, sépare la couverture légère des images de galerie et supprime les fichiers temporaires à la fin du transport. La galerie est lue seulement à l’ouverture d’une fiche publiée non expirée. Ajouter au schéma de développement PublicListing : `photoCount` (integer), `coverPhoto` + `photo1` à `photo5` (asset). Prévoir une vraie recette à deux comptes et en mode visiteur, notamment couverture, ordre, expiration, retrait et données GPS absentes. Le bouton de publication reste déconnecté de l’interface en attendant cette recette.

Le test d’interaction « photos » injecte deux images synthétiques en mémoire, exclusivement sur simulateur CloudQA. Elles passent par le même traitement ImageIO que les images sélectionnées puis le test change la couverture et supprime l’autre image. Ce test ne remplace pas un essai manuel de la photothèque système, d’une photo HEIC dans iCloud ou d’un vrai aller-retour CKAsset.

La fiche d’aperçu repose sur un instantané immuable : modifier la fiche ouvre une nouvelle validation, sans changer les photos de l’aperçu précédent. Un test injecte un transport CloudKit fictif et vérifie que l’adaptateur ne reçoit que les versions nettoyées après confirmation, et refuse un sixième visuel.

## Recette physique CloudQA, sans TestFlight

1. Utiliser l’identifiant distinct `fr.yaroconsulting.kutana.cloudqa`, équipe KUTANA, et rattacher uniquement le conteneur KUTANA à cet identifiant de développement. Ne pas changer les capacités de l’identifiant distribué. Ne pas créer de fiche App Store.
2. Autoriser l’iPhone choisi et compiler en `CloudQA` pour iOS avec un profil de développement. Avant installation, lancer `bash ci/kutana-device-preflight.sh <CloudQA.app>`. Il vérifie la signature, le profil, le conteneur et l’environnement `Development` sans afficher d’identifiant d’appareil ni conserver de profil extrait. Le test avec des données fictives `python3 ci/kutana-device-preflight.py --self-test` vérifie seulement les règles du script.
3. Sur un iPhone de développement, essayer JPEG/HEIC, sélection iCloud hors réseau, cinq images avec changement de couverture et suppression, puis vérifier la lecture côté visiteur et l’écriture/refus côté second compte sur un enregistrement artificiel dédié. Vérifier séparément la messagerie, les CV et l’absence d’accès non invité. Supprimer seulement les données explicitement créées pour la recette. Ne rien réutiliser en production sans validation.
4. Compiler et vérifier ensuite le profil du vrai identifiant distribué lors d’une décision de lancement distincte. Les schémas de développement et de production ne partagent pas de données.
