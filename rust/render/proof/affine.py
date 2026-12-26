import math
import random
import struct
import subprocess
import sys
from pathlib import Path

def bits(number):
    return struct.pack('>d', number).hex()

identity = (1, 0, 0, 1, 0, 0)
transforms = [
    identity, (1, 0, 0, 1, -21.5, 144.1), (.92, 0, 0, 1.25, 37.7, -.25),
    (0, 0, 0, 2, 0, 0), (-2, 0, 0, 1.5, 0, 0),
    (math.cos(.31), math.sin(.31), -math.sin(.31), math.cos(.31), 0, 0),
    (1.7, -.3, .6, -.9, 0, 0), (1, -1e-10, 1e-10, 1, 0, 0), (1, 0, 0, 1, 1e16, -1e16)]
rects = [(0, 0, 0, 0), (-5.5, 7.25, 63, 19), (0, 0, 0, 122), (2, -4, 13, 0),
         (10, 20, -6, -9), (2, 5, -10, 4), (-3, 12, 8, -3), (-3, 5, 1, 3)]
cases = [t + r for t in transforms for r in rects]
cases.extend((1, 0, 1, 1, 0, 0, x, y, w, h)
             for x, w in [(4, 6), (10, -6)] for y, h in [(11, 9), (20, -9)])
cases.extend([transforms[7] + (0, 0, 1e9, 1e9), transforms[8] + (0, 0, 1, 3)])
rng = random.Random(3947)
cases.extend(tuple(rng.uniform(-100, 100) for _ in range(10)) for _ in range(128))
rows = [' '.join(map(bits, row)) for row in cases]
result = subprocess.run([sys.argv[1]], input='\n'.join(rows) + '\n', text=True, capture_output=True, check=True)
answers = result.stdout.splitlines()
if len(answers) != len(rows):
    raise ValueError('missing Swift bounds')
Path(sys.argv[2]).write_text(''.join(f'{row} {answer}\n' for row, answer in zip(rows, answers)))
