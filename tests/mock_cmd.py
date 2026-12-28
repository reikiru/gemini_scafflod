"""Cross-platform helper commands for unit tests (Windows / macOS / Linux)."""

import os
import sys
import time


def main():
    if len(sys.argv) < 2:
        return 2
    cmd = sys.argv[1]
    args = sys.argv[2:]
    if cmd == "echo":
        print(" ".join(args))
        return 0
    if cmd == "cat":
        data = sys.stdin.buffer.read()
        sys.stdout.buffer.write(data)
        sys.stdout.buffer.flush()
        return 0
    if cmd == "printf":
        sys.stdout.buffer.write("".join(args).encode("utf-8"))
        sys.stdout.buffer.flush()
        return 0
    if cmd == "sleep":
        time.sleep(float(args[0]))
        return 0
    if cmd == "env":
        for k, v in sorted(os.environ.items()):
            print(f"{k}={v}")
        return 0
    return 2


if __name__ == "__main__":
    sys.exit(main())
