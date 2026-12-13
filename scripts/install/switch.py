"""Private helper for install.sh. All managed paths have one owner and one rollback."""

import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import signal
import stat
import subprocess
import sys
import tempfile


repo = Path(__file__).resolve().parents[2]
home = Path(os.environ["HOME"])
backups = home / ".configs-backups"
receipt = home / ".configs-install.json"


def xdg(name, default):
    return Path(os.environ.get(f"XDG_{name}_HOME") or home / default)


config = xdg("CONFIG", ".config")
data = xdg("DATA", ".local/share")
state = xdg("STATE", ".local/state")
cache = xdg("CACHE", ".cache")
local = home / ".local"
bin_dir = local / "bin"
nvim = local / "opt" / f"nvim-{sys.argv[1]}"
tree = local / "opt" / f"tree-sitter-{sys.argv[2]}"
kitty = local / "kitty.app"
font = data / "fonts/FiraCodeNerdFont"
desktop = data / "applications/kitty.desktop"
snapshots = state / "nvim/crash-sessions"

copies = [(nvim, "nvim"), (kitty, "kitty"), (tree, "tree-sitter"), (font, "font")]
links = [
    (config / "nvim", repo / ".config/nvim"),
    (config / "kitty", repo / ".config/kitty"),
    (bin_dir / "nvim", nvim / "bin/nvim"),
    (bin_dir / "kitty", kitty / "bin/kitty"),
    (bin_dir / "kitten", kitty / "bin/kitten"),
    (bin_dir / "tree-sitter", tree / "bin/tree-sitter"),
]
runtime = [data / "nvim", state / "nvim", cache / "nvim", state / "kitty", cache / "kitty"]
targets = [path for path, _ in copies + links] + runtime + [desktop]


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def existing(path):
    # Never resolve the final component, even for dangling links.
    try:
        return path.lstat()
    except FileNotFoundError:
        return None


def identity(path):
    info = existing(path)
    if info is None:
        return None
    require(info.st_uid == os.getuid(), f"Not owned by this user: {path}")
    result = {"device": info.st_dev, "inode": info.st_ino}
    if stat.S_ISLNK(info.st_mode):
        result["link"] = os.readlink(path)
    elif stat.S_ISREG(info.st_mode):
        result["sha256"] = hashlib.sha256(path.read_bytes()).hexdigest()
    else:
        require(stat.S_ISDIR(info.st_mode), f"Unexpected file type: {path}")
        result["directory"] = True
    return result


def disjoint(paths):
    for i, path in enumerate(paths):
        for other in paths[:i]:
            require(not (path.is_relative_to(other) or other.is_relative_to(path)),
                    f"Overlapping paths: {other} and {path}")


def git(root, *args):
    return subprocess.check_output(["git", "--no-optional-locks", "-C", root, *args], text=True).strip()


def preflight():
    uid = os.getuid()
    require(uid != 0 and home != Path("/") and home == home.resolve(strict=True)
            and home.stat().st_uid == uid, f"Unsafe HOME: {home}")
    require(re.fullmatch(r"[\w/ .-]+", str(home)), f"Unsupported HOME in desktop entry: {home}")
    paths = targets + [receipt, backups]
    for path in paths:
        require(path.is_relative_to(home) and path != home and ".." not in path.parts and str(path).isprintable(),
                f"Unsafe path outside HOME: {path}")
        # Reject aliases (even inside HOME) and cross-device renames up front.
        for parent in reversed(path.parents):
            if parent.is_relative_to(home) and (info := existing(parent)):
                require(stat.S_ISDIR(info.st_mode) and info.st_uid == uid
                        and info.st_dev == home.stat().st_dev, f"Unsafe parent: {parent}")
    disjoint(paths + [repo])
    if info := existing(backups):
        require(stat.S_ISDIR(info.st_mode) and info.st_uid == uid
                and stat.S_IMODE(info.st_mode) == 0o700 and info.st_dev == home.stat().st_dev,
                f"Unsafe backup directory: {backups}")
        for run in backups.glob("run-*"):
            require(not run.is_symlink() and ((run / "INSTALLED").exists() or (run / "RESTORED").exists()),
                    f"Unfinished installation; inspect before retrying: {run}")

    previous = {}
    if info := existing(receipt):
        require(stat.S_ISREG(info.st_mode) and info.st_uid == uid and stat.S_IMODE(info.st_mode) == 0o600,
                f"Unsafe installation receipt: {receipt}")
        previous = json.loads(receipt.read_text())
        require(isinstance(previous, dict) and previous.get("home") == str(home)
                and set(previous["targets"]) == set(map(str, targets)),
                f"Installation layout differs from {receipt}; inspect manually")
        old_repo = Path(previous["checkout"])
        disjoint(paths + [repo, old_repo])
        require(old_repo.resolve(strict=True) == old_repo and (old_repo / ".git").is_dir()
                and git(old_repo, "rev-parse", "HEAD") == previous["revision"],
                f"Previous checkout moved or changed: {old_repo}")
    before = {receipt: identity(receipt)}
    for path in targets:
        before[path] = None
        if existing(path):
            expected = previous.get("targets", {}).get(str(path))
            require(expected and identity(path) == expected, f"Unknown or replaced target; inspect manually: {path}")
            before[path] = expected
    if info := existing(snapshots):
        require(stat.S_ISDIR(info.st_mode) and info.st_uid == uid, f"Unsafe snapshots: {snapshots}")

    require(not git(repo, "status", "--porcelain=v1", "--untracked-files=all"), "Repository has local changes")
    revision = git(repo, "rev-parse", "HEAD")
    sessions = subprocess.run(["pgrep", "-u", str(uid), "-x", "nvim|kitty|kitten"], stdout=subprocess.DEVNULL)
    require(sessions.returncode == 1, "Close Nvim and Kitty first (or check pgrep)")
    return previous, revision, before


indexes = [["update-desktop-database", desktop.parent], ["fc-cache", "-f", font.parent]]


def install(stage, backup, created):
    for path in targets:
        path.parent.mkdir(parents=True, exist_ok=True)
    # Claim each directory exclusively before cp, including partial copies.
    for path in runtime + [path for path, _ in copies]:
        path.mkdir()
        created[path] = identity(path)
    for path, name in copies:
        require(identity(path) == created[path], f"Replaced before copy: {path}")
        subprocess.run(["cp", "-aT", "--", stage / name, path], check=True)
    for path, destination in links:
        path.symlink_to(destination)
        created[path] = identity(path)

    source = kitty / "share/applications/kitty.desktop"
    content = re.sub(r"(?m)^Exec=kitty\b", f'Exec="{kitty}/bin/kitty"', source.read_text())
    content = re.sub(r"(?m)^TryExec=kitty$", f"TryExec={kitty}/bin/kitty", content)
    icon = kitty / "share/icons/hicolor/256x256/apps/kitty.png"
    with desktop.open("x") as file:
        file.write(re.sub(r"(?m)^Icon=kitty$", f"Icon={icon}", content))
    created[desktop] = identity(desktop)
    subprocess.run(["desktop-file-validate", desktop], check=True)
    for command in indexes:
        subprocess.run(command, check=True)

    os.environ["PATH"] = str(bin_dir) + os.pathsep + os.environ["PATH"]
    os.environ["CONFIGS_REPO_ROOT"] = str(repo)
    headless = [bin_dir / "nvim", "--headless", "-i", "NONE", "--cmd", "lua vim.g.configs_bootstrap=true"]
    check_errors = "+lua if vim.v.errmsg ~= '' then vim.cmd('cquit 1') end"
    subprocess.run([*headless, "+Lazy! restore", check_errors, "+qa"], check=True)
    subprocess.run([*headless, check_errors, "+lua dofile(vim.env.CONFIGS_REPO_ROOT .. '/scripts/nvim/bootstrap.lua')",
                    "+cquit 1"], check=True)  # bootstrap.lua itself exits on success
    subprocess.run([repo / "verify.sh"], check=True)

    # Do not expose unsaved buffers to bootstrap or verification.
    saved = backup / "old" / snapshots.relative_to(home)
    if existing(saved):
        require(not existing(snapshots), f"New snapshot directory already exists: {snapshots}")
        subprocess.run(["cp", "-aT", "--", saved, snapshots], check=True)


def write_json(path, value):
    with path.open("x") as file:
        json.dump(value, file, ensure_ascii=False, indent=2)
        file.write("\n")


def switch(stage, previous, revision, before):
    backups.mkdir(mode=0o700, exist_ok=True)
    backup = Path(tempfile.mkdtemp(prefix="run-", dir=backups))
    print(f"Backup: {backup}", flush=True)
    paths = targets + [receipt]
    for path in paths:
        for name in ("old", "failed"):
            (backup / name / path.relative_to(home)).parent.mkdir(parents=True, exist_ok=True)
    write_json(backup / "manifest.json", {
        "home": str(home), "previous_checkout": previous.get("checkout"),
        "previous_revision": previous.get("revision"), "checkout": str(repo), "revision": revision,
        "targets": {str(path.relative_to(home)): value for path, value in before.items()},
    })
    created = {}
    switching = False
    try:
        for path in paths:
            require(identity(path) == before[path], f"Changed since preflight: {path}")
            if before[path] is not None:
                path.rename(backup / "old" / path.relative_to(home))
        switching = True
        install(stage, backup, created)
        for path in targets:
            require(identity(path) == created[path], f"Replaced during installation: {path}")
        write_json(receipt, {
            "home": str(home), "checkout": str(repo), "revision": revision,
            "targets": {str(path): created[path] for path in targets},
        })
        created[receipt] = identity(receipt)
        (backup / "INSTALLED").touch()
    except BaseException:
        # Inspect actual names, not a counter: interruption can follow any rename.
        for sig in (signal.SIGINT, signal.SIGHUP, signal.SIGTERM):
            signal.signal(sig, signal.SIG_IGN)
        errors = []
        for path in reversed(paths):
            relative = path.relative_to(home)
            old = backup / "old" / relative
            try:
                if switching and existing(path):
                    require(path in created and identity(path) == created[path],
                            f"Unrecognized object left in place: {path}")
                    path.rename(backup / "failed" / relative)
                if existing(old):
                    require(not existing(path), f"Occupied during rollback: {path}")
                    old.rename(path)
            except (OSError, RuntimeError) as error:
                errors.append(str(error))
        # Derived caches are shared with other applications. Rebuild, never restore
        # a stale copy over unrelated updates made during the installation.
        if desktop in created:
            for command in indexes:
                try:
                    subprocess.run(command, check=True)
                except (OSError, subprocess.CalledProcessError) as error:
                    errors.append(str(error))
        require(not errors, f"Manual recovery required: {backup}: {'; '.join(errors)}")
        (backup / "RESTORED").touch()
        print(f"Previous targets restored; partial installation retained in {backup}/failed", file=sys.stderr)
        raise


def interrupted(signum, _frame):
    raise RuntimeError(f"Interrupted by signal {signum}")


if __name__ == "__main__":
    try:
        os.umask(0o077)
        signal.signal(signal.SIGHUP, interrupted)
        signal.signal(signal.SIGTERM, interrupted)
        lock = os.open(home, os.O_RDONLY | os.O_DIRECTORY)
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        previous, revision, before = preflight()
        if sys.argv[3] == "--check":
            print(f"These exact paths will be backed up under {backups} and replaced:")
            for path in targets + [receipt]:
                print(f"  {path}")
        else:
            switch(Path(sys.argv[3]), previous, revision, before)
    except (OSError, ValueError, KeyError, TypeError, RuntimeError, subprocess.CalledProcessError) as error:
        sys.exit(f"ERROR: {error}")
