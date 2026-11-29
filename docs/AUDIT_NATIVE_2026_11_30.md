# Audit natif KUTANA · 30 novembre 2026

Référence distribuée : KUTANA 1.0.1 (38), 63834d3862bbdd9d2f3100fd73f4968949557a97.
Cette branche est destinée aux corrections et aux tests sans déploiement.

## Corrections

- Trousseau iOS : mise à jour en place, insertion uniquement si l’entrée est absente. Une erreur d’écriture ne supprime plus l’identifiant précédent.
- Recherche Emploi / Annonces : les résultats d’une requête précédente ne sont plus affichés pendant le délai de démarrage de la suivante.
- Galerie : distingue absence de photos et panne, et annule la récupération lorsqu’on change d’annonce ou quitte l’écran.
- Téléchargement de médias : vérifie le format JPEG et les dimensions via ImageIO avant de remettre les données publiques à UIKit.
- Ouverture : le cache de la loupe fixe est opaque et apparaît avant le champ, pour supprimer le bref double affichage observé dans le build 38.

## Périmètre de vérification

SwiftUI/UIKit, AVFoundation, PhotosUI/ImageIO, Sign in with Apple, sécurité du Trousseau et parcours CloudKit (consultation, contact et invitation privés, CV et données de test). Les modules historiques de l’autre cible ne sont pas liés dans KUTANANative. Le contrôle d’empaquetage vérifie l’identifiant Apple, le partage iCloud, l’absence de paramètres Supabase et de bundles hybrides.

Les tests utilisent des fixtures ; un essai réel privé de bout en bout entre deux comptes Apple doit être validé sur appareils avant publication publique. Aucune action sur les données iCloud ou sur la bêta distribuée.
