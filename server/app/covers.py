"""Make covers uniform: the front of a book, seen straight on. Shops like to photograph special editions from the side."""
from PIL import Image, ImageChops, ImageOps

Point = tuple[float, float]


def _solve(rows: list[list[float]]) -> list[float]:
    """Gauss-Jordan elimination on rows of coefficients that end in the answer."""
    n = len(rows)
    for i in range(n):
        best = max(range(i, n), key=lambda r: abs(rows[r][i]))
        rows[i], rows[best] = rows[best], rows[i]
        if abs(rows[i][i]) < 1e-9:
            raise ValueError("corners in a line")
        rows[i] = [v / rows[i][i] for v in rows[i]]
        for r in range(n):
            if r != i:
                k = rows[r][i]
                rows[r] = [a - k * b for a, b in zip(rows[r], rows[i])]
    return [r[-1] for r in rows]


def straighten(img: Image.Image, corners: list[Point], ratio: float = 1.48) -> Image.Image:
    """The part of the picture between four corners, as if seen from the front. Corners run clockwise from the top left, as shares of
    the width and height. A side view is narrower than the real cover, so the shape comes from `ratio`, height over width."""
    at = [(x * img.width, y * img.height) for x, y in corners]
    height = round(max(abs(at[3][1] - at[0][1]), abs(at[2][1] - at[1][1])))
    height = max(60, min(height, 1440))
    width = round(height / ratio)
    rows = []
    for (x, y), (u, v) in zip([(0, 0), (width, 0), (width, height), (0, height)], at):
        rows += [[x, y, 1, 0, 0, 0, -u * x, -u * y, u], [0, 0, 0, x, y, 1, -v * x, -v * y, v]]
    return img.transform((width, height), Image.Transform.PERSPECTIVE, _solve(rows), Image.Resampling.BICUBIC)


def _line(xs: range, ys: list[int]) -> tuple[float, float, float]:
    """The straight line through some points: slope, start, and how far the points are from it on average."""
    n, mx, my = len(xs), sum(xs) / len(xs), sum(ys) / len(ys)
    slope = sum((x - mx) * (y - my) for x, y in zip(xs, ys)) / (sum((x - mx) ** 2 for x in xs) or 1)
    start = my - slope * mx
    return slope, start, sum(abs(y - slope * x - start) for x, y in zip(xs, ys)) / n


def side_view(img: Image.Image) -> list[Point] | None:
    """The corners of the front, if this is a book photographed from the side on a white background.
    Its outline then has straight edges that spread toward the nearest corner of the book and close again after it.
    Anything less certain is None, since a flat cover must never be bent."""
    w = 240
    h = round(img.height * w / img.width)
    if not 200 <= h <= 600:
        return None
    px = img.convert("RGB").resize((w, h), Image.Resampling.BOX).load()
    blank = lambda x, y: min(px[x, y]) >= 222 and max(px[x, y]) - min(px[x, y]) <= 14
    tops, bottoms = [], []
    for x in range(w):
        tops.append(next((y for y in range(2, h - 2) if not blank(x, y)), h))  # the outermost lines are often a frame
        bottoms.append(next((y for y in range(h - 3, 1, -1) if not blank(x, y)), 0))
    inside = [x for x in range(2, w - 2) if bottoms[x] - tops[x] > h * .5]
    if len(inside) < w * .5 or inside[-1] - inside[0] + 1 != len(inside):
        return None
    first, last = inside[0], inside[-1]
    height = lambda x: bottoms[x] - tops[x]
    peak = max(map(height, inside))
    near = [x for x in inside if height(x) >= peak - 1]  # the corner of the book nearest to the camera
    y = lambda line, x: line[0] * x + line[1]
    best = None
    for start, end, side in ((first, near[-1], range(near[-1] + 3, last - 2)), (near[0], last, range(first + 3, near[0] - 2))):
        if end - start < .6 * (last - first) or len(side) < 8:
            continue
        run = range(start + 3, end - 2)
        top, low = _line(run, [tops[x] for x in run]), _line(run, [bottoms[x] for x in run])
        lean = 1 if start == first else -1  # which way the front opens
        spread = min(-top[0] * lean, low[0] * lean)
        drop = peak - sum(map(height, side)) / len(side)
        if spread > .015 and max(top[2], low[2]) < 1.3 and drop > h * .015 and (best is None or end - start > best[0]):
            corners = (start + 1, y(top, start) + 1), (end - 1, y(top, end) + 1), (end - 1, y(low, end) - 1), (start + 1, y(low, start) - 1)
            best = end - start, [(x / w, v / h) for x, v in corners]
    return best and best[1]


def flat(img: Image.Image, ratio: float = 1.48) -> Image.Image:
    corners = side_view(img)
    return straighten(img, corners, ratio) if corners else img


def _tops(img: Image.Image) -> list[int]:
    """How bright the brightest parts are, for red, green and blue."""
    small = img.convert("RGB").resize((96, 144), Image.Resampling.BOX)
    out = []
    for band in small.split():
        counts, left, v = band.histogram(), 96 * 144 * .007, 255
        while v and (left := left - counts[v]) > 0:
            v -= 1
        out.append(v)
    return out


def fault(img: Image.Image) -> str:
    """What is wrong with a picture as a cover: 'page' (no color anywhere, so probably a page from inside), 'dark' (a dim scan),
    'small' (blurry on a good screen), or ''. A few real covers look like that too, so this is a reason to look for a better one, no more."""
    raw = img.convert("RGB").resize((48, 72), Image.Resampling.BOX).tobytes()
    px = list(zip(raw[::3], raw[1::3], raw[2::3]))
    tint = [sorted(p[a] - p[1] for p in px)[len(px) // 2] for a in (0, 2)]  # old paper is yellow all over
    if sum(max(abs(p[0] - p[1] - tint[0]), abs(p[2] - p[1] - tint[1])) > 26 for p in px) < .015 * len(px):
        return "page"
    if max(_tops(img)) < 200:
        return "dark"
    return "small" if img.width < 200 else ""


def brighten(img: Image.Image) -> Image.Image:
    """A dim scan with its white made white again. Art that is dark on purpose has some light in it, and is left alone."""
    tops = [max(t, 1) for t in _tops(img)]
    if max(tops) >= 178:
        return img
    least = min(250 / t for t in tops)
    gains = [min(250 / t, least * 1.25, 2.4) for t in tops]  # the paper loses its tint, but not a cover its color
    return Image.merge("RGB", [band.point([min(255, round(v * g)) for v in range(256)]) for band, g in zip(img.convert("RGB").split(), gains)])


WIDE = (640, 480)  # consoles and card sets lie down, where covers stand up


def _backdrop(top: tuple, bottom: tuple) -> Image.Image:
    shade = Image.linear_gradient("L").resize(WIDE)
    return Image.composite(Image.new("RGB", WIDE, bottom), Image.new("RGB", WIDE, top), shade)


def tile(img: Image.Image, dark=False) -> Image.Image:
    """A console or a logo as a tile. One cut out, or shot on white, is set on a soft backdrop so that all of them match. A photo fills it."""
    if img.mode == "P" or "transparency" in img.info:
        img = img.convert("RGBA")
    if img.mode != "RGBA" or img.getchannel("A").getextrema()[0] > 250:
        img = img.convert("RGB")
        w, h = img.size
        white = all(min(img.getpixel(p)) > 246 for p in ((2, 2), (w - 3, 2), (2, h - 3), (w - 3, h - 3)))
        if not white:
            return ImageOps.fit(img, WIDE, Image.Resampling.LANCZOS)
        box = ImageChops.invert(img.convert("L")).point(lambda v: 255 if v > 10 else 0).getbbox()
    else:
        white, box = False, img.getchannel("A").point(lambda v: 255 if v > 16 else 0).getbbox()
    if box:
        img = img.crop(box)
    img = ImageOps.contain(img, (round(WIDE[0] * .84), round(WIDE[1] * (.6 if dark else .78))), Image.Resampling.LANCZOS)
    if dark:
        pixels = [p for p in img.convert("RGBA").resize((24, 24), Image.Resampling.BOX).get_flattened_data() if p[3] > 128 and max(p[:3]) - min(p[:3]) > 40]
        mean = [sum(p[k] for p in pixels) / len(pixels) for k in range(3)] if pixels else (70, 90, 150)
        back = _backdrop(tuple(round(v * .42) for v in mean), tuple(round(v * .14) for v in mean))
    else:
        back = _backdrop((228, 232, 238), (168, 176, 188))
    at = ((WIDE[0] - img.width) // 2, (WIDE[1] - img.height) // 2)
    if white:  # what is white in the photo takes the color of the backdrop
        under = back.crop((*at, at[0] + img.width, at[1] + img.height))
        back.paste(ImageChops.multiply(under, img), at)
    else:
        back.paste(img, at, img)
    return back


def trim(img: Image.Image) -> Image.Image:
    """A picture without the white bars a shop adds to make it square. Only bars that end in a straight edge go: white that belongs to the cover stays."""
    gray = img.convert("L")
    w, h = gray.size
    for lying in (True, False):
        if not lying:
            gray = gray.transpose(Image.Transpose.ROTATE_90)
        long, across = gray.size[1], gray.size[0]
        px = gray.resize((60, long), Image.Resampling.BOX).load()
        white = lambda y: all(px[x, y] >= 247 for x in range(60))
        first = next((y for y in range(long) if not white(y)), 0)
        last = next((y for y in range(long - 1, -1, -1) if not white(y)), long - 1)
        edge = lambda y: sum(px[x, y] < 235 for x in range(60)) >= 54
        if min(first, long - 1 - last) > long * .05 and last - first > long * .2 and edge(min(first + 2, last)) and edge(max(last - 2, first)):
            first, last = first + 2, last - 1
            return img.crop((0, first, w, last) if lying else (w - last, 0, w - first, h))
    return img


CARDS = ((198, 0, 17), (111, 190, 70))  # Nintendo eShop's red, for a game that was never boxed, and Yen Press' green "Cover to come"


def stand_in(img) -> bool:
    """A plain card in the place of a cover: one known color all around, and little else."""
    small = img.convert("RGB").resize((40, 60))
    for card in CARDS:
        same = lambda x, y: all(abs(a - b) < 24 for a, b in zip(small.getpixel((x, y)), card))
        if all(same(x, y) for x in (1, 38) for y in (20, 40, 58)) and sum(same(x, y) for x in range(40) for y in range(60)) > 1200:
            return True
    return False
