import argparse
import json
import subprocess
import sys
from pathlib import Path


def send(server, method, params, request_id=None):
    message = {"jsonrpc": "2.0", "method": method, "params": params}
    if request_id is not None:
        message["id"] = request_id
    body = json.dumps(message).encode()
    server.stdin.write(f"Content-Length: {len(body)}\r\n\r\n".encode() + body)
    server.stdin.flush()


def receive(server, expected):
    while True:
        length = None
        while True:
            line = server.stdout.readline()
            if not line:
                raise RuntimeError(f"Swift LSP closed with status {server.poll()}")
            if line == b"\r\n":
                break
            if line.lower().startswith(b"content-length:"):
                length = int(line.split(b":")[1])
        if length is None:
            raise RuntimeError("missing response length")
        response = json.loads(server.stdout.read(length))
        if response.get("id") == expected:
            if "error" in response:
                raise RuntimeError(response["error"])
            return response["result"]


def capture(swift, files, output):
    output.mkdir(parents=True, exist_ok=True)
    with subprocess.Popen([swift, "lsp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE) as server:
        try:
            send(server, "initialize", {"capabilities": {}}, 1)
            receive(server, 1)
            send(server, "initialized", {})
            uri = "untitled:format.loom"
            document = {"uri": uri}
            for index, path in enumerate(files):
                source = path.read_bytes().decode("utf-8")
                send(server, "textDocument/didOpen", {"textDocument": dict(document, text=source, version=1, languageId="loom")})
                send(server, "textDocument/formatting", {"textDocument": document, "options": {"tabSize": 4, "insertSpaces": True}}, 2)
                edits = receive(server, 2)
                if len(edits) > 1:
                    raise RuntimeError(f"unexpected edit count for {path}")
                result = edits[0]["newText"] if edits else source
                (output / str(index)).write_bytes(result.encode())
                send(server, "textDocument/didClose", {"textDocument": document})
            send(server, "shutdown", {}, 3)
            receive(server, 3)
            send(server, "exit", {})
            server.stdin.close()
            if server.wait(timeout=10):
                raise RuntimeError("Swift LSP failed on exit")
        finally:
            if server.poll() is None:
                server.kill()
    (output / "files.json").write_text(json.dumps([str(path) for path in files]))


def compare(rust, output):
    paths = json.loads((output / "files.json").read_text())
    failures = 0
    for index, path in enumerate(paths):
        result = subprocess.run([rust, "fmt", path], capture_output=True)
        if result.returncode or result.stderr or result.stdout != (output / str(index)).read_bytes():
            failures += 1
            print(path, result.returncode, result.stderr.decode(errors="replace"))
    print(f"{len(paths)-failures}/{len(paths)} formatted byte strings equal")
    return bool(failures)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    parser.add_argument("--swift")
    parser.add_argument("--manifest", type=Path)
    parser.add_argument("--rust")
    args = parser.parse_args()
    if args.swift:
        files = [Path(p) for p in args.manifest.read_text().splitlines()]
        capture(args.swift, files, args.output)
    if args.rust:
        sys.exit(compare(args.rust, args.output))
