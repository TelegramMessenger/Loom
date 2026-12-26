import argparse
import io
import json
import subprocess
import sys


def frame(message):
    data = json.dumps(message, ensure_ascii=False).encode()
    return f"Content-Length: {len(data)}\r\n\r\n".encode() + data


def unpack(data):
    stream = io.BytesIO(data)
    replies = []
    while header := stream.readline():
        length = int(header.split(b":", 1)[1].strip())
        if stream.readline() != b"\r\n":
            raise ValueError("invalid response frame")
        replies.append(json.loads(stream.read(length)))
    return replies


def run(binary, messages):
    return subprocess.run([binary, "lsp"], input=messages, capture_output=True, timeout=30)


def compare(swift, rust):
    start = {"id": 1, "method": "initialize"}
    stop = [{"id": 2, "method": "shutdown"}, {"method": "exit"}]
    doc = {"uri": "untitled:lsp.loom"}
    open_doc = {"method": "textDocument/didOpen", "params": {"textDocument": dict(doc, version=1, text='VStack {\nText("é")\n}')}}
    formatting = {"id": 3, "method": "textDocument/formatting", "params": {"textDocument": doc, "options": {"tabSize": 2}}}
    sessions = [[], [{"method": "exit"}], [start, *stop], [{"id": 9, "method": "shutdown"}, {"method": "exit"}],
                [start, start, *stop], [start, {"id": "A", "method": "absent"}, *stop], [start, formatting, *stop],
                [start, open_doc, formatting, *stop], [start, open_doc, {"method": "textDocument/didClose", "params": {"textDocument": doc}}, formatting, *stop]]
    streams = [b"".join(map(frame, messages)) for messages in sessions]
    streams += [b"Content-Length: -1\r\n\r\n", b"Content-Length: 1\r\n\r\n{", frame([])]
    exact = semantic = stable = 0
    for n, stream in enumerate(streams):
        a, b, ref = run(swift, stream), run(rust, stream), run(swift, stream)
        raw = lambda p: (p.returncode, p.stdout, p.stderr)
        decoded = lambda p: (p.returncode, unpack(p.stdout), p.stderr)
        exact += raw(a) == raw(b)
        stable += raw(a) == raw(ref)
        semantic += decoded(a) == decoded(b)
        if decoded(a) != decoded(b):
            print(n, "diff", decoded(a), decoded(b))
    print(f"{exact}/{len(streams)} byte-identical, {semantic}/{len(streams)} equal decoded messages and exit/stderr, {stable}/{len(streams)} repeatable Swift byte streams")
    return exact == len(streams)


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("swift")
    p.add_argument("rust")
    args = p.parse_args()
    sys.exit(not compare(args.swift, args.rust))
