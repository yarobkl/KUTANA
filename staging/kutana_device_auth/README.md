# Vérification Apple pour la messagerie de recette

Module serveur isolé, sans route, sans accès aux données et sans activation dans TestFlight. Les tests emploient uniquement des clés RSA et jetons fictifs. L’identifiant accepté est l’App ID privé de recette CloudQA, pas celui du build distribué.

- Le service HTTPS de test obtient ses clés au [point d’accès officiel Apple](https://developer.apple.com/documentation/signinwithapplerestapi/fetch-apple%27s-public-key-for-verifying-token-signature). Avant d’exposer une route d’authentification, ajouter la limitation de débit et un cache borné de clés publiques respectant la rotation. Le vérificateur de jeton ne délivre aucune session et ne reçoit ni secret d’Apple ni mot de passe utilisateur.
- Stocker et consommer atomiquement un défi court côté serveur. Un jeton valable ne suffit pas : vérifier également CloudKit, la paire Compte Apple/iCloud et l’appartenance au fil avant d’autoriser sa lecture. Séparer coffres, bases, sessions et journaux. Ne pas enregistrer de jeton ni d’identité brute dans les journaux.
- Le serveur et le client doivent être testés ensemble avant distribution externe. Le mode [APNs Sandbox](https://developer.apple.com/documentation/bundleresources/entitlements/aps-environment) sert au premier contrôle sur iPhone de développement ; le binaire TestFlight utilise l’environnement APNs de distribution. Il faut configurer et vérifier les deux séparément, sans exposer de messages, CV, téléphone ou lien dans une notification.

Commande locale après installation des dépendances autorisées : `python3 -m unittest -v`.
