# calcul'ette — dépôt de build

Projet Xcode de l'application iOS **calcul'ette** (client natif, iOS 15+).

## Compilation

`xcodebuild -project calcul-ette.xcodeproj -scheme "calcul-ette" -configuration Release -sdk iphoneos -destination "generic/platform=iOS" archive CODE_SIGNING_ALLOWED=NO`

Ou via GitHub Actions : onglet **Actions → Build calcul'ette IPA → Run workflow**
(runner macOS au choix ; l'IPA non signée est publiée en artifact du run).

## Version courante

- Marketing : **4.6.17**
- Build : **79**

## Contenu

- `calcul-ette/` — code source Swift (UIKit natif)
- `calcul-ette.xcodeproj` — projet Xcode
- `.github/workflows/build.yml` — CI de build (workflow_dispatch)
- `.github/sim/` — scénarios de test simulateur
