# Contributing

Bug reports, fixes and ideas are welcome. For anything large, open an issue first so we can agree on the approach.

## What this project tries to be

- **Light.** One small container and few dependencies. Prefer a few clear lines to a new package.
- **Yours.** No accounts, tracking or paid features. Lookups go to public sources or use the person's own keys.
- **Dependable offline.** Anything that matters in a shop must work with no signal, and nothing done offline may be lost.

## Where things are

| Part | What it does |
| --- | --- |
| `server/app/main.py` | The API |
| `server/app/db.py` | Tables, kinds and default libraries |
| `server/app/lookup.py` | Turns a barcode, card number or title into details |
| `server/app/codes.py` | One form for every barcode and card number |
| `server/app/cards.py` | The list of every card, and reading lists from other apps |
| `server/app/keys.py` | API keys typed into Settings |
| `server/app/backup.py` | Backups and restore |
| `server/app/web/index.html` | The web page |
| `app/lib/state.dart` | The phone's copy of the catalog, sync, and work done offline |
| `app/lib/reader.dart` | Names a card from the text the camera sees |
| `app/lib/*.dart` | One file per screen |

## Running it

```sh
cd server
pip install -r requirements.txt pytest
python -m pytest
API_TOKEN=dev-key-0123456789 DATA_DIR=/tmp/library BACKUP_DIR=/tmp/backups uvicorn app.main:app --reload --port 8080
```

```sh
cd app
flutter analyze && flutter test
dart format -l 150 lib test
```

Please add a test for anything you fix. Do not include real cover or card images in the repository.

## License of contributions

Contributions are licensed under the AGPL-3.0, like the rest of the project. You also allow the maintainer to include them in official builds of this app on the App Store and Google Play, whose terms add their own restrictions.
