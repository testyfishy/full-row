# Where details come from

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
| [Wikipedia](https://en.wikipedia.org) | The same for everybody else's series, mostly older ones that shops have forgotten | None |
| [Anime News Network](https://www.animenewsnetwork.com/encyclopedia/) | A second opinion on those lists once a week. What is taken over from it says so, with a link | None |
| [Penguin Random House](https://www.penguinrandomhouse.com) and Google | Book covers by ISBN | None |
| [VIZ](https://www.viz.com) and [Hachette](https://www.hachettebookgroup.com) (Yen Press) | Their own books' covers by ISBN | None |
| [Google Books](https://developers.google.com/books) | Longer descriptions. Books are found without it | Your own, free, optional |
| [GameTDB](https://www.gametdb.com) | The box of each game for Switch, 3DS, DS, Wii, Wii U, GameCube and PlayStation 3. Is one missing? [Add it there](https://www.gametdb.com), and everybody gets it | None |
| [Libretro's thumbnails](https://github.com/libretro-thumbnails) | The boxes of other consoles | None |
| [Openverse](https://openverse.org) | Photos of consoles on Flickr, free to use, for colors and limited editions | None |
| [Seven Seas](https://sevenseasentertainment.com/release-dates/) and [Yen Press](https://yenpress.com/calendar) | What they are about to publish | None |
| [RanobeDB](https://ranobedb.org) | Light novels that are coming, from every publisher. Open data, under the [Open Database License](https://opendatacommons.org/licenses/odbl/) | None |
| [Is Game Key Card?](https://www.niakhera.es/isgamekeycard/) | Which Switch 2 games are on their card, and which cards are only a key, in each part of the world. One page, once a day | None |
| [Deku Deals](https://www.dekudeals.com/guides/about-game-key-card-games) | A second list of key cards. One page, once a day | None |
| [IGDB](https://www.igdb.com) | Game details, title search, their posters, and when they come out | Your own, free |
| [LaunchBox Games Database](https://gamesdb.launchbox-app.com) | The boxes of nearly every console, PlayStation 4 and 5 and Switch 2 included. One file, once a week | None |
| [Steam](https://steamcommunity.com/dev) | The games in your Steam library, added under PC | Your own, free, optional |

Add keys in the app's Settings or on the web page. They stay on your server in their own file and are not in the backups.

## How a game is recognised

A scan, a typed title and the regular check all ask the same place, `server/app/games.py`:

1. The name is compared without accents, punctuation, articles and editions, and with its numbers written one way, so "HD I.5" is "HD 1.5". The other names that IGDB lists for a game count as well.
2. The console has to be right. Two games of one name, such as a remake and its original, are never mixed up, and a cover that belongs to the other one is replaced.
3. When it isn't certain, nothing is guessed. The game is listed under **Needs a look** in the Library tab, with the name that comes closest.

Also listed there: a game that is here twice under two editions, and a shop's photo in the place of a cover. What nobody else can know, such as a game you sold or only have as a download, is up to you.

Is a cover still missing after that? It is looked for again every month, because IGDB and GameTDB keep growing.
