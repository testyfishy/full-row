# App Store listing

What the App Store page says, and the answers Apple asks for. Kept here so they change along with the app.

**Name:** Full Row: Collections

**Subtitle:** Books, games and cards you own

**Category:** Lifestyle. **Price:** Free

**Keywords:** manga,light novel,comics,library,catalog,barcode,scanner,video games,console,trading cards,self-hosted

**Support:** https://github.com/testyfishy/full-row/issues

**Privacy policy:** https://github.com/testyfishy/full-row/blob/main/PRIVACY.md

## Description

> Full Row needs a small server that you run yourself, on a computer at home with Docker. The setup guide is on GitHub. Without one, you can look around in a sample collection.
>
> Keep track of your manga, light novels, books, video games, consoles, and Magic and Pokémon cards. Scan a barcode or a card with the camera. See what you own, which volumes are missing, and what is coming out. Keep a shopping list and a release calendar. Links to stores are plain searches, and nobody earns anything from them.
>
> Your whole catalog is on the phone, so it works in a shop with no signal.
>
> Free and open source. No ads and no subscription. Your collection stays on your own server.
>
> It doesn't show prices, and it doesn't read Japanese cards yet.
>
> Magic: The Gathering is a trademark of Wizards of the Coast. Pokémon is a trademark of Nintendo, Creatures and GAME FREAK. This app is not made or endorsed by them.

## Notes for the reviewer

> Full Row shows a collection kept on a server that each person runs at home. We run no server and there are no accounts with us, so there is no sign-in to give you. The app has a sample collection instead.
>
> 1. Open the app. On the first screen, tap "Look around in a sample collection".
> 2. Open a library, a series and a volume. Mark it as read, add a copy, or put a missing volume on the shopping list.
> 3. Tap Scan and scan the barcode of any book. In the sample, the phone looks the number up at Open Library.
>
> The sample has no trading cards, because their list is downloaded from the person's own server. To leave the sample, open Settings and tap "Use your own server".
>
> The username and password are made on the person's own server and never reach us. Local network access is only used to reach that server.
>
> The source code is at github.com/testyfishy/full-row.

## Privacy answers

**Data Not Collected.** The app has no analytics, ads or crash reporting. It talks to the server the person runs, and in the sample collection to Open Library, with nothing but the book's number. See [Privacy](../PRIVACY.md).

## Encryption

The app only uses the encryption built into the phone: HTTPS, and the Keychain for its sign-in. `ITSAppUsesNonExemptEncryption` is set to false.

## Age rating

Nothing in the app calls for more than the lowest rating. It opens store pages in the browser, and has no browser inside.
