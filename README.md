# calcul'ette — dépôt de build

Projet Xcode de l'application iOS **calcul'ette** (client natif, iOS 15+).

## Compilation

`xcodebuild -project calcul-ette.xcodeproj -scheme "calcul-ette" -configuration Release -sdk iphoneos -destination "generic/platform=iOS" archive CODE_SIGNING_ALLOWED=NO`

Ou via GitHub Actions : onglet **Actions → Build calcul'ette IPA → Run workflow**
(runner macOS au choix ; l'IPA non signée est publiée en artifact du run).

## Version courante

- Marketing : **5.1.0**
- Build : **91**

## Nouveautés 5.1.0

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
