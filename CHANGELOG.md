# Changelog

## 1.13.0

- Set a series' list of volumes straight yourself. The new button on a series says how many there are, adds one that is missing, leaves out one that isn't a real book, and tells your server that a series has ended. What you say goes before every source, and stays
- When two sources don't agree on a series, or none knows it, that button turns yellow, and Matches in Settings lists it with a question you can answer with one touch
- Touch a missing volume to correct just that one: its date, its barcode, or that there is no such book
- The web page has the same, with one table of every series: what you have, what is missing, what is coming, and who says so
- Ask every source again for one series, right away
- What comes from Anime News Network says so, with a link
- Hold down anything, anywhere: a game, a volume, a whole series, a card, a console or a library. A menu opens with Select first, then tags, shelf, cover, moving it, and marking it as sold. For a game, one tap each says what it is and what you have of it
- Say what you have of each game: sealed, box with game and booklets, box and game, or just the game. Filter by it, or show it on the covers
- Each game's cover says what it comes on, at the bottom left: PHY for a disc or cartridge, KEY for a Switch 2 game-key card, DIGI for a download or a code in a box. +C is a collector's edition
- Sold something? Mark it as sold, traded, given away or lost, with the day and a note. It leaves your library and its counts, and stays on a list of its own, from where it can come back. Scan one later and the app says you had it before
- Games show the front of their real box on the shelf, in its real shape, for the very console they are for, and their poster in the preview. Choose the other way around, or the same for both, in the view menu or in Settings. Where nobody has scanned the box, the poster stands in. A free key for TheGamesDB adds the boxes of newer consoles
- Change the cover of a game, and you choose whether it is the box or the poster. What you pick stays
- The shopping list can be covers, cards or compact lines, in the size you like, from the button at the top right. Tick several to mark them as ordered at once
- Sharper covers for volumes you don't have yet, from the publisher itself where it can. A cover that was missing, or that was only a stand-in before the book came out, is looked for again by itself
- The preview opens beside the list on an unfolded phone held upright too, not only sideways
- Drag the notch between the list and the preview to share the screen as you like, touch it twice for even halves, and lock it in the view menu. Upright and sideways each keep their own
- A new page in Settings, Layout, shows a plain drawing of your screen. Pull at it to change the size of covers, the space between them, tags, text, bars, tabs, letters and the preview. It counts once you save, for each screen of a folding phone by itself, and one button brings the default back
- On a folding phone the back button is at the right with the tabs, where your thumb reaches it, and no longer at the top left. There is a switch for it in Settings, for any phone
- Releases, for what you choose: every new manga and light novel in English or only your series, and new games for the consoles you pick. For games, only boxed ones or downloads too. For Switch 2, full game cards only if you like: a game-key card then never shows up, and one nobody is sure about is kept apart. The button is at the top right
- What you pre-ordered is marked and steps back, so a tap does nothing. Hold it to take that back. Everything else opens the same sheet: your list, pre-ordered, Amazon, or Barnes & Noble for books
- Games and new series can be on the shopping list too
- Links to stores are plain searches. Nobody earns anything from them
- With the preview open, tap the same thing again or an empty spot to close it
- Consoles in a special color or edition no longer get a photo of the plain one. You can choose from shop photos and Flickr too

## 1.12.1, server only

- Older series show all the volumes that came out. Google doesn't know many of them, and the search gave up after two it couldn't find. Your server now also reads Wikipedia's lists, found by the barcode of a volume you own
- When a source is too busy to answer, your server asks again the next day. Until now it took half an answer for the whole one, and kept it for a week
- Volumes that are only sold as ebooks, guide books and volumes that were announced and never made no longer count as missing
- Every week, each series' list is compared with a source that had no part in making it, Anime News Network or else Wikipedia. A list that stops early, loses a volume or that nobody can confirm is noted, for whoever looks after the server
- Some Wikipedia pages number a series as in Japan. Their numbers are now held against the title of the English book first
- Volumes Kodansha sells only as a file no longer count as out when a shop lists them like a book, and a book with a known publisher goes before one without
- "Vol. 18+1" counts as the one after 18, and series with a very short name are searched for with their author and publisher

## 1.12.0

- A new name, Full Row, and a new icon. Your catalog, its folder and the server's address stay as they are. The container has the new name, so if you ran it before, stop the old one once with `docker compose -p personal-library down` and then update as usual
- A sample collection, to look around in without a server. Choose it on the first screen. Scan a book there and it is looked up for real, and everything is as it was when the app closes
- Two changes made at the same moment can no longer get in each other's way when the phone saves its copy

## 1.11.0

- Volumes that came out later are found for many more series. Your server now asks Yen Press, Seven Seas and Kodansha first, by the barcode of a volume you own, and shops only after that. It checks again as soon as you add a volume
- A first volume that doesn't say it is one gets its number from the publisher, so the ones after it can show
- Games are grouped by platform, each under a heading that stays while you scroll. Touch it to jump to another platform. The order you choose, such as newest first, holds inside each one
- Each game's cover has a small tag for its platform, always in the same corner. It can be turned off
- Consoles have photos, from Wikimedia Commons, with their name below. Pick another photo or take your own
- Cards are grouped by the deck they came in, or by set, each with its own picture: a set's logo, or the art of its best card
- Decks bought ready to play are recognised by their cards. Add one yourself by name, and its cards come with it, with nothing to scan
- Each library keeps its own order
- The letters along the edge work within a platform too, and the sort menu says when they don't show
- The shopping list and the releases show the cover of the volume itself. One that has no cover yet shows none
- On iPhone Duo, open and upright, the bar sits beside the clock, so every page gains a row
- Guides, lore books and other books about games go with the art books

## 1.10.0

- Matches, in Settings: check a library, and your server compares every book and game with the sources, fills in what is missing and replaces bad covers. What it isn't sure about is listed, to settle one by one. New items are checked by themselves
- Bad covers are recognised: none at all, a page from inside the book, a dim scan, or one too small to look sharp. Dim scans with nothing better are made bright again
- Covers from VIZ and Yen Press's own pictures, and game covers for special editions
- Missing volumes have one color everywhere, a yellow that stands out on any art. A series shows how many are missing at the top right of its cover, and how many there are at the bottom right. Each can be turned off
- On a phone that folds, covers and cards have a size for the outer screen and another for the inner one
- A series with one volume opens like any other
- A series without a cover for its first volume shows the first cover it has
- Shopping list: touch a missing or upcoming volume to put it on a list, mark it as ordered, or find it at Amazon or Barnes & Noble. Works with no signal, and scanning the book takes it off
- Releases: every announced volume of your series, as a list or a month. If you want, the phone reminds you the day one comes out
- Box sets: one barcode, and each volume inside shows in its series, marked as part of the box
- Hold something to select it, tick more, then edit, move, tag, shelve or delete them together
- Tags of your own, to filter by, and shelves with names, to see what is where. A new volume goes to the shelf its series is on
- The whole collection as a spreadsheet, from the app, the web page, and with each backup

## 1.9.0

- Change just the cover of something: pick another edition's, use a photo, or straighten the one it has by dragging its corners
- A book photographed from the side is turned to face the front by itself, so covers look alike
- On a large screen the library fills it. Open a series and its summary shows beside it, then the book you touch, and all of it closes when you leave. Settings can keep the preview there always, or never
- The inside of a series has its own view, order and size, apart from the library's
- A slider for the size of covers and cards, and a Detailed view with more facts in the same space
- New and upcoming volumes: your server checks each series once a week, and shows what came out after your last volume and what is announced
- Letters along the edge of a long list: touch one or slide along them to get there, with the letter shown large beside your finger. Numbers come first and symbols last
- Lists come back to the spot you left
- The count on a cover takes its color from the art behind it, so it can always be read
- Settings are grouped into how it looks, your collection, and your server
- Sharper covers where a source has a larger one

## 1.8.0

- Books are found without an API key through Google Books, Open Library and the Library of Congress, so special editions and new releases turn up too
- A barcode nobody knows is no longer added. Match it by name, check what it found, and only then does it go in
- Scan something you own to open it. If it was taken for the wrong thing, find the right match from its menu. Copies, dates and notes stay
- If a source leaves out the volume number, another fills it in, or the app asks
- The scan list is still there when you come back from looking at an item. Scans made offline that need an answer wait in it, with a dot on Scan
- On iPhone Duo, the tabs sit at the bottom of the side strip, clear of the clock and camera
- The key screens list each step, with the addresses to copy, such as the redirect URL that Twitch asks for

## 1.7.1

- A book goes to the library that holds the rest of its series, or nearly everything from its publisher, when the lookup only says "book"
- Adding a copy of something you own asks first, and says how many you have
- One line for each barcode in the scan list. Holding a book in view too long no longer lists it again as already owned
- The scan list says which library something was added to
- With the problem log on, each barcode scanned leaves a line saying what it was taken for

## 1.7.0

- Scanning asks instead of guessing. If you own that volume under another barcode, tap Same one and the right barcode, publisher and cover replace the wrong ones
- Asks before adding a book from abroad. For a collection in other languages, turn this off in Settings, Scanning
- Two sources check every book. If they disagree about what it is, the app says so
- Match an unknown barcode to something you already have
- Reads the short barcodes on small boxes, and catches mistyped ones, with no signal too
- Every book is checked once against its barcode in the background, and mismatches go to the problem log

**Updating:** update the server before the app.

## 1.6.0

- Settings has a short first page and a page for each topic
- Defaults for sorting, view and filters, for the tabs, and for the screen the app opens to
- The Progress tab is off until you turn it on
- Libraries are added and changed in Settings only

## 1.5.0

- The library screen has one bar instead of three rows. Its title picks the library, and the Library tab leads back to all of them
- One button sorts, switches between cards, covers only and a compact list, and filters. The bar says when a filter is on, with a reset beside it
- Small differences in spelling no longer split a series, such as a missing space, "The" at the end, or the original title beside the English one
- Covers for most books without an API key
- Scanning a volume you own under another barcode says so first

## 1.4.1

- With `TAILSCALE_OWNER` set, you create your sign-in from your own Tailscale devices without the recovery key

## 1.4.0

- A real sign-in: a username and password, with each device signed in on its own
- A new device also needs a yes from one that is already signed in, by tapping the number it shows
- A list of signed-in devices, to sign any of them out
- A pause after five wrong passwords
- An optional Face ID, Touch ID or passcode lock for the app

**Updating:** the access key no longer opens the library by itself. Open the app or the web page, create your sign-in with that key once, and keep it as the recovery key.

## 1.3.0

- An optional problem log, kept on your own server, for finding out later what went wrong. Off unless you turn it on

## 1.2.0

A separate review looked for ways to break or lose things. What it found is fixed.

- Adding a stack can no longer double it or lose it, whether you tap twice, lose the connection or close the app
- Cards the server can't take come back to the list with the reason
- A stopped server behind a proxy counts as offline, and one failing change no longer holds up the rest
- An older offline change never overwrites a newer one, and automatic lookups never overwrite what you typed
- Imports check that the name matches the set and number, and read "Lightly Played" correctly
- The card reader asks more often instead of guessing, and reads upside-down cards
- The server checks the access key before reading a request, limits its size, and fetches pictures only from public addresses
- The access key is no longer part of picture addresses on the web page. The app refuses plain http outside your own network
- Failed or old backups are shown, and unfinished files are cleaned up

## 1.1.0

- Scan Magic and Pokémon cards with the camera, read on the phone
- A scan list to fix printings, finishes and counts, then add everything at once
- Import card lists from other apps, in the app or on the web page
- Progress for each card set, with the missing cards
- Find any card by name with no signal

## 1.0.0

First release.

- Catalog for manga, light novels, art books, books, games, consoles, Magic: The Gathering and Pokémon cards
- Barcode scanning, and cards by set and number
- Your own libraries, reading and playing status, conditions, copies and duplicates
- Full catalog on the phone, with changes made offline sent later
- Nightly backups with one-command restore
- iPhone and Android app, and a web page
