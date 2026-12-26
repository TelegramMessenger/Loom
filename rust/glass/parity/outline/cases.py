import math
import random
import struct

RNG = random.Random(0xC01A55)
RECT = (0, 0, 4, 4)
SQUARE = [(1, 1), (3, 1), (3, 3), (1, 3)]
VERB_SIZES = (2, 2, 4, 6, 0)


def bits64(value: float) -> int:
    return struct.unpack("<Q", struct.pack("<d", value))[0]


def bits32(value: float) -> int:
    return struct.unpack("<I", struct.pack("<f", value))[0]


def ring_case(
    rings: list[list[tuple[float, float]]],
    rect: tuple[float, ...] = RECT,
    scale: float = 1.0,
    size: tuple[int, int] = (8, 8),
) -> None:
    values = [0, *size, bits64(scale), *map(bits64, rect), len(rings)]
    for ring in rings:
        values.append(len(ring))
        for point in ring:
            values.extend(map(bits64, point))
    print(*values)


def path_case(
    steps: list[tuple[int, list[float]]],
    rect: tuple[float, ...] = RECT,
    scale: float = 1.0,
    size: tuple[int, int] = (8, 8),
    origin: tuple[float, float] = (0, 0),
    frame: list[tuple[int, list[float]]] | None = None,
) -> None:
    values = [1, *size, bits64(scale), *map(bits64, rect), *map(bits64, origin)]
    for path in (steps, frame):
        values.append(-1 if path is None else len(path))
        for verb, points in path or []:
            values.extend([verb, *map(bits32, points)])
    print(*values)


def random_path() -> list[tuple[int, list[float]]]:
    return [
        (verb, [RNG.uniform(-20, 80) for _ in range(VERB_SIZES[verb])])
        for verb in RNG.choices(range(5), weights=[2, 3, 2, 2, 1], k=RNG.randint(1, 18))
    ]


for scale in (1, 0, -1, math.nan, math.inf, 1e51):
    ring_case([SQUARE], scale=scale)
for rect in ((0, 0, 4, -4), (math.nan, 0, 4, 4), (0, math.inf, 4, 4)):
    ring_case([SQUARE], rect=rect)
for rings in (
    [],
    [[]],
    [[(1, 1)]],
    [[(0, 2), (4, 2)]],
    [[(math.nan, 0), (3, 0), (3, 3), (0, 3)]],
    [[(0, math.nan), (3, 0), (3, 3), (0, 3)]],
    [[(0, -math.inf), (3, 0), (3, math.inf), (0, 3)]],
    [SQUARE, list(reversed([(1.5, 1.5), (2.5, 1.5), (2.5, 2.5), (1.5, 2.5)]))],
):
    ring_case(rings)
ring_case(
    [[(1e120, 0), (1e120 + 2, 0), (1e120 + 2, 4), (1e120, 4)]], rect=(1e120, 0, 4, 4)
)
for size in ((0, 4), (4, 0), (-1, 4), (4097, 4), (4, 4097)):
    ring_case([SQUARE], size=size)

path_case([])
path_case([(0, [10, 10]), (4, []), (0, [20, 20])])
path_case([(1, [2, 1]), (2, [3, 7, 4, 2]), (3, [5, 3, 7, 4, 8, 5])], (8, 8, -8, -8))
path_case([(0, [0, 0]), (1, [8, 8])], frame=[])
path_case([(0, [-0.0, -0.0]), (1, [8, 8]), (1, [-0.0, 4])], origin=(-0.0, 0.0))
path_case([(0, [-0.0, 0.0]), (1, [0.0, -0.0])], (-0.0, -0.0, 4, 4))
ring_case([SQUARE], size=(4096, 1))
ring_case([SQUARE], size=(1, 4096))
for index in range(500):
    scale = RNG.choice((0.5, 1.0, 1.5, 2.0))
    width, height = RNG.randint(1, 24), RNG.randint(1, 24)
    rect = (RNG.uniform(-10, 20), RNG.uniform(-10, 20), width / scale, height / scale)
    origin = (RNG.uniform(-12, 12), RNG.uniform(-12, 12))
    path_case(
        random_path(),
        rect,
        scale,
        (width, height),
        origin,
        random_path() if index % 3 == 0 else None,
    )

for _ in range(100):
    rings = [
        [
            (RNG.uniform(-4, 12), RNG.uniform(-4, 12))
            for _ in range(RNG.randrange(3, 11))
        ]
        for _ in range(RNG.randrange(1, 5))
    ]
    ring_case(rings, scale=RNG.choice((0.5, 1.0, 1.5, 2.0)))

source_path = [
    (0, [0, 0]),
    (1, [16, 0]),
    (2, [17, 0.5, 15, 1]),
    (3, [11, 2, 4, 0.125, 1, 1]),
    (4, []),
]
border = [(0, [-2, -0.5]), (1, [20, -0.5]), (1, [20, 2.5]), (1, [-2, 2.5]), (4, [])]
for rect, scale, size in (
    ((0, 0, 1, 1), 1, (1, 1)),
    ((-0.125, 0.125, 0.03125, 0.0625), 16, (1, 1)),
    ((-1, 0.125, 31.875, 0.0625), 16, (511, 1)),
    ((0.125, -1, 0.0625, 31.875), 16, (1, 511)),
    ((-6.5, 12.25, 15.875, 0.375), 8, (127, 3)),
    ((-8.125, -3.25, 3.5, 1.125), 8, (28, 9)),
):
    x, y, w, h = rect
    outer = [(x, y), (x + w, y), (x + w * 0.875, y + h), (x + w * 0.0625, y + h)]
    hole = [
        (x + w * 0.375, y + h * 0.25),
        (x + w * 0.375, y + h * 0.75),
        (x + w * 0.625, y + h * 0.75),
        (x + w * 0.625, y + h * 0.25),
    ]
    ring_case([outer, hole], rect, scale, size)
    for frame in (None, border):
        path_case(source_path, rect, scale, size, (-0.375, 0.125), frame)
