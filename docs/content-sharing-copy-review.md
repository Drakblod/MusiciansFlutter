# Kort information vid uppladdning och delning

## Band Room → Files

Visa texten i Files intill uppladdningsknappen, före kategorival och filväljare. Använd samma text för noter, ljud och övriga filer.

> Ladda bara upp filer som du har rätt att dela. Filerna delas med bandmedlemmar som har åtkomst till Band Room.

Båda RTDB-regelvarianterna kräver en medlemsrad i det aktuella bandet för att läsa fillistan. Tillåtna statusar är `active`, `on_hold` och `temporarily_off`. Äldre medlemsrader utan status omfattas. När appen öppnar filen via `storageMedia` kontrollerar servern den aktuella medlemsraden igen. Servern nekar även motstridiga `Status`- och `status`-värden. Gäster som endast bjudits in till ett event och medlemmar i andra band får ingen filåtkomst av det skälet. Hanteraren kräver inloggning och använder skyddade filreferenser för bandfiler. [RTDB-regler](../database.rules.json) · [Övergångsregler](../database.transitional.rules.json) · [Filhanteraren](../firebase_functions/storage_media.js) · [Storage-regler](../storage.rules)

## Övriga vyer

| Vy | Vad användaren behöver veta | När texten bör visas | Textförslag |
| --- | --- | --- | --- |
| Edit Profile → Profile Picture | Profilbilden visas på profilen. Själva filen kan öppnas via sin länk. | Intill **Upload Profile Picture** eller **Change Profile Picture** | ”Välj en bild du har rätt att använda. Den visas på din profil och kan nås via sin länk.” |
| Edit Profile → Audio Track | Ljudet kan spelas från profilen och kan nås via sin länk. | Intill **Upload Audio Track**, innan filvalet | ”Ladda bara upp ljud du har rätt att dela. Spåret kan spelas från din profil och via sin länk.” |
| Edit Profile → About, Collab Bio, Spotify och YouTube | Beskrivningar och sparade länkar visas för inloggade användare som öppnar profilen. | Vid beskrivningsfälten och länkarna, före **Save** | ”Inloggade användare kan se texten och länkarna på din profil. Dela bara sådant du vill visa där.” |
| Create Band och Edit Band → About och Description | Bandets beskrivning visas i bandkatalogen. | En rad intill beskrivningsfältet när bandprofilen sparas | ”Beskrivningen visas för inloggade användare som öppnar bandets profil.” |
| Marketplace → Create Listing | Annonsen kan läsas av inloggade användare. Bildfilerna kan öppnas via sina länkar. | Intill bildväljaren före publicering | ”Använd bilder du har rätt att dela. Annonsen visas i Marketplace och bilderna kan nås via sina länkar.” |
| Event Calendar → Create Public Event | Eventets plats och beskrivning visas för inloggade kalenderbesökare. Omslagsbilden kan öppnas via sin länk. | Intill omslagsväljaren eller före **Publish Event** | ”Plats och beskrivning visas i Event Calendar. Använd en omslagsbild du har rätt att dela.” |
| Collabs → Create Session | Sessionens plats och beskrivning visas för inloggade användare som hittar sessionen. | Intill **Description** före publicering | ”Plats och beskrivning visas i Collabs. Ta bara med uppgifter du vill dela där.” |
| Find Musician → Publish Request | **Search All** lägger ut förfrågan i Find Gigs. **Favorites List** begränsar den till den valda mottagarkretsen. Förfrågningens adress är synlig där adressen ingår. | Precis över publiceringsknappen. Texten följer vald mottagarkrets. | **Search All** ”Förfrågan och dess plats visas i Find Gigs.” **Favorites List** ”Förfrågan delas med de favoriter du har valt.” |
| Band Room → Create Event | Eventuppgifter delas med bandets behöriga medlemmar och de gäster som bjuds in till eventet. | Intill gästdelen före publicering | ”Tider, platser och beskrivningar delas med dem som har åtkomst till eventet, inklusive inbjudna gäster.” |
| Band Room → News och bandchatt | Mottagarkretsen är bandmedlemmar med tillgång till respektive bandvy. | Vid första publiceringen eller när en ny tråd startas | ”Det du skriver här kan läsas av bandmedlemmar som har åtkomst till den här vyn.” |
| Messages → direkt- och gruppchatt | Meddelanden är tillgängliga för trådens deltagare. Bandgrupper har även ett krav på aktuell bandåtkomst. | Vid första meddelandet i en ny tråd | ”Deltagarna i den här konversationen kan läsa det du skickar.” |
| Map View → Upload Pin / Audio | När kartpubliceringen är tillgänglig kan en publicerad nål visas för inloggade kartanvändare och det kopplade ljudet nås via länken. | Före publicering av nål eller ljud. Inventerad för kartpubliceringens befintliga flöde. | ”Den publicerade nålen visas på kartan. Ladda bara upp ljud du har rätt att dela.” |

Publika profilfält kontrollerades mot katalogprojektionerna. Kataloger, ansökningar, event, annonser och konversationer kontrollerades mot läsreglerna. Mediefilers åtkomst kontrollerades separat i Storage-reglerna och `storageMedia`. [Katalogprojektioner](../firebase_functions/catalogue_projections.js) · [Läsregler](../database.rules.json) · [Storage-regler](../storage.rules)
