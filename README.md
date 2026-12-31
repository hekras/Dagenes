# Dagenes

Dagenes er en app til dagbog, noter og opgaver på Mac, iPhone og iPad. Hver dag har sin egen Markdown-fil i en mappe, du selv vælger, så alt også kan bruges i andre apps som Obsidian, TextEdit eller Finder.

![Den samme dag i redigering (til venstre) og forhåndsvisning (til højre)](Assets/images/edit-and-preview.png)

## Hvad den kan

- **Kalender** med ugenumre, markeringer for indlæg og påmindelser, og et overblik over dagen, når du holder musen over den.
- **Markdown-editor** med formateret forhåndsvisning, formateringslinje, stavekontrol, automatisk gemning og indsatte billeder.
- **Opgaver og påmindelser** samlet fra alle dine filer, med forfaldsdatoer, prioriteter, status, delopgaver, gentagne opgaver og notifikationer.
- **Projekter** samlet ud fra `#project/…`-tags, med fremskridt og overskredne opgaver.
- **Skabeloner** til dage, projekter og evalueringer.
- **Tilbageblik:** På denne dag, ugentlige og månedlige evalueringer, og læsning af en uge, en måned eller et tag som én side.
- **Tags og søgning** i alle dine indlæg og noter.
- **Filpanel** til noter, billeder og PDF'er, med favoritter.
- **Tidslinje** (Gantt-diagram) over projekter, påmindelser og tidsrum.
- **Eksport** af en dag eller note som PDF, webside (HTML + CSS) eller ODT (på Mac).
- **iPhone og iPad:** stryg mellem dage, fotos fra Fotos og kameraet, og den samme dagbog via iCloud Drive.
- **Lås med Face ID / Touch ID**, en **widget**, **Siri**-genveje og søgning i **Spotlight**.
- **Kalender, sted og vejr** i dagsskabelonen.

## Brugervejledning

Den fulde vejledning, med billeder af alle funktioner, findes i **[Assets/README.md](Assets/README.md)**.

Billederne er lavet ud fra "Guide"-previews i `MyApp/GuideScreenshots.swift`.

## Byg din egen version

Du må gerne tage koden, bygge videre på den og sælge din version i App Store under din egen Apple Developer-konto. Se [Licens](#licens) for de regler, der følger med.

Du skal bruge Xcode og en Apple Developer-konto. Ret derefter disse ting, så de passer til din konto:

| Hvad | Hvor | Nuværende værdi |
| --- | --- | --- |
| Team | Xcode → target **Dagenes** og **DagenesWidgetExtension** → *Signing & Capabilities* | `U23734A8LN` |
| Bundle ID (app) | samme sted | `com.henryks.dagbog` |
| Bundle ID (widget) | samme sted, skal starte med appens bundle ID | `com.henryks.dagbog.DagenesWidget` |
| App Group | `Dagenes.entitlements`, `DagenesWidgetExtension.entitlements`, `MyApp/AgendaSnapshot.swift` og `DagenesWidget/AgendaSnapshot.swift` | `group.com.henryks.dagbog` |
| Appens navn | `INFOPLIST_KEY_CFBundleDisplayName` i begge targets | `Dagenes` |
| Ikon | `MyApp/Assets.xcassets/AppIcon.appiconset` | Dagenes-ikonet |

Slå også **WeatherKit** og **App Groups** til for dine App ID'er på [developer.apple.com](https://developer.apple.com/account/resources/identifiers/list). Vejret i dagsskabelonen bruger WeatherKit.

Tekster til App Store og et udkast til en privatlivspolitik ligger i `AppStore/`. Ret navn og kontaktoplysninger, før du bruger dem.

## Licens

Dagenes er fri software under **GNU General Public License v3** ([LICENSE](LICENSE)) med en ekstra tilladelse til distribution via App Store ([APPSTORE-EXCEPTION.md](APPSTORE-EXCEPTION.md)).

Kort fortalt:

- Du må bruge, ændre og sælge appen, også i App Store.
- Hvis du udgiver en ændret version, skal hele kildekoden være offentlig og gratis tilgængelig under samme licens, og appen eller dens App Store-side skal oplyse, hvor koden findes.
- Giv din version sit eget navn og ikon. Navnet "Dagenes" og ikonet følger ikke med licensen.

Copyright © 2026 Henryk Krasuski
