"""The whole collection as a spreadsheet that opens anywhere."""
import csv
import io

COLUMNS = {
    "Library": "l.name", "Title": "i.title", "Series or set": "i.series", "Volume": "i.volume", "Number": "i.number", "Finish": "i.finish",
    "Author or developer": "i.creators", "Publisher": "i.publisher", "Platform": "i.platform", "Released": "i.released",
    "Barcode": "(SELECT group_concat(code,' ') FROM barcodes b WHERE b.item_id=i.id AND code NOT LIKE '%:%')",
    "Status": "i.status", "Rating": "i.rating", "Started": "i.started_on", "Finished": "i.finished_on",
    "Added": "(SELECT min(acquired_on) FROM copies c WHERE c.item_id=i.id)", "Copies": "(SELECT count(*) FROM copies c WHERE c.item_id=i.id)",
    "Condition": "(SELECT group_concat(DISTINCT completeness) FROM copies c WHERE c.item_id=i.id AND completeness<>'')",
    "Comes on": "(SELECT group_concat(DISTINCT media) FROM copies c WHERE c.item_id=i.id AND media<>'')",
    "Collector's edition": "(SELECT CASE WHEN max(collector)=1 THEN 'yes' ELSE '' END FROM copies c WHERE c.item_id=i.id)",
    "Shelf": "(SELECT group_concat(DISTINCT location) FROM copies c WHERE c.item_id=i.id AND location<>'')",
    "Tags": "i.labels", "Box set": "CASE WHEN i.holds<>'' THEN 'Holds volumes '||i.holds ELSE coalesce((SELECT title FROM items p WHERE p.id=i.box),'') END",
    "Notes": "i.notes"}


def cell(name: str, value) -> str:
    if value is None:
        return ""
    if isinstance(value, float):
        return f"{value:g}"
    text = str(value)
    if name == "Barcode" and text.isdigit():
        return f'="{text}"'  # as a number, a spreadsheet would round it and drop the zeros in front
    return "'" + text if text.startswith(("=", "+", "-", "@", "\t", "\r")) else text  # a title must never run as a formula


def write(con, library_id="") -> str:
    out = io.StringIO()
    sheet = csv.writer(out)
    sheet.writerow(COLUMNS)
    for r in con.execute(f"""SELECT {','.join(COLUMNS.values())} FROM items i JOIN libraries l ON l.id=i.library_id WHERE ?1='' OR l.id=?1
                             ORDER BY l.position, coalesce(nullif(i.series,''),i.title) COLLATE NOCASE, i.volume, i.title COLLATE NOCASE""", (library_id,)):
        sheet.writerow([cell(n, v) for n, v in zip(COLUMNS, r)])
    return "\ufeff" + out.getvalue()  # the mark tells Excel that it holds accents
