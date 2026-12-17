# Musicians – kartnycklar och kontroll av iOS-bygget

## Före bygge

Använd tre skilda klientnycklar. En klientnyckel går att läsa ur appen eller webbtrafiken. Begränsa därför varje nyckel både till rätt app och till dess Maps-API i Google Cloud. Skicka aldrig servernyckeln för Places eller Geocoding till en klient. Firebase-konfigurationen är separat.

| Plattform | Bygginställning | Begränsningar |
|---|---|---|
| iOS | Sätt `MUSICIANS_MAPS_IOS_KEY` i den Git-ignorerade filen `ios/Flutter/Maps.local.xcconfig` eller som privat Xcode-bygginställning på Runner. | Maps SDK for iOS och bundle-ID `com.musiciansonly.musicians` |
| Android | Sätt `MUSICIANS_MAPS_ANDROID_KEY` i miljön eller i användarens `~/.gradle/gradle.properties`. | Maps SDK for Android och paketet `com.musiciansonly.musicians` med rätt certifikats SHA-1. Kontrollera certifikatet för den distribuerade appen. Projektet använder ännu debug-signering lokalt även i release. |
| Webb | Sätt `MUSICIANS_MAPS_WEB_KEY` som GitHub Actions-hemlighet tillgänglig för byggjobbet före push till main. | Maps JavaScript API och webbplatsen `https://drakblod.github.io/*` om detta är det godkända ursprunget. Kontrollera eventuell egen domän. Sökvägen skickas inte alltid till Google. |

För iOS ska raden i den lokala filen vara `MUSICIANS_MAPS_IOS_KEY = <nyckel>` med det riktiga värdet i stället för platshållaren. Lägg aldrig upp filen. Testa med en separat begränsad utvecklingsnyckel om det behövs.

För lokal webb, sätt en utvecklingsnyckel med lokalt begränsad referrer i processmiljön och kör `python tool/configure_web_maps.py` före `flutter run -d chrome` eller `flutter build web`. Kör om kommandot vid nyckelbyte. Den genererade `web/maps_config.js` är ignorerad av Git men blir offentlig i webbbygget. Publicera aldrig ett testbygge. Pages avbryter om nyckeln saknas eller om filen inte följer med.

Verifiera att kartplattor, rätt nål och eventets adress fungerar per plattform. Bekräfta användning i Maps-mätvärden. Behåll den gamla nyckeln under övergången för redan installerade klienter. Bedöm äldre versioner, inför uppdateringskrav vid behov och avveckla nyckeln först efter separat beslut. Att ta bort värdet ur källkoden tar inte bort det ur Git-historiken.

## På Mac

1. Kontrollera att rätt lokala ändringar är överförda. Använd en aktuell stabil Flutter med stöd för FlutterImplicitEngineDelegate (3.41 eller senare rekommenderas). Pages använder en separat Flutter-version. Kör `flutter doctor -v`, `flutter pub get` och installera poddar i ios. Granska eventuell ändring i låsfilerna.
2. Öppna `ios/Runner.xcworkspace`. Kontrollera team, bundle-ID, pushkapacitet, APNs-konfiguration, iOS-mål och signering. Kontrollera att bygget stoppar om iOS-nyckeln saknas. Prova sedan med rätt nyckel.
3. Bygg på fysisk enhet. Prova kallstart, återgång från bakgrund, återstart efter avbruten anslutning, inloggning och kartvisning. Kontrollera namnet Musicians och att en profil som laddar aldrig visar någon annans namn. Testa på iPad om den fortfarande stöds.
4. Använd endast testkonton och isolerad testmiljö för skrivningar. Testa notisöppning med appen stängd, i bakgrunden och i förgrunden. Kontrollera rätt vy, rensning av levererade notiser och de fyra medföljande ljuden. Testa kamera, bildbibliotek, mikrofon och plats med både godkänd och nekad behörighet i de flöden som använder dem.
5. Kontrollera distributionsarkivets Info.plist, versions- och byggnummer, signering, faktiska aps-environment, minsta iOS-version och integritetsrapport för app och SDK:er. Validera arkivet innan uppladdning. Kontrollera godkänd integritetspolicy, PRIVACY_POLICY_URL och App Privacy separat inför App Review.

[Flutter om UIScene](https://docs.flutter.dev/release/breaking-changes/uiscenedelegate) · [Google Maps nyckelbegränsningar](https://developers.google.com/maps/api-security-best-practices)
