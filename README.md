# calcul'ette — dépôt de build

Projet Xcode de l'application iOS **calcul'ette** (client natif, iOS 15+).

## Compilation

`xcodebuild -project calcul-ette.xcodeproj -scheme "calcul-ette" -configuration Release -sdk iphoneos -destination "generic/platform=iOS" archive CODE_SIGNING_ALLOWED=NO`

Ou via GitHub Actions : onglet **Actions → Build calcul'ette IPA → Run workflow**
(runner macOS au choix ; l'IPA non signée est publiée en artifact du run).

## Version courante

- Marketing : **5.6.1**
- Build : **97**

## Nouveautés 5.6.1

- **Code d'accès** : suppression complète du blocage anti-brute-force (application, calculatrice leurre et coffre incognito). Un code erroné ouvre toujours la Calculatrice leurre ; celle-ci reste une calculette normale où taper le code d'accès puis « = » ouvre l'application.
- **Pornhub réparé** : Pornhub réapparaît dans l'Accueil, les Suggestions, la Recherche et les Shorties. Un masquage de Pornhub hérité des versions 5.4.0/5.5.0 (liste unique recopiée dans les quatre parties) est retiré une seule fois ; les autres sites masqués restent inchangés.

## Nouveautés 5.6.0

- **Quoi de neuf** : après chaque mise à jour, un écran présente les nouveautés de la version installée dans la langue choisie (33 langues). Il se marque comme vu à la fermeture et reste accessible dans Réglages › À propos › Quoi de neuf. Pour une future version : ajouter une entrée dans `Services/WhatsNew.swift` et ses traductions dans `Services/Localization.swift`.
- **Sauvegardes chiffrées** : aucune écriture en clair si le chiffrement échoue (liste des téléchargements, index des enregistrements).
- **Téléchargements et lecture** : téléchargements restaurés après le déverrouillage, fichiers partiels supprimés si annulation pendant l'assemblage, pré-tamponnage HLS avec le bon site partenaire, vitesse de lecture localisée, miniatures AVIF sans blocage.
- **Flux et sites partenaires** : Shorties sans boucle infinie si le jeton manque, pagination réparée (xHamster, Eporner, XVideos), filtres « straight » et « HD uniquement » fiabilisés, flux de compte chargés en parallèle, onglet « Tous » des profils trié par pertinence, cookies des sites partenaires conservés à la déconnexion de Pornhub.
- **Interface et divers** : plus de fuite de données de compte en incognito, badge « Hors ligne » des sites partenaires dans Suggestions, changement d'icône incognito sans réinitialiser Recherche/Shorties/Suggestions, playlists fiabilisées, vérification des mises à jour fiabilisée (source invalide, réponse HTTP, fichier IPA), traductions.

## Nouveautés 5.5.0

- **Réglages → Sites partenaires** : sous chaque site actif, un interrupteur par partie choisit s'il s'affiche dans l'**Accueil**, les **Suggestions**, la **Recherche** et, pour Pornhub uniquement, les **Shorties**. Un site masqué reste activé pour le compte, l'historique et les favoris. Au moins un site reste affiché dans l'Accueil, les Suggestions et la Recherche ; si Pornhub est masqué des Shorties, l'onglet affiche un message clair. Les masquages enregistrés en 5.4.0 sont repris automatiquement.
- **Résultats fusionnés par pertinence** : plus d'alternance ni d'égalité entre sites. L'Accueil, les Suggestions et la Recherche (vidéos et profils) mélangent tous les sites affichés et trient les résultats selon leur pertinence (correspondance du titre pour une recherche, rang dans le site, note, vues). Avec un seul site affiché, son ordre d'origine est conservé.
- **Correctif** : les textes des Réglages (explications « Autres sites » et « Sites inclus ») sont traduits dans les 33 langues.

## Nouveautés 5.4.0

- **Historique réparé** : une vidéo qui vient d'être lue reste toujours en tête de la liste. Les anciennes entrées sans date (versions précédentes) ne prennent plus la date du jour et ne passent plus devant la nouvelle lecture (cause du classement « au milieu »). Fusion local/compte stable, revoir une vidéo supprimée de l'historique la fait réapparaître (y compris ancien identifiant Pornhub), identifiants masqués conservés dans l'ordre.
- **Historique du compte** : la vue n'est envoyée à Pornhub que lorsqu'un flux est réellement disponible ; une extraction en échec n'ajoute plus la vidéo à l'historique du compte.
- **Sites partenaires** : un interrupteur devant chaque site connecté permet de l'afficher ou non dans l'Accueil, les Suggestions, la Recherche et les Shorties (Pornhub est le seul site à proposer des Shorties). Un site masqué reste activé pour le compte, l'historique et les favoris ; Pornhub peut être masqué dès qu'un autre site est affiché. L'Accueil, les Suggestions, la Recherche et les Shorties se rechargent immédiatement au changement.
- **Correctifs** : flux de l'Accueil, des Suggestions et de la Recherche mis à jour dès qu'un site est activé ou masqué ; bouton « Se reconnecter » de l'historique aux couleurs d'accent ; traductions des nouveaux textes dans les 33 langues.

## Nouveautés 5.3.0

- **Coffre incognito** : les vidéos s'affichent comme des cartes normales (miniature, titre, durée, logo du site et compte). Les métadonnées sont chiffrées avec le lien dans le coffre AES-256-GCM ; les anciens coffres « lien seul » sont enrichis automatiquement au déverrouillage.
- **Profils des sites partenaires** (ThisVid, xVideos, xHamster, RedTube, SpankBang, Eporner) : l'icône du compte, le nom, les statistiques et la liste complète des vidéos publiques s'affichent (pagination réparée, y compris pour xHamster et RedTube).
- **Historique de l'onglet Compte** : n'affiche que les vidéos des sites sur lesquels vous êtes connecté ; nouveau filtre par plateforme (« Toutes » + sites connectés) ; pagination, fusion local/compte, suppression et effacement fiabilisés.
- **Fiches vidéo** : miniature, durée et compte (avec icône) récupérés aussi pour les sites partenaires.

## Nouveautés 5.2.0

- **Logos réels des sites** : les badges de plateforme affichent le vrai logo de chaque site (Pornhub, ThisVid, xVideos, xHamster, RedTube, SpankBang, Eporner), intégré directement dans l'IPA (aucun chargement réseau).
- **Accueil** : le bandeau « Les plus vus » (doublon exact de « Top du jour ») est retiré ; l'Accueil affiche Tendances, Top du jour, Les mieux notées et Nouveautés du jour.
- **Recherche — lien vidéo** : bouton « Lien » pour coller le lien d'une vidéo (Pornhub, ThisVid, xVideos, xHamster, RedTube, SpankBang, Eporner) et l'ouvrir directement.
- **Recherche — filtre Plateforme** : les filtres proposent un choix de plateforme limité aux sites activés (Pornhub toujours en tête).
- **Recherche — fenêtre des filtres** : les filtres s'ouvrent dans une fenêtre entière, comme les fiches profil et vidéo, avec un bouton « Valider » en bas.

## Nouveautés 5.0.0

- **Multi-sites** : Pornhub reste le site principal ; d'autres sites (ThisVid, xVideos, xHamster, RedTube, SpankBang, Eporner) peuvent être activés dans **Réglages → Sites partenaires**. Un mix équitable et complet de tous les sites activés alimente l'Accueil, les Suggestions/Tendances, la Recherche (vidéos et profils) et l'onglet Compte.
- **Connexions par site** (dans le même sous-menu) : connexion native et connexion par navigateur (session par site, navigateur séparé en incognito). Connexion Pornhub durcie (plus de relogin automatique en boucle, backoff progressif, détection des limitations temporaires).
- **Badges de plateforme** : logo du site d'origine sur les miniatures, les profils, les fiches vidéo et profil, et en haut à gauche dans l'historique.
- **Compte partagé** : Favoris, Historique, Playlists et Abonnements réunissent tous les sites ; l'historique est fusionné par date de lecture la plus récente.
- **Recherche** : pagination réparée en suivant le lien « page suivante » réel du site ; scroll infini fiable en mode normal et incognito.
- **Incognito** : mêmes sites activés que le mode normal, sessions et navigateurs strictement séparés, aucun historique, log, cookie ou fichier temporaire (hors miniatures purgées à la sortie).

## Contenu

- `calcul-ette/` — code source Swift (UIKit natif)
- `calcul-ette.xcodeproj` — projet Xcode
- `.github/workflows/build.yml` — CI de build (workflow_dispatch)
- `.github/sim/` — scénarios de test simulateur
