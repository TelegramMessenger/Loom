import argparse
import json
from pathlib import Path
import re
import shutil

from pixels import select_pages
from replay import prepare


def sample_state(source):
    if not re.search(r"^(?:[A-Z]\w+\s*[(\{]|if |for )", source, re.M):
        return {}
    if re.search(r"^(?:Spacer\(|(?:Group|[HVZ]Stack)\s*\{\s*\})", source, re.M):
        return {}
    defaults = dict(re.findall(r"^state (\w+) = (.+)$", source, re.M))
    samples = {
        "0": {"width": 128, "height": 64, "side": 72, "availableWidth": 240, "percent": 48},
        "[0, 0]": {"size": [160, 44]},
        '""': {"label": "Loom", "name": "Loom", "title": "Loom", "visibleText": "Loom", "counterVisibleText": "12"},
        "false": {"visible": True, "shown": True},
        "[]": {"letters": ["L"]},
    }
    for key in defaults:
        if re.search(r"\bspans:\s*" + re.escape(key) + r"\b", source):
            samples["[]"][key] = [{"text": "12" if key == "counterSpans" else "Loom"}]
    rect = dict(x=10, y=4, width=64, height=16)
    if "in cover key" in source:
        samples["[]"]["cover"] = [rect]
    if "for row in rows key row.key" in source and "row.background" in source:
        samples["[]"]["rows"] = [
            dict(key=0, height=44, background="grayBackground"),
            dict(key=1, height=44, background="background"),
        ]
    if "facts.frame" in source and "beat" in source:
        samples["nil"] = {"facts": dict(beat=0, focused=True, anchor=0, head=0, tableSelected=False,
                                        frame=dict(rect, width=2))}
    facts = defaults.get("facts", "").strip()
    if '"segments": []' in facts and "facts.viewport" in source:
        samples[facts] = {"facts": dict(segments=[rect], viewport=dict(x=0, y=0, width=160, height=44))}
    if all(f'"{key}": []' in facts for key in ("columns", "rows", "cells")):
        samples[facts] = {"facts": dict(over=False, border=1, columns=[120, 120], rows=[32, 32], cells=[])}
    if '"regions": []' in facts and "facts.positions" in source and "region.ink" in source:
        region = dict(key="a", block="a", ink=rect)
        samples[facts] = {"facts": {"regions": [region], "positions": {"a": 0}, "from": 0, "to": 1, "focused": True}}
    if "stars.color" in source and "stars.side" in source:
        samples["null"] = {"stars": dict(color="#2481cc", side=32)}
    if "cell[1]" in source and "side / modules" in source:
        samples["[]"]["cells"] = [[1, 2], [2, 3], [4, 4]]
        samples["1"] = {"modules": 12}
    if "slice(touches," in source and 't.action == "fill"' in source:
        samples["[]"]["touches"] = [dict(action="fill", ink="#2481cc", alpha=1)]
    if set(("w", "h", "labelWidth", "labelHeight")) <= defaults.keys():
        samples.setdefault("1", {}).update(w=100, h=40)
        samples["0"].update(labelWidth=64, labelHeight=16)
    result = {}
    for key, value in defaults.items():
        options = samples.get(value.strip(), {})
        if key in options:
            result[key] = options[key]
    return result


def populate(row, state, recorder, corpus, output):
    source = Path(row["bundle"])
    if any((source / name).is_file() for name in ("page.mock.loom", "page.mock.json")):
        return False
    bundle = output / "bundles" / source.name
    shutil.copytree(source, bundle)
    mock = bundle / "page.mock.json"
    mock.write_text(json.dumps({"scenarios": {"pixelContent": {"state": state}}}))
    script = bundle / "script.json"
    plan = json.loads(script.read_text())
    steps = [{"op": "frame"}, {"op": "idle"}]
    plan["scripts"].append({"name": "pixelContent", "scenario": "pixelContent", "steps": steps})
    script.write_text(json.dumps(plan))
    count = int((source / "steps").read_text()) + 1 + len(steps)
    (bundle / "steps").write_text(str(count))
    projection = output / "projection" / source.name
    projection.mkdir(parents=True)
    prepare(recorder, dict(row, bundle=str(bundle)), projection, corpus / "telegram/profile")
    clusters = corpus / "projection" / source.name / "clusters"
    if clusters.exists():
        shutil.copyfile(clusters, projection / "clusters")
    return True


def main():
    parser = argparse.ArgumentParser()
    for name in ("manifest", "previous", "recorder", "output"):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    corpus = args.manifest.resolve().parent
    with args.manifest.open() as source:
        manifest = list(map(json.loads, source))
    rows = select_pages(manifest, args.previous, ["uniform frames"], corpus)
    args.output.mkdir()
    added = {}
    for row in rows:
        page = Path(row["page"])
        if page.suffix != ".loom":
            continue
        state = sample_state(page.read_text())
        if state and populate(row, state, args.recorder, corpus, args.output):
            added[Path(row["bundle"]).name] = state
    (args.output / "content.json").write_text(json.dumps(added, indent=2))
    with (args.output / "drawing.jsonl").open("x") as output:
        for row in manifest:
            name = Path(row["bundle"]).name
            if name in added:
                row["bundle"] = str(args.output.resolve() / "bundles" / name)
                row["projection"] = str(args.output.resolve() / "projection" / name)
            row["corpus"] = str(corpus)
            print(json.dumps(row), file=output)
    print(f"{len(added)} additional scenarios")


if __name__ == "__main__":
    main()
