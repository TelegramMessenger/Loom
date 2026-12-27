import math

from world_script import Scene, box, capsule, circle


def pyramid(rows, workers):
    s = Scene("pyramid", workers=workers)
    s.shape(s.body("ground", kind="static"), box(rows * 2 + 20, 1, center=(0, -0.5)))
    for row in range(rows):
        for i in range(rows - row):
            body = s.body("box", position=(i - (rows - row - 1) / 2, 0.5 + row))
            s.shape(body, box(1, 1))
    return s


def pile(count, workers):
    s = Scene("pile", workers=workers)
    side = math.sqrt(count) * 0.9
    ground = s.body("ground", kind="static")
    s.shape(ground, box(side * 2, 1, center=(0, -0.5)))
    for x in (-side, side):
        s.shape(ground, box(1, side * 4, center=(x, side * 2)))
    columns = int(side * 2 / 0.9) - 1
    forms = circle(0.3), box(0.6, 0.5), capsule((-0.2, 0), (0.2, 0), 0.15)
    for i in range(count):
        position = (-side + 0.9 + i % columns * 0.9, 0.6 + i // columns * 0.9)
        s.shape(s.body("part", position=position, angle=i * 0.37), forms[i % 3])
    return s


def tumbler(count, workers):
    s = Scene("tumbler", workers=workers)
    drum = s.body("drum", kind="kinematic", position=(0, 10), angular_velocity=math.pi / 12)
    for width, height, center in ((1, 20, (10, 0)), (1, 20, (-10, 0)), (20, 1, (0, 10)), (20, 1, (0, -10))):
        s.shape(drum, box(width, height, center=center))
    for i in range(count):
        s.shape(s.body("box", position=(-8 + i % 40 * 0.4, 2 + i // 40 * 0.4)), box(0.25, 0.25))
    return s


def joint_grid(side, workers):
    s = Scene("joints", workers=workers)
    bodies = []
    for column in range(side):
        for row in range(side):
            fixed = abs(column - side // 2) <= 3 and row == 0
            body = s.body("knot", kind="static" if fixed else "dynamic", position=(column, -row))
            s.shape(body, circle(0.4), category=2, mask=1)
            if row:
                s.joint("revolute", bodies[-1], body, local_anchor_a=(0, -0.5), local_anchor_b=(0, 0.5))
            if column:
                s.joint("revolute", bodies[-side], body, local_anchor_a=(0.5, 0), local_anchor_b=(-0.5, 0))
            bodies.append(body)
    return s


def shots(count, workers):
    s = Scene("shots", workers=workers, gravity=(0, 0))
    walls = s.body("walls", kind="static")
    for i in range(40):
        angle = i * math.tau / 40
        s.shape(walls, box(0.1, 6, center=(30 * math.cos(angle), 30 * math.sin(angle)), angle=angle), restitution=1)
    for i in range(count):
        angle = i * 2.4
        distance = 0.6 * math.sqrt(i + 1)
        body = s.body("shot", position=(distance * math.cos(angle), distance * math.sin(angle)), bullet=True,
                      velocity=(120 * math.cos(angle), 120 * math.sin(angle)))
        s.shape(body, circle(0.1), restitution=1, friction=0)
    return s


def scenes(workers):
    yield pyramid(12, workers), "small-pyramid", 300
    yield pyramid(80, workers), "pyramid-80", 120
    yield pile(2000, workers), "pile-2000", 240
    yield pile(10000, workers), "pile-10000", 120
    yield tumbler(2000, workers), "tumbler-2000", 240
    yield joint_grid(40, workers), "joints-1600", 120
    yield shots(1000, workers), "shots-1000", 120
