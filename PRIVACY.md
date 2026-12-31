# Privacy

This app has no ads, no tracking, no analytics and no account with us. We run no server for it, and nothing about you or your collection is sent to us.

## Where your things are

- Your catalog, covers and sign-in are on the server you run yourself.
- Your phone keeps a copy of the catalog so it works with no signal. Its sign-in is kept in the iPhone's Keychain or Android's protected storage. Signing the phone out deletes the copy.
- API keys you type in stay on your server.

## What goes to others

To find details and covers, your server sends a barcode, an ISBN, a card number or a title to the public sources listed in [where details come from](docs/sources.md). They see the address of your server's internet connection, as any website does. The phone gets everything from your server.

The sample collection in the app has no server behind it. If you scan a barcode there, the phone itself asks [Open Library](https://openlibrary.org) about that number.

On Android, barcodes and card text are read by Google's ML Kit, which is built into the app. The pictures stay on the phone, but ML Kit may send Google technical details about how it is running. On iPhone, Apple's own system does the reading.

If you choose to open a store from the shopping list, your browser opens that store with the title.

## What the app asks for

- **Camera and photos:** to scan barcodes and cards, and to take a photo for a cover. Barcodes and cards are read on the phone, and those pictures are not saved or sent. A picture you choose as a cover goes to your server.
- **Face ID, Touch ID or fingerprint:** only if you turn on the lock.
- **Notifications:** only if you turn on release reminders. The phone sends them to itself.
- **Local network:** to reach a server in your home.

A problem log is off unless the person running the server turns it on. It stays on that server and is deleted after 30 days.

## Questions

Open an issue in this repository. For a security problem, see [SECURITY.md](SECURITY.md).
