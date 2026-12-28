#!/usr/bin/env python3
"""Usage: the fake jre64/bin/java of the tests; takes the argv of the game.

Flag files in the cachedir: fake.exit, fake.no_save, fake.refuse_quit, fake.keep_open,
fake.slow (3 s without a listener), fake.mute (no answer to players), fake.escape (a name with a control character),
fake.cut_log (a fresh console log before the save line).
"""
import os
import socket
import struct
import sys
import time


def flag(cache, name):
    return os.path.exists(os.path.join(cache, "fake." + name))


def note(cache, name, text):
    with open(os.path.join(cache, "fake." + name), "a", encoding="utf-8") as out:
        out.write(text + "\n")


def rewrite(cache, name):
    ini_path = os.path.join(cache, "Server", name + ".ini")
    with open(ini_path, encoding="utf-8") as handle:
        pairs = dict(line.split("=", 1) for line in handle.read().splitlines() if "=" in line and line[0] != "#")
    pairs.setdefault("ResetID", "4242")
    pairs["FakeExtraKey"] = "1"
    if int(pairs.get("MaxPlayers", "32")) > 254:
        pairs["MaxPlayers"] = "32"
    with open(ini_path, "w", encoding="utf-8") as out:
        for key, value in pairs.items():
            out.write("# about %s\n%s=%s\n" % (key, key, value))
    sandbox_path = os.path.join(cache, "Server", name + "_SandboxVars.lua")
    with open(sandbox_path, encoding="utf-8") as handle:
        lines = handle.read().split("\n")
    lines.insert(1, "    -- rewritten at start")
    with open(sandbox_path, "w", encoding="utf-8") as out:
        out.write("\n".join(lines))
    return pairs


def read_exact(link, size):
    data = b""
    while len(data) < size:
        chunk = link.recv(size - len(data))
        if not chunk:
            raise ConnectionError("closed")
        data += chunk
    return data


def read_packet(link):
    size = struct.unpack("<i", read_exact(link, 4))[0]
    data = read_exact(link, size)
    number, kind = struct.unpack("<ii", data[:8])
    return number, kind, data[8:-2].decode("utf-8")


def packet(number, kind, body=""):
    data = struct.pack("<ii", number, kind) + body.encode("utf-8") + b"\x00\x00"
    return struct.pack("<i", len(data)) + data


def send_in_pieces(link, data):
    for start in range(0, len(data), 7):
        link.sendall(data[start:start + 7])
        time.sleep(0.002)


def serve(link, cache, password):
    number, kind, body = read_packet(link)
    accepted = kind == 3 and body == password
    link.sendall(packet(number, 0))
    link.sendall(packet(number if accepted else -1, 2))
    if not accepted:
        return
    number, kind, command = read_packet(link)
    note(cache, "commands", command)
    if command == "quit" and not flag(cache, "refuse_quit"):
        if not flag(cache, "no_save"):
            mode = "w" if flag(cache, "cut_log") else "a"
            with open(os.path.join(cache, "server-console.txt"), mode, encoding="utf-8") as out:
                out.write("Saving finish\n")
        link.close()
        sys.exit(0)
    if command == "players" and flag(cache, "escape"):
        link.sendall(packet(number, 0, "Players connected (1): \n-x\x1b[2K\u0142\n"))
    elif command == "players" and not flag(cache, "mute"):
        send_in_pieces(link, packet(number, 0, "Players connected (0): \n") + packet(number, 0, "-end of list-\n"))
    if flag(cache, "keep_open"):
        link.recv(1)


def main():
    argv = sys.argv[1:]
    cache = [word for word in argv if word.startswith("-cachedir=")][0].partition("=")[2]
    name = argv[argv.index("-servername") + 1]
    note(cache, "argv", " ".join(argv))
    note(cache, "env", "cwd=%s" % os.getcwd())
    for key in ("LD_LIBRARY_PATH", "LD_PRELOAD", "JAVA_TOOL_OPTIONS"):
        note(cache, "env", "%s=%s" % (key, os.environ.get(key, "absent")))
    if flag(cache, "exit"):
        return
    pairs = rewrite(cache, name)
    if flag(cache, "slow"):
        time.sleep(3)
    server = socket.socket()
    server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    server.bind(("127.0.0.1", int(pairs["RCONPort"])))
    server.listen(4)
    while True:
        link = server.accept()[0]
        with link:
            link.settimeout(10)
            try:
                serve(link, cache, pairs["RCONPassword"])
            except OSError:
                pass


if __name__ == "__main__":
    main()
