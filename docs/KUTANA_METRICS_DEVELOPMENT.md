# KUTANA · Compteurs de publication (contrat de démonstration)

Deux types de fiche, `sale` (Vente) et `job` (Emploi), avec leur UUID. Aucune conversation, aucune identité de visiteur, aucun lien iCloud, aucun CV dans les réponses. Les écritures ci-dessous restent dans le broker **synthétique, en mémoire, en boucle locale** ; aucune donnée Apple réelle. Une session associe dans le harnais un compte Apple fictif à un compte CloudKit fictif.

| Opération sous `/v1/metrics/{sale\|job}/{UUID}` | Accès et données |
| --- | --- |
| `GET` | Public, seulement `views` et `favorites`, aucun détail individuel. Une fiche inconnue/inactive donne 404, jamais un 0 de secours. |
| `GET /owner` | Auteur vérifié d'après le créateur système de la fiche. Pour Emploi, `confirmed_applications` contient seulement les réceptions confirmées de source autorisée à destination de cet auteur, pas les invitations ouvertes, ni le nombre de lectures de CV. Si la source ne prouve pas sa complétude, 503 `application_receipts_unavailable` ; relire séparément l'agrégat pour les deux autres compteurs. Pour Vente, aucune clé candidature. |
| `POST /views` | Session visiteur ; `opening` (UUID stable par ouverture), `fixture_detail_proof` (preuve de test de cette fiche et de ce visiteur). 201 à la première ouverture effective au premier plan ; même requête répétée = 200 sans incrément. Liste, rerendu à UUID identique, échange privé, écran de l'auteur et affichage hors écran ne comptent pas. |
| `GET /favorite` | Session visiteur ; lit uniquement son `active` et sa `revision`. |
| `POST /favorite` | Session visiteur ; `operation` (UUID), `active` (bool), `revision` connue. Le serveur fixe l'état au lieu de basculer le bouton : un compte = au plus un favori actif, et le retrait diminue l'agrégat une seule fois. Retry de même opération = aucun nouvel effet ; état périmé = 409, relire avant un nouveau geste. |

Les preuves à usage unique sont créées seulement par le harnais Python, pas par HTTP. La lecture anonyme des agrégats est possible, mais les vues anonymes ne sont **pas comptées** dans cette démo : sans identité vérifiée, une ouverture de l'auteur déconnecté n'est pas distinguable d'une autre. Ne pas annoncer « toutes les vues » tant que ce choix et la visibilité du détail n'ont pas été validés pour le service réel. Un événement côté iPhone attesté, même si on contrôle le binaire, n'est pas une preuve absolue qu'une personne a lu une fiche.

Avant une mise en service : configurer une source Development qui vérifie le créateur système et les reçus durables côté serveur ; ajouter persistance, transactions, protection contre l'abus et durée de conservation ; valider sur deux iPhone. Les favoris locaux existants restent visibles : ne pas exporter un favori sans compte vérifié et sans action ou politique de rapprochement validée ; ne jamais recréer un retrait déjà confirmé. Ne pas présenter en total les seules candidatures iCloud importées. Pas de modification des anciens échanges ni des droits d'accès aux CV, pas de déploiement.

Test local : `PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s staging/kutana_broker -v`.
