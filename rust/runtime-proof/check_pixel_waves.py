from pathlib import Path
import sys

from check_pixel_exits import replay_exit


def check(swift, native):
    for name, parameters in [
        ("wave", "seed: 1, rest: 24, animated: false"),
        ("disc", "seed: 1, disc: 52"),
        ("flat bar", "seed: 1, rest: 24, flat: true"),
        ("flat disc", "seed: 1, disc: 48, flat: true"),
        ("unseeded", "disc: 52"),
    ]:
        replay_exit(swift, native, name, '''
state level = 0.3
on hide() { level = 1.2 }
ZStack {
    Rect().fill("#242424").frame(width: 142, height: 72)
    GlassWave(level: level, colors: ["#f03060", "#9050ff"], ''' + parameters + ''').frame(width: 120, height: 68).opacity(0.8)
}.frame(width: 160, height: 80)
''')
    for name, transition in [
        ("fading", "fade/0.3"),
        ("shrinking", "springGrow@0.1/0.4/spring"),
        ("sliding", "slideRight/0.3"),
    ]:
        replay_exit(swift, native, f"{name} voice", voice(transition))
    dims = [{"handle": {"name": "dim", "args": []}}, {"advance": 20}]
    for name, inks in [("fading", ('"#66ccff"', "nil")), ("appearing", ("nil", '"#66ccff"')), ("changing", ('"#66ccff"', '"#ffcc6680"'))]:
        replay_exit(swift, native, f"{name} color", voice("fade/0.3", *inks), dims)


def voice(transition, ink='"#66ccff"', next='nil'):
    return '''
state shown = true
state ink = ''' + ink + '''
on dim() { ink = ''' + next + ''' }
on hide() { shown = false }
ZStack {
    Rect().fill("#242424").frame(width: 142, height: 72)
    if shown {
        ZStack {
            VoiceBlob(level: 0.5, max: 1, animated: true).color("#cc6633").frame(width: 60, height: 60)
            Circle().fill(ink).frame(width: 40, height: 40).colorAnimation(duration: 0.4)
            Path("M0 0 L20 0 L10 18 Z").fill("#66ccff").frame(width: 20, height: 18)
        }.transition("''' + transition + "|" + transition + '''")
    }
}.frame(width: 160, height: 80)
'''


if __name__ == "__main__":
    check(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve())
