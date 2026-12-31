# calcul'ette 5.0.0 — Socle multi-sites (phase A)

Ce document décrit tout ce que la phase B (interface) doit utiliser. Tout le code du
socle est dans `calcul-ette/Services/Platforms/` (+ `Views/PlatformBadgeView.swift`,
+ modifications de `ModernAPIService`, `HtmlParserService`, `AccountSession`,
`IncognitoManager`, `SearchViewController`, `Models/Video.swift`).

## 1. Plateformes

`PlatformID` (Codable, Hashable) : `pornhub`, `thisvid`, `xvideos`, `xhamster`,
`redtube`, `spankbang`, `eporner`.

Propriétés utiles : `displayName`, `monogram`, `brandColor`, `host`, `baseURL`,
`isPrimary` (Pornhub), `supportsNativeLogin` (Pornhub seulement), `supportsBrowserLogin`
(tous), `supportsProfiles` (Pornhub seulement pour l'instant), `supportsRemoteFavorites`,
`supportsRemoteHistory`, `supportsRemoteSubscriptions` (Pornhub seulement).

`PlatformRegistry.shared` :
- `allPlatforms` : les 7 sites dans l'ordre d'affichage ;
- `enabledPlatforms` : Pornhub toujours en premier + sites cochés (si option activée) ;
- `extraPlatforms` : sites hors Pornhub actuellement activés ;
- `isEnabled(_:)`, `provider(for:)`, `enabledProviders`.

Réglages (`AppSettings`, extension dans `Platform.swift`) :
- `multiSiteEnabled: Bool` (clé `v50.multiSiteEnabled`, défaut `false` → seule Pornhub) ;
- `enabledPlatforms: [String]` (clé `v50.enabledPlatforms`, ids bruts cochés) ;
- `isPlatformEnabled(_:)`, `setPlatform(_:enabled:)` ;
- notification `.platformSettingsDidChange` + `.didUpdateAppSettings` à chaque changement
  (les sessions de pagination sont réinitialisées automatiquement).

## 2. Modèles

`Video.platform: PlatformID` (défaut `.pornhub`, décodage rétrocompatible) et
`ProfileResult.platform: PlatformID` (idem). Identifiants globaux : `video.globalID`
(`"<plateforme>:<id>"`), `profile.globalID`. `Video.platformVideo(platform:id:title:duration:views:rating:thumb:pageURL:uploader:)`
pour construire une vidéo d'un autre site. `video.url` pointe vers la page du site.

⚠️ Phase B : les stockages locaux indexent encore par `videoID` seul (UserBookmarks,
PlaybackPositionStore, OfflineDownloads, etc.) → migrer sur `globalID` pour éviter les
collisions entre sites (les anciennes entrées sans `platform` décodent en `.pornhub`).

## 3. Providers

`PlatformProvider` (async) :
- `searchVideos(query:filters:page:nextURL:) async throws -> PlatformPage<Video>`
  (`nextURL` = lien « page suivante » renvoyé par la page précédente) ;
- `profileVideos(profile:page:)`, `searchProfiles(query:kind:page:)`,
  `popularProfiles(kind:page:)`, `recommendations(mode:page:)` ;
- `fetchStreams(video:) async throws -> [StreamOption]` (`url`, `quality`, `kind` `.hls`/`.mp4`, `headers` Referer/Origin) ;
- `videoDetail(id:platformURL:)` (optionnel), `loginNative(identifier:password:)`,
  `logout()`, `isConnected()`, `favoriteVideos(page:)`, `watchedHistory(page:)`,
  `subscriptionProfiles(page:)`, `playlists(page:)`.
Implémentations par défaut : profils → page vide, flux → erreur, login natif → message
« utilisez la connexion par navigateur » (sauf Pornhub).

### Capacités vérifiées (sandbox, 31/12/2026)

| Site | Recherche paginée | Flux vérifié | Notes |
|---|---|---|---|
| Pornhub | HTML `?search=&page=` + `<link rel="next">` (30/41/42 cartes, pages 1/2/3 distinctes) | HLS/mp4 via `resolveStream` | Compte natif + navigateur, profils, favoris/historique/abonnements/playlists |
| ThisVid | `/search/?q=...` puis `/search/2/?q=...` (liens de page, 36/page) | extraction KVS (`video_url`, `video_alt_url`, mp4/m3u8) | **403 nginx depuis la sandbox** : structure HTML vérifiée via `r.jina.ai` ; lecture à confirmer sur iPhone. Connexion navigateur seulement |
| xVideos | `/?k=...&p=N` (27/page, p1/p2 distinctes) | mp4 360p/240p + HLS (`setVideoUrlHigh`/`setVideoHls`, 206 vérifiés) | navigateur seulement |
| xHamster | `/search/<q>?page=N` via JSON `videoThumbProps` (46/page, p1/p2 distinctes) ; `/best?page=N`, `/?page=N` | HLS m3u8 (206 vérifié) | navigateur seulement |
| RedTube | API `api.redtube.com/?data=redtube.Videos.searchVideos&output=json&search=&page=N` (20/page, p1/p2 distinctes ; recherche vide OK) | page → `mediaDefinition` → `/media/hls` ou `/media/mp4` → JSON (HLS 206 vérifié) | navigateur seulement |
| SpankBang | `/s/<q>/` puis `/s/<q>/<N>/` (64/page, p1/p2 distinctes) ; `/new/`, `/trending_videos/` (+ `/<N>/`) | HLS m3u8 (200 vérifié) | navigateur seulement |
| Eporner | API `eporner.com/api/v2/video/search/?query=&per_page=20&page=N&format=json` (20/page, p1/p2 distinctes ; `order=top-weekly/top-daily/top-rated/latest`) | `contentUrl`/`data-vid` → `gvideo.eporner.com/...mp4` + `/dload/` | **CDN 403/timeout depuis la sandbox** : extraction vérifiée sur le HTML, lecture à confirmer sur iPhone. Navigateur seulement |

Profils (`searchProfiles`, `popularProfiles`) : seuls Pornhub en fournit pour l'instant
(les autres retournent une page vide). `supportsProfiles` le reflète.

## 4. Agrégateur multi-sites

`MultiSourceService.shared` (actor → appels `await`) :
- `searchVideos(query:filters:page:) async -> MultiSourcePage<Video>` : mix équitable
  round-robin de tous les sites activés (Pornhub + sites cochés), pages complétées au
  fur et à mesure, dédoublonnage par `globalID`, un site en échec ne bloque pas les autres.
- `recommendations(mode:page:) async -> MultiSourcePage<Video>` (Accueil / Suggestions /
  Tendances ; modes `.forYou/.trending/.topDay/.mostViewed/.topRated/.recent`).
- `searchProfiles(query:kind:page:)`, `popularProfiles(kind:page:)`.
- `profileVideos(profile:page:)` (plateforme du profil uniquement).
- `favoriteVideos(page:)`, `historyVideos(page:)`, `subscriptionProfiles(page:)`,
  `playlists(page:)` : agrègent tous les sites activés (Pornhub + autres).
- `fetchStreams(video:) async -> [StreamOption]` : flux de la bonne plateforme.
- `resetAllSessions()` : oubli des sessions de pagination (déjà appelé sur changement de
  sites et sur bascule incognito via `IncognitoManager.purgePrivateArtifacts`).

`MultiSourcePage<Item>` : `items`, `hasMore`. Passer `page = 1` pour (re)démarrer une
recherche, puis 2, 3… pour la suite (le service garde les curseurs par requête).
Les appels sont à faire hors thread principal (`Task { ... await ... ; await MainActor.run { ... } }`).

## 5. Sessions, connexions, incognito

`PlatformSessionStore.shared` :
- `isConnected(_:)`, `username(for:)`, `loginMethod(for:)` ;
- `markConnected(platform:username:method:)` (hors Pornhub ; sans effet en incognito) ;
- `logout(platform:)` (Pornhub → `AccountSession.logout()`) ;
- `saveCredentials(platform:identifier:password:)` / `credentials(for:)` (Keychain,
  jamais en incognito) ;
- `storeBrowserCookies(platform:cookies:)` : après connexion WKWebView, transmet les
  cookies. Normal → persistés (Keychain) + injectés dans `HTTPCookieStorage` ; incognito
  → mémoire seulement. Pour Pornhub, le flux navigateur existant
  (`WebLoginViewController` + `AccountSession.adoptWebLoginSession`) reste la référence ;
- `clearIncognitoSessions()` : purge tout l'incognito (appelé par `IncognitoManager`).

`PlatformHTTPClient.shared` : client HTTP commun (UA iPhone réel, throttling doux par
site, session éphémère sans cookies ni cache disque en incognito, `URLSession.shared`
en normal). Les providers l'utilisent déjà. Ne pas l'appeler directement pour Pornhub.

`AccountSession` (V5.0.0) : plus aucune re-tentative automatique de login (un seul POST
par action utilisateur, single-flight), backoff exponentiel persistant du relogin
silencieux (15 min / 1 h / 6 h / 24 h), détection de restriction : 403/429 ou message de
limitation → `isTemporarilyRestricted` (20 min, 30 min pour 429), `restrictionRemainingMinutes`,
`notePossibleRestriction(status:)`. `ensureFreshCookies()` et
`captureCurrentHTTPCookies()` sont dédebouncés (4 s / 3 s).

## 6. Badges de plateforme

- `PlatformBadgeView(platform:size:)` (UIView, Auto Layout, 20 pt par défaut) : pastille
  arrondie couleur de marque + monogramme, lisible clair/sombre, VoiceOver « Pornhub », etc.
- `PlatformBadgeRenderer.image(for:size:)` → UIImage mise en cache (pour les cellules,
  les coins de miniatures, l'historique). À poser en haut à gauche des miniatures.

## 7. Pagination de la recherche (Pornhub)

`SearchViewController` utilise maintenant `ModernAPIService.searchVideosPage(query:filters:page:explicitURL:)`
qui extrait `<link rel="next" href="...">` de la page HTML et rejoue exactement ce lien
pour la page suivante (`requestNextURL` dans le contrôleur, remis à zéro à chaque
nouvelle recherche / reset / incognito). Fin de liste quand le site ne fournit plus de
lien « next » (`hasMore == false`). Repli automatique sur l'API webmasters si la page
HTML est illisible. Le pied de liste « Charger plus », le seuil de scroll et `willDisplay`
sont conservés. La recherche « Comptes » reste paginée par numéro de page.

## 8. À faire en phase B (rappel de la demande propriétaire)

1. Réglages → sous-menu « Sources » : interrupteur « Autres sites » (`multiSiteEnabled`),
   liste des sites avec interrupteurs (`setPlatform`), et pour chaque site la connexion
   native (Pornhub : formulaire existant) ET la connexion par navigateur (WKWebView,
   domaine du site ; en incognito : `WKWebsiteDataStore.nonPersistent()` distinct,
   jamais partagé avec le normal), bouton Se déconnecter (`logout`). Uniquement dans les
   Réglages. Afficher l'état « Temporairement limité (X min) » si `AccountSession.shared.isTemporarilyRestricted`.
2. Accueil, Suggestions/Tendances, Recherche (vidéos et profils), profils populaires :
   remplacer les appels Pornhub seuls par `MultiSourceService` (mix équitable de tous les
   sites activés) quand `AppSettings.shared.multiSiteEnabled` (ou plusieurs sites actifs).
   Conserver le comportement actuel quand seule Pornhub est active.
3. Badge de plateforme (`PlatformBadgeView` / `PlatformBadgeRenderer`) en haut à gauche
   des miniatures vidéo et sur les cartes de profils, fiches vidéo et fiches profil
   (partout où vidéos/profils sont affichés).
4. Fiche vidéo : lire les vidéos des autres sites via `MultiSourceService.shared.fetchStreams(video:)`
   (mp4 : AVPlayer direct avec en-têtes éventuels ; HLS : `AVURLAsset` avec en-têtes via
   `AVURLAssetHTTPHeaderFieldsKey` ou le loader existant `NativeMediaResourceLoader`
   adapté aux en-têtes par flux ; en incognito : aucun cache disque, session éphémère).
   Ne pas utiliser `NativeVideoPlayerViewController` HLS proxy (HLSCacheProxy est
   désactivé en incognito et prévu pour Pornhub) sans vérifier les en-têtes.
5. Fiche profil : `profileVideos(profile:page:)` via `MultiSourceService` (Pornhub seulement
   pour l'instant) ; bouton « Voir en incognito » existant à conserver.
6. Onglet Compte : Favoris, Historique, Playlists, Abonnements partagés entre plateformes
   (`MultiSourceService.favoriteVideos/historyVideos/playlists/subscriptionProfiles` +
   stockages locaux pour les sites sans compte). Historique fusionné par date de lecture
   la plus récente avec badge du site en haut à gauche de la miniature (`UserBookmarks`
   local + historique distant Pornhub). En incognito : aucun historique, aucun log.
7. Incognito : mêmes sites actifs que le mode normal, mais sessions/cookies/navigateur
   séparés (`PlatformHTTPClient` + `PlatformSessionStore` gèrent déjà les cookies ;
   pour le navigateur utiliser un data store non persistant recréé à chaque ouverture et
   ne jamais appeler `markConnected`/`saveCredentials` en incognito). `clearIncognitoSessions()`
   est déjà appelé à chaque bascule par `IncognitoManager.purgePrivateArtifacts()`.
8. Version 5.0.0 / build 89 dans le pbxproj (les nouveaux fichiers sont déjà ajoutés :
   12 fichiers dans Services/Platforms + Views/PlatformBadgeView.swift), README,
   traductions des nouveaux libellés dans les 33 tables, CI verte, IPA.
