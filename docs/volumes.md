# Lists of volumes

Once a week your server works out which volumes of each series are out or announced. It asks the publisher first, then Wikipedia, then Google Books, and then somebody who had no part in the answer, to hold the two against each other. The sources are in [their own list](sources.md).

Free sources get things wrong, so you have the last word.

## Setting one straight

In the app, open a series and touch the button beside its summary. It is yellow when something doesn't add up. Every list that needs a look is also under Settings, Matches. On the web page, choose Volume lists.

| What is wrong | What to do |
| --- | --- |
| Another source lists more | Add them, or leave them out |
| Nobody knows the series, or it stops too early | Set the last volume that is out. Volumes sold by title and not by number count too: a series of five books ends at 5 |
| It lists a book that doesn't exist, such as an ebook or a guide | Touch that volume, then "There is no such book" |
| A date or cover is missing or wrong | Touch that volume and type its barcode. Your server finds the rest |
| The series has ended | Say so, and nothing after the last volume shows again |

What you say goes before every source and is in the backups. If you set the last volume and the series goes on, volumes that come out after that day still show. "Undo everything I set here" goes back to the sources.

## Without the app

```sh
docker compose exec library python -m app.lists
docker compose exec library python -m app.lists right "Kekkaishi"
docker compose exec library python -m app.lists set "Kekkaishi" '{"last": 35, "ended": true}'
```

The first lists what needs a look. `right` says that a series is as it should be. `set` changes the parts you name and keeps the rest. Add the library's name at the end when two libraries have the series.

| Part | Meaning |
| --- | --- |
| `last` | The last volume that is out, or `null` |
| `ended` | `true` when no more will come |
| `never` | Numbers with no real book, such as `[7]`. This replaces the ones from before |
| `own` | What you know about single volumes: `{"4": {"released": "2026-02-10", "isbn": "9781974762118"}}`. This replaces the ones from before |
