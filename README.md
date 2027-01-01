![Full Row](docs/images/banner.png)

# Full Row

See what you own, and what's missing. A catalog for your manga, books, games, consoles and cards, on your phone.

> [!IMPORTANT]
> **This project is vibe coded.** An AI, Claude, wrote the code, the tests and most of this page. I decide what it should do, and I use it every day for my own collection, but no person has checked the code line by line. Keep the server on your home network or a private one like Tailscale, and keep your own backups.

Free and open source. No ads, no subscription, no limit on how much you add.

<p align="center">
  <img src="docs/images/manga.png" width="24%" alt="A manga library as a wall of covers, with how many volumes are owned and missing">
  <img src="docs/images/series.png" width="24%" alt="One series, with a volume on the shopping list and one missing">
  <img src="docs/images/games.png" width="24%" alt="Games grouped by platform">
  <img src="docs/images/scan.png" width="24%" alt="Scanning barcodes one after another">
</p>

## Why this exists

I collect things, and the apps for keeping track of them wore me out. They show ads, or they ask for money. So I had an AI build me my own, and I'm sharing it because I can't be the only one.

## What it does

- **Scan it in.** Point the camera at a barcode, or at a Magic or Pokémon card.
- **Answer "do I have this one?" in the shop.** Your whole catalog is on the phone, so it works with no signal.
- **Show the gaps.** Volumes you're missing, new ones that came out, and announced ones with their dates. When a source gets it wrong, you correct it in the app.
- **Help you buy them.** A shopping list, a release calendar for your series or for everything new, and a reminder on the day if you want one. For games you pick the consoles, and whether only real boxes count. Switch 2 game-key cards can be left out.
- **Earn nothing from you.** The links to Amazon and Barnes & Noble are plain searches. There are no affiliate links, no ads and no kickbacks. Nobody gets a cent when you buy something.
- **Remember where you are.** What you've read, played or beaten, your own tags, and which shelf something is on.
- **Stay yours.** Everything is kept on your own server, backed up every night, and you can take it all out as a spreadsheet.

## What it doesn't do

- **It doesn't work on its own.** You need a computer at home that stays on and runs Docker. There is no hosted version. Without one, you can still look around the app in a sample collection.
- It doesn't show prices or what your collection is worth.
- It doesn't track what you've lent out, and there are no friends or feeds.
- It doesn't read Japanese cards yet.
- It has been used much less on Android than on iPhone.

## A closer look

<p align="center">
  <img src="docs/images/light.png" width="24%" alt="The same library in light mode">
  <img src="docs/images/releases.png" width="24%" alt="What is coming out, month by month">
  <img src="docs/images/consoles.png" width="24%" alt="Consoles, with photos">
  <img src="docs/images/magic.png" width="24%" alt="Magic cards, grouped by the deck they came in">
</p>
<p align="center">
  <img src="docs/images/duo.png" width="97%" alt="iPhone Duo, open: a series on the left and its summary on the right">
</p>

The collection in these pictures is made up.

## Get it

1. **Set up the server first.** It takes one computer with Docker. [Server guide](docs/server.md)
2. **Get the app.**
   - **Android:** download the APK from the [latest release](https://github.com/testyfishy/full-row/releases/latest) and open it on your phone
   - **iPhone:** on its way to the App Store. Until then, you can [build it yourself](docs/building.md)
3. **Open the app, type in your server's address, and start scanning.**

Most details and covers are found without any keys. For game covers and details, add your own free IGDB key in Settings. A free Google Books key is optional.

## Ideas and problems

[Open an issue](https://github.com/testyfishy/full-row/issues/new/choose). I'm always happy to add things people ask for, so tell me what's missing.

Please don't open a pull request on your own, it will be closed. Start with an issue, and we'll work it out there. [More about that](CONTRIBUTING.md)

## Inspired by

Libib and GAMEYE, for how good it feels to browse a collection. Cascade and Dex, for scanning cards. And these open source projects, which I learned from without copying code: [MangaCollector](https://github.com/Dim145/MangaCollector), [Shelf](https://github.com/dgahagan/shelf), [The Tin](https://github.com/the-tin-app/the_tin) and [more](docs/thanks.md). If one of them suits you better, use it.

## For developers

[Server guide](docs/server.md) · [Where details come from](docs/sources.md) · [Scanning cards](docs/cards.md) · [Building the app](docs/building.md) · [How the code is laid out](docs/development.md) · [Privacy](PRIVACY.md) · [Security](SECURITY.md) · [Changelog](CHANGELOG.md)

## License

[AGPL-3.0](LICENSE). Use it, change it, share it. If you share a changed version, or let others use one over a network, share its source too.

Magic: The Gathering is a trademark of Wizards of the Coast. Pokémon is a trademark of Nintendo, Creatures and GAME FREAK. This project is not made or endorsed by them.
