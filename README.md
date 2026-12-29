# Personal Library

Scan, browse and track a collection of manga, light novels, books, games, consoles and trading cards. It runs on your own computer, with an app for iPhone and Android. There is no account, subscription or item limit.

![Libraries, games, cards and a series on a phone](docs/images/phone.png)

## What it does

- **Scan barcodes** on books and games, one after another. Volumes file themselves under their series.
- **Answer "do I own this?"** in a shop. The phone keeps the whole catalog, so it works with no signal.
- **Add Magic: The Gathering and Pokémon cards** by set and number, with finish, condition and quantity.
- **Show the gaps** in a series, and what you have read, played or beaten.
- **Catch duplicates**, and note whether a second copy was on purpose.
- **Set up your own libraries.** Name them, order them, and choose which scans go where.
- **Back itself up** every night to one small file.

The server is one container that uses under 100 MB of memory. Changes made offline are sent when the phone reconnects.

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

Open `http://127.0.0.1:8080` on that machine and enter the access key.

## Reach it from your phone

The server only listens on its own machine. [Tailscale](https://tailscale.com) is the simplest way to reach it from anywhere without opening it to the internet:

```sh
tailscale serve --bg --https=8480 http://127.0.0.1:8080
```

It prints an address like `https://server.your-tailnet.ts.net:8480`. Enter that and your access key in the app. A reverse proxy with HTTPS works too.

## Get the app

There is no public download yet. [Build it yourself](docs/building.md) for iPhone or Android. The Android version builds, but has not been tried on many phones.

## Where details come from

| Source | Used for | Key |
| --- | --- | --- |
| [Open Library](https://openlibrary.org) | Books | None |
| [openBD](https://openbd.jp) | Japanese books | None |
| [UPCitemdb](https://www.upcitemdb.com) | Game barcodes, 100 a day | None |
| [Scryfall](https://scryfall.com) | Magic cards | None |
| [TCGdex](https://tcgdex.dev) | Pokémon cards | None |
| [Google Books](https://developers.google.com/books) | Better matches for books and manga | Your own, free |
| [IGDB](https://www.igdb.com) | Game covers, details and title search | Your own, free |

Add keys in the app's Settings or on the web page. They stay on your server in their own file and are not in the backups.

## Backups

Each backup is checked after it is made. Daily backups are kept for two weeks, weekly ones for eight more, then monthly ones for a year. The backup folder is on the same machine, so copy it somewhere else as well.

To restore one:

```sh
docker compose stop
docker compose run --rm library python -m app.backup restore library-2026-12-28_010000.zip
docker compose start
```

The catalog you had before is kept beside it in the data folder.

## Updating

```sh
git pull && docker compose up -d --build
```

## What's next

- Reading card names with the camera
- Importing from Libib, GAMEYE and other apps
- Lending: who has what, and since when

Ideas and fixes are welcome. Start with [CONTRIBUTING.md](CONTRIBUTING.md).

## License

Copyright © 2026 testyfishy and contributors. Licensed under the [GNU Affero General Public License v3.0](LICENSE). You may use, change and share this. If you share a changed version, or let others use one over a network, you must offer them its source under the same license.

Magic: The Gathering is a trademark of Wizards of the Coast. Pokémon is a trademark of Nintendo, Creatures and GAME FREAK. This project is not made or endorsed by them, or by any of the services above.
