# Personal Library

Scan, browse and track a collection of manga, light novels, books, games, consoles and trading cards. It runs on your own computer, with an app for iPhone and Android. There is no account, subscription or item limit.

![Libraries, games, cards and a series on a phone](docs/images/phone.png)

## What it does

- **Scan barcodes** on books and games, one after another. Volumes file themselves under their series. When a barcode is doubtful, such as an edition from abroad or a volume you own under another one, it asks first. A barcode nobody knows is not added until you find it by name.
- **Answer "do I own this?"** in a shop. The phone keeps the whole catalog, so it works with no signal.
- **See what is missing.** Gaps in a series, volumes that came out since your last one, and announced ones with their dates.
- **Buy what is missing.** A shopping list that works in the store, links to the shops you choose, and a calendar of what is coming out, with reminders if you want them.
- **Box sets** count as the volumes inside them.
- **Tags, named shelves, and changing many things at once.**
- **Covers that match.** A book photographed from the side is turned to face the front. Any cover can be swapped, photographed or straightened by hand.
- **A check for each library.** Your server compares every book and game with the sources, puts right what is certain, and lists the rest for you.
- **Scan Magic: The Gathering and Pokémon cards** with the camera, one after another. The phone reads each card itself, with no signal needed, then adds the whole stack at once.
- **Bring in lists** exported from other card apps.
- **Show the gaps** in a series or card set, and what you have read, played or beaten.
- **Catch duplicates**, and note whether a second copy was on purpose.
- **Set up your own libraries.** Name them, order them, and choose which scans go where.
- **Back itself up** every night to one small file.

The server is one container that uses about 100 MB of memory. Changes made offline are sent when the phone reconnects.

![The web page on a computer](docs/images/web.png)

## Start the server

You need a machine with Docker.

```sh
git clone https://github.com/testyfishy/personal-library
cd personal-library
cp .env.example .env
openssl rand -hex 12        # paste the result into .env as API_TOKEN
mkdir -p data backups && sudo chown -R 1000:1000 data backups
docker compose up -d --build
```

Open `http://127.0.0.1:8080` on that machine and create your sign-in. It asks for `API_TOKEN` once, to prove the server is yours. If you use Tailscale and put your login in `TAILSCALE_OWNER`, your own devices skip that. Keep that value: it is the recovery key if you forget your password.

## Reach it from your phone

The server only listens on its own machine. [Tailscale](https://tailscale.com) is the simplest way to reach it from anywhere without opening it to the internet:

```sh
tailscale serve --bg --https=8480 http://127.0.0.1:8080
```

It prints an address like `https://server.your-tailnet.ts.net:8480`. Enter that in the app, then sign in. A reverse proxy with HTTPS works too.

## Get the app

There is no public download yet. [Build it yourself](docs/building.md) for iPhone or Android. The Android version builds, but has not been tried on many phones.

## Where details come from

| Source | Used for | Key |
| --- | --- | --- |
| [Google Books](https://books.google.com), [Open Library](https://openlibrary.org) and the [Library of Congress](https://www.loc.gov) | Books, special editions included | None |
| [openBD](https://openbd.jp) | Japanese books | None |
| [UPCitemdb](https://www.upcitemdb.com) | Game barcodes, and books nobody else knows, 100 a day | None |
| [Scryfall](https://scryfall.com) | Magic cards | None |
| [TCGdex](https://tcgdex.dev) | Pokémon cards and the logos of their sets | None |
| [MTGJSON](https://mtgjson.com) | What is in each Magic deck sold ready to play | None |
| [Wikimedia Commons](https://commons.wikimedia.org) | Photos of consoles, free to use, most of them by Evan Amos | None |
| [Yen Press](https://yenpress.com), [Seven Seas](https://sevenseasentertainment.com) and [Kodansha](https://kodansha.us) | Which volumes of a series are out or announced | None |
| [Penguin Random House](https://www.penguinrandomhouse.com) and Google | Book covers by ISBN | None |
| [VIZ](https://www.viz.com) and [Hachette](https://www.hachettebookgroup.com) (Yen Press) | Their own books' covers by ISBN | None |
| [Google Books](https://developers.google.com/books) | Longer descriptions. Books are found without it | Your own, free, optional |
| [IGDB](https://www.igdb.com) | Game covers, details and title search | Your own, free |

Add keys in the app's Settings or on the web page. They stay on your server in their own file and are not in the backups.

## Scanning cards

Open a card library, then Scan. Fill the outline with one card and wait for the buzz, then lay the next one down.

- The name picks the card. The set code and number at the bottom pick the printing. If those can't be read, the app asks you instead of guessing.
- Tap the finish under a card to change it, and + for more copies of the same card. On newer Magic cards, foil is read from the star printed beside the set code.
- If a whole stack is from one set, pick it under Set. That helps with old cards that have no number.
- Stamped promos and reprints from The List carry the same set and number as the regular card, so change those by hand.

Reading happens on the phone. No picture is saved or sent. Your server keeps the list of cards current by downloading it once a week, about 60 MB, and the phone keeps a 1 MB copy.

Lists can be pasted in the app, or chosen as a file on the web page. Files with columns for name, set, number and quantity work, and so do lines like `4 Sol Ring (FIC) 358 *F*`.

## Signing in

- One username and password. Each device signs in once and stays signed in until you sign it out, or until it goes unused for 180 days.
- After the first device, a new one also needs a yes: it shows a number, and you tap the same number on a device that is already signed in. Keep the app or the web page open there; it asks by itself.
- Five wrong passwords stop new sign-ins for 15 minutes. Devices that are already signed in keep working.
- Lost a phone? Sign it out under Settings, then Devices and password, or on the web page under Server and backups. It deletes its copy of the catalog the next time it is online.
- Forgot the password, or no other device at hand? Choose "Forgot password" and use the recovery key. Every other device is signed out.
- The app can also ask for Face ID, Touch ID or your passcode when it opens. Turn that on in Settings.

To sign every device out from the server itself:

```sh
docker compose exec library python -m app.signin sign-out-all
```

To forget the password and create a new sign-in, without touching the catalog: `docker compose exec library python -m app.signin start-over`

## Backups

Each backup is checked after it is made. Daily backups are kept for two weeks, weekly ones for eight more, then monthly ones for a year. The backup folder is on the same machine, so copy it somewhere else as well. Copy the whole folder: covers are kept beside the zip files, in `covers`, so they aren't stored again every day.

The app and the web page warn you if the last backup failed or is more than two days old.

To restore one:

```sh
docker compose stop
docker compose run --rm library python -m app.backup restore library-2026-12-28_010000.zip
docker compose start
```

The catalog you had before is kept beside it in the data folder. Sign-ins and API keys are not in these backups, so on a new machine you create them again.

To make one right away: `docker compose exec library python -m app.backup now`

## Problem log

Off unless you turn it on. Set `PROBLEM_LOG=on` in `.env` and the app quietly notes errors, lost connections and what the card camera read, including the cards you corrected. It sends them to your server when it can. No pictures are kept, nothing goes anywhere else, it isn't in the backups, and it is deleted after 30 days. To read it, with repeats grouped and the most urgent first:

```sh
docker compose exec library python -m app.problems
```

## Updating

```sh
git pull && docker compose up -d --build
```

## What's next

- Japanese cards
- Importing from Libib and GAMEYE

Ideas are welcome, as [an issue](https://github.com/testyfishy/personal-library/issues/new/choose). Please don't open pull requests. [Why, and what helps](CONTRIBUTING.md).

## Thanks

Personal Library is its own code, but it learned from people who built similar things. No code was copied from these projects. If one of them fits you better, use it.

**Open source projects**

- [MangaCollector](https://github.com/Dim145/MangaCollector): keeping the whole catalog on the phone, and queuing changes made offline
- [Shelf](https://github.com/dgahagan/shelf): one small container for many kinds of things, and how it lays out its guides and security notes
- [The Tin](https://github.com/the-tin-app/the_tin): resting the camera when no card is in view, and testing a card reader on real photos
- [Zukan](https://github.com/FoxOps/zukan), [mybibli](https://github.com/guycorbaz/mybibli), [DVinyl](https://github.com/Kyonew/DVinyl), [Koillection](https://github.com/benjaminjonard/koillection), [VGC Shelf](https://github.com/mstrlargo/vgc-shelf), [Vaultisse](https://github.com/AlbertAmat/vaultisse), [Tankobon](https://github.com/alessandrojean/tankobon) and [MTGScan](https://github.com/fortierq/mtgscan): worth a look for cards, books, music and games

**Apps whose way of working shaped this one:** Libib, GAMEYE, Cascade and Dex.

**Writing:** [How I built an on-device trading card scanner with Apple Vision](https://hackernoon.com/how-i-built-an-on-device-trading-card-scanner-with-apple-vision), for the rule to ask when unsure instead of guessing.

**Built with** [Flutter](https://flutter.dev), [mobile_scanner](https://pub.dev/packages/mobile_scanner), [text_sight](https://pub.dev/packages/text_sight), [local_auth](https://pub.dev/packages/local_auth), [FastAPI](https://fastapi.tiangolo.com), [Pillow](https://python-pillow.github.io) and [SQLite](https://sqlite.org). The licenses of everything inside the phone app are in its Settings, under Licenses.

## License

Copyright © 2026 testyfishy and contributors. Licensed under the [GNU Affero General Public License v3.0](LICENSE). You may use, change and share this. If you share a changed version, or let others use one over a network, you must offer them its source under the same license.

Magic: The Gathering is a trademark of Wizards of the Coast. Pokémon is a trademark of Nintendo, Creatures and GAME FREAK. This project is not made or endorsed by them, or by any of the services above.
