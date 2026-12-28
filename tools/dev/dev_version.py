"""Stamp a development checkout or check it against the PR base version."""
import argparse
import re
import sys
from datetime import datetime, timezone
from pathlib import Path

FORMAT = "%Y%m%d_%H%M%S"
VERSION = Path("VERSION")


def parse(text):
    match = re.fullmatch(r"([0-9]+\.[0-9]+)(?:dev-([0-9]{8}_[0-9]{6}))?\n?", text)
    if not match:
        raise ValueError("expected X.Y or X.Ydev-YYYYMMDD_HHMMSS")
    line, stamp = match.groups()
    if stamp:
        datetime.strptime(stamp, FORMAT)
    return line, stamp


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--stamp", action="store_true", help="write the current UTC development timestamp")
    mode.add_argument("--check", action="store_true", help="read the base VERSION from stdin")
    args = parser.parse_args()
    line, stamp = parse(VERSION.read_text(encoding="ascii"))
    if args.stamp:
        if not stamp:
            raise ValueError("cannot stamp a stable release")
        now = datetime.now(timezone.utc).strftime(FORMAT)
        if now <= stamp:
            raise ValueError("UTC clock has not advanced beyond VERSION")
        VERSION.write_text(f"{line}dev-{now}\n", encoding="ascii")
    else:
        base_line, base_stamp = parse(sys.stdin.read())
        if stamp and line == base_line and base_stamp and stamp <= base_stamp:
            raise ValueError("development VERSION must advance; run python3 tools/dev/dev_version.py --stamp")
    print(VERSION.read_text(encoding="ascii").strip())


if __name__ == "__main__":
    try:
        main()
    except ValueError as error:
        sys.exit(f"VERSION: {error}")
