"""Plan or prune numbered Mediabot releases beside this checkout, on Linux."""
import argparse
import fcntl
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys


def origin(tree):
    """Recognize standalone releases without following marker symlinks."""
    for name in (".", ".git", "install", ".git/config", ".git/HEAD",
                 "install/deploy_update.sh", "VERSION", "mediabot.pl"):
        info = (tree / name).lstat()
        check = stat.S_ISDIR if name in (".", ".git", "install") else stat.S_ISREG
        if not check(info.st_mode) or info.st_uid != os.geteuid():
            raise ValueError("unexpected release marker or owner")
    result = subprocess.run(
        ["git", "config", "--file", str(tree / ".git/config"), "--no-includes",
         "--null", "--get-all", "remote.origin.url"],
        stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, check=True,
    )
    url = result.stdout.split(b"\0", 1)[0]
    if not url:
        raise ValueError("empty origin")
    return url


def mountpoints():
    # Include bind mounts even if st_dev is unchanged.
    with open("/proc/self/mountinfo", "rb") as stream:
        return {Path(os.fsdecode(re.sub(rb"\\([0-7]{3})", lambda m: bytes([int(m[1], 8)]),
                                       row.split()[4]))) for row in stream}


def raise_error(error):
    raise error


def check_dependencies(trees, candidates, mounts):
    """Refuse the whole plan if retained trees still link to a candidate."""
    if not candidates:
        return
    for tree in trees:
        if os.path.lexists(tree / ".git/objects/info/alternates"):
            raise ValueError("shared Git object storage")
        for root, dirs, files in os.walk(tree, onerror=raise_error):
            folder = Path(root)
            if folder in mounts:
                raise ValueError("mounted subtree in retained release")
            for name in dirs + files:
                link = folder / name
                if not stat.S_ISLNK(link.lstat().st_mode):
                    continue
                target = Path(os.path.abspath(folder / os.readlink(link)))
                for ref in (target, link.resolve()):
                    if ref in candidates or candidates.intersection(ref.parents):
                        raise ValueError("retained release links to a removal candidate")


def locked(live, after_update, apply):
    lock = live.parent / ("." + live.name + ".update.lock")
    if after_update:
        fd = 9  # Same open file description as the shell updater.
    else:
        try:
            fd = os.open(lock, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK |
                         (os.O_CREAT if apply else 0), 0o600)
        except FileNotFoundError:
            if apply:
                raise
            return  # A preview never creates a lock or modifies a release.
    info = os.fstat(fd)
    if not stat.S_ISREG(info.st_mode) or not os.path.samestat(info, lock.lstat()):
        raise ValueError("invalid instance lock")
    fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    # Keep the descriptor open until this short-lived process exits.


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--keep", default=os.environ.get("MEDIABOT_UPDATE_KEEP", "3"))
    parser.add_argument("--apply", action="store_true", help="remove eligible old archives")
    parser.add_argument("--after-update", type=Path, help=argparse.SUPPRESS)
    args = parser.parse_args()
    if not re.fullmatch(r"[1-9][0-9]{0,5}", args.keep):
        parser.error("--keep must be an integer from 1 to 999999")
    script = Path(__file__).absolute()
    live = script.parent.parent
    if script.resolve() != script or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_-]*", live.name):
        parser.error("run from a real, unnumbered instance")
    if args.apply and not shutil.rmtree.avoids_symlink_attacks:
        parser.error("safe directory removal unavailable")
    locked(live, args.after_update, args.apply)
    expected = origin(live)
    pattern = re.compile(re.escape(live.name) + r"\.([1-9][0-9]*)")
    mounts = mountpoints()
    archives = []
    for path in live.parent.iterdir():
        match = pattern.fullmatch(path.name)
        if not match:
            continue
        try:
            if any(path == point or path in point.parents for point in mounts):
                raise ValueError("mounted")
            if origin(path) != expected:
                raise ValueError("unrelated")
            archives.append((int(match[1]), path, path.lstat()))
        except (OSError, ValueError, subprocess.CalledProcessError):
            print("SKIP", path.name)
    archives.sort(reverse=True)
    if args.after_update and (not archives or archives[0][1] != args.after_update):
        raise ValueError("latest rollback archive not confirmed")
    protected = {live}
    protected.update(path for _, path, _ in archives[:int(args.keep)])
    protected.update(path for _, path, _ in archives if os.path.lexists(path / ".mediabot-keep"))
    candidates = {path for _, path, _ in archives} - protected
    check_dependencies(protected, candidates, mounts)
    for _, path, info in archives:
        if path in protected:
            print("KEEP", path.name)
        elif not args.apply:
            print("WOULD_REMOVE", path.name)
        else:
            if (not os.path.samestat(info, path.lstat()) or origin(path) != expected
                    or os.path.lexists(path / ".mediabot-keep")
                    or any(path == p or path in p.parents for p in mountpoints())):
                raise ValueError("archive changed during retention")
            shutil.rmtree(path)
            print("REMOVED", path.name)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, RuntimeError, subprocess.CalledProcessError) as error:
        sys.exit(f"Retention stopped: {error}")
