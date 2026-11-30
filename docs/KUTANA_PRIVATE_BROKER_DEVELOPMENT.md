# KUTANA • Recette privée sur deux iPhone en Development

**Périmètre :** deux iPhone de développement, deux identités de test distinctes, aucun compte KUTANA de production ni contenu réel. Pas de TestFlight, pas de déploiement de schéma en Production, pas de bascule des anciens fils. Les CV et leurs invitations restent dans les partages CloudKit privés nominatifs existants. Aucun texte de message, PDF ou lien d’invitation dans CloudKit public.

## 1. Ce que prouve le prototype local

Le broker HTTP Python reste sur la **boucle locale**. Il utilise des jetons Apple factices signés par une clé de fixture éphémère, un jeton CloudKit simulé à consommation unique, l’environnement `development` fixé et un émetteur APNs factice. Il transporte des paquets privés opaques et déduplique un envoi par fil, auteur et identifiant de message. Il ne dispose d’aucune route de production. Il ne prouve ni l’authentification Apple réelle, ni la livraison APNs, ni le chiffrement de bout en bout.

Ne pas exposer ce serveur de fixtures aux iPhone par un tunnel ou une liaison réseau ouverte. Sur deux appareils, `localhost` désigne deux machines différentes.

## 2. Prérequis et passage de main

| Qui | À préparer avant l’essai sur appareils |
| --- | --- |
| Responsable Apple Developer | Enregistrer les deux appareils, autoriser **deux comptes Apple de test** distincts ayant accès au conteneur CloudKit **Development** de l’équipe, et provisionner un build iOS de développement. Le détenteur de chaque iPhone confirme le mode Développeur avant l’installation. Sur le binaire signé, vérifier le bon App ID, Sign in with Apple, le conteneur iCloud de test et `com.apple.developer.icloud-container-environment = Development`. Le bac à sable CloudKit n’est pas une bêta externe. |
| Responsable Apple Developer / iOS | Activer Push Notifications pour l’App ID, régénérer le profil si nécessaire et vérifier `aps-environment = development` dans le binaire signé. Sur chaque appareil, le testeur décide lui-même d’autoriser ou non les alertes ; l’app s’enregistre auprès d’APNs et rattache son jeton d’appareil à la session de test. |
| Responsable broker | Préparer un **endpoint HTTPS Development privé**, accessible des deux appareils autorisés, indépendant du prototype local, sans exception TLS et sans repli vers Production. Configurer un jeton API CloudKit pour ce conteneur/environnement. Le courtier appelle Apple par une URL prédéfinie : `GET …/development/public/users/caller`, jamais le chemin déprécié `users/current`. Le jeton iCloud issu de `CKFetchWebAuthTokenOperation` ne sert qu’à cet appel puis est jeté. |
| Responsable APNs | Mettre à disposition du provider, via le coffre Development, une clé de signature **sandbox**, limitée au sujet si disponible, avec Key ID et Team ID. L’émetteur vise exclusivement `api.sandbox.push.apple.com` et le sujet du build signé. Les alertes restent génériques, sans texte du message ni lien privé. |

Le broker valide le jeton Sign in with Apple côté serveur (signature, émetteur, audience, expiration et nonce) puis vérifie, séparément, l’identité iCloud retournée par Apple. Dans le POC, comparer le `userRecordName` de `users/caller` au créateur **système** d’une fiche synthétique lue dans CloudKit Development. Tester aussi un compte non découvrable. Aucune correspondance par e-mail, nom, `ownerID` client ou simple déclaration du téléphone ; identité absente, ambiguë ou modifiée = refus. Aucun jeton délégué ne sert à lire les zones privées ni les CV.

**Secrets :** chaque testeur se connecte sur son appareil. Ne demander ni mot de passe, code à usage unique, identifiant de connexion ni clé dans un chat ou un ticket. Les clés privées restent dans le coffre et côté serveur, pas dans Git, le binaire, les fixtures ni les captures. Ne journaliser ni jetons Apple/iCloud/APNs, URL avec query string, en-têtes d’authentification, paquets de message, CV, liens privés ou identifiants de test bruts. Partager seulement le SHA, les statuts attendus/obtenus et des traces expurgées.

## 3. Recette et critères d’arrêt

1. A signe comme acheteur de test, B comme vendeur de test. Vérifier la liaison distincte, l’échec du rejeu du jeton iCloud et le refus d’un accès hors compte. Ne pas assouplir les conditions si Apple ne fournit pas d’identité vérifiable.
2. A confirme un envoi ; après perte du reçu, le même identifiant ne produit qu’un enregistrement. B voit le message dans Compte, répond et A reçoit la réponse. Vérifier aussi la consultation sans push, le tap après changement de compte et que l’acceptation d’une requête APNs ne s’affiche pas comme preuve de livraison ou lecture.
3. Vérifier que les fils historiques restent accessibles par leur parcours précédent et qu’aucune ACL de CV n’a changé. Arrêter si un signal vise Production, si un vrai utilisateur apparaît ou si un secret est exposé. Supprimer ensuite les données et jetons de test conformément au périmètre convenu.

Références Apple : [mode Développeur](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device), [CloudKit Development](https://developer.apple.com/icloud/cloudkit/designing/), [jeton CloudKit à usage unique](https://developer.apple.com/documentation/cloudkit/ckfetchwebauthtokenoperation), [identité CloudKit `users/caller`](https://developer.apple.com/library/archive/documentation/DataManagement/Conceptual/CloudKitWebServicesReference/FetchCurrentUserIdentity.html), [vérification Sign in with Apple](https://developer.apple.com/documentation/signinwithapple/verifying-a-user), [entitlement APNs](https://developer.apple.com/documentation/bundleresources/entitlements/aps-environment), [provider APNs](https://developer.apple.com/documentation/usernotifications/sending-notification-requests-to-apns).
