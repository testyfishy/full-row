"""Make covers uniform: the front of a book, seen straight on. Shops like to photograph special editions from the side."""
from PIL import Image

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


def straighten(img: Image.Image, corners: list[Point], ratio: float = 1.5) -> Image.Image:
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
        tops.append(next((y for y in range(h) if not blank(x, y)), h))
        bottoms.append(next((y for y in range(h - 1, -1, -1) if not blank(x, y)), 0))
    inside = [x for x in range(w) if bottoms[x] - tops[x] > h * .5]
    if len(inside) < w * .5 or inside[-1] - inside[0] + 1 != len(inside):
        return None
    first, last = inside[0], inside[-1]
    best = None
    for ridge in range(first + 12, last - 11):
        a, b = range(first + 3, ridge - 1), range(ridge + 2, last - 2)
        if len(a) < 8 or len(b) < 8:
            continue
        lines = [_line(r, [e[x] for x in r]) for r in (a, b) for e in (tops, bottoms)]
        off = sum(line[2] * len(r) for line, r in zip(lines, (a, a, b, b))) / (len(a) + len(b)) / 2
        if best is None or off < best[0]:
            best = off, ridge, lines
    if not best or best[0] > 1.6:
        return None
    _, ridge, (top_a, low_a, top_b, low_b) = best
    if not (top_a[0] < -.015 and low_a[0] > .015 and top_b[0] > .015 and low_b[0] < -.015):
        return None  # spreads toward the ridge, then closes
    left = ridge - first >= last - ridge
    start, end, top, low = (first, ridge, top_a, low_a) if left else (ridge, last, top_b, low_b)
    if (end - start) < .6 * (last - first) or max(top[2], low[2]) > 1.6:
        return None
    y = lambda line, x: line[0] * x + line[1]
    return [(px_ / w, py / h) for px_, py in ((start + 1, y(top, start) + 1), (end - 1, y(top, end) + 1), (end - 1, y(low, end) - 1), (start + 1, y(low, start) - 1))]


def flat(img: Image.Image, ratio: float = 1.5) -> Image.Image:
    corners = side_view(img)
    return straighten(img, corners, ratio) if corners else img
