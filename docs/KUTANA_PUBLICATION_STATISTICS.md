# Statistiques des publications KUTANA • candidat non distribué

## Disponible dans ce candidat

- **Compte → Mes publications** : consultation des offres et annonces publiques actives. Les résultats paginés sont filtrés sur le **créateur système authentifié de CloudKit**, jamais sur `ownerID`, le nom de l’entreprise ou la saisie locale. Avec le schéma versionné actuel, on parcourt des pages du catalogue existant, 50 lignes maximum par catégorie et demande utilisateur. La rubrique reste affichée même sans connexion ; elle indique alors comment se connecter. Tant qu’un curseur demeure, le bouton « Rechercher d’autres publications » signale que le résultat est incomplet. « Tu n’as encore rien publié. » n’apparaît que si la consultation authentifiée et exhaustive s’est terminée sans aucune fiche active. Pour un grand catalogue, proposer et vérifier en préproduction un index sur `___createdBy` avant tout déploiement.
- **Candidatures importées** : uniquement dans le détail d'une offre accédée par son créateur via cette section. Compte instantané des racines validées dans des partages iCloud déjà ouverts, dédoublonné par identifiant de candidature, sans accepter de nouveau partage, consulter le PDF, télécharger un actif ni transmettre de donnée. Le job et le compte sont revérifiés; les zones étrangères, autres offres et partages ne satisfaisant pas l’ACL nominative en lecture seule sont exclus. Un échec de transport qui laisse le parcours incomplet ne devient jamais zéro. Les invitations pas encore ouvertes ou les partages retirés ne font pas partie de cette mesure.
- **Vues et favoris publics** : l’interface affiche explicitement « Indisponible » plutôt que des chiffres calculés à partir d’un seul téléphone.

## Prérequis des compteurs publics réels

Le catalogue iOS natif utilise CloudKit. L’application ne possède aujourd’hui ni un journal de vues global, ni une relation de favoris synchronisée, ni un service d’agrégation protégé. Les autorisations existantes du catalogue permettent l’écriture au créateur de la fiche; un champ de compteur modifiable sur ce même enregistrement ne constituerait donc pas une mesure fiable. Les identifiants de visiteurs et d’utilisateurs ayant ajouté un favori ne doivent jamais être publiés. Aucun changement de schéma/ACL, serveur, invitation, envoi ni lecture de CV réel n’est compris dans ce candidat.

La future intégration nécessite un service de confiance qui :
- prend un identifiant d’ouverture opaque et idempotent lié à une **navigation effective en détail**, jamais une impression de catalogue, un rafraîchissement ou un recalcul SwiftUI; une nouvelle ouverture voulue crée un nouvel identifiant, les retries réutilisent le même; le serveur exclut les consultations du créateur et celles provenant de son seul espace « Mes publications » ;
- opère sur des relations privées et uniques par identité vérifiée et publication; les requêtes expriment « mettre/enlever en favori » et non « +1/-1 »; appliquer la même demande plusieurs fois ne modifie pas de nouveau le total; les favoris locaux restent locaux tant qu’aucune identité/traduction de confiance n’est disponible;
- valide côté serveur le type, l’existence et le statut publiable, contrôle l’abus (y compris les lectures invitées sans authentification Apple), limite la rétention, traite les chevauchements et transitions en transaction; expose uniquement les deux nombres agrégés, sans identifiant de visiteur, et aucun nombre privé de candidatures.


## Mise à jour du candidat : une vue par compte

La règle « une ouverture = une vue » a été remplacée : la première ouverture
du détail par un compte vérifié compte une fois, même si ce compte revient
ou change d’iPhone. Le créateur et les consultations anonymes ne sont pas
comptés. Les visiteurs peuvent lire les totaux publics seuls. Un favori est
une relation unique du même compte avec la fiche ; un retrait supprime cette
relation et pas celle des autres. Aucun historique ancien n’est reconstitué.
Les signets historiques enregistrés en local ne sont pas comptés en bloc.

La migration `staging/kutana_chat_auto/engagement.sql` et la passerelle
candidate doivent être vérifiées et déployées avant la livraison iOS dédiée.
Le candidat conserve les lectures de candidatures importées existantes et
n’exporte aucune identité de visiteur ou de favori. Ne pas modifier le build 45
en cours pour cette correction ; le tester comme une livraison séparée.
