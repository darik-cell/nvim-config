#!/usr/bin/env bash
# Exercise a COPY of the entry point with a synthetic checkout, HOME, OS and PATH.
set -Eeuo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
/usr/bin/python3 -IB - <<'PY'
import json
from pathlib import Path
import shutil
import stat
import subprocess
import tempfile


mock = r'''#!/bin/bash
set -eu
cmd=${0##*/}
printf '%s\n' "$cmd" >> "$LOG"
case "$cmd" in
  uname) echo "${ARCH:-x86_64}" ;;
  git)
    if [[ $4 == status ]]; then echo "${DIRTY:-}"; else read -r rev < "$3/.git/HEAD"; echo "$rev"; fi ;;
  pgrep) exit "${PGREP:-1}" ;;
  node) echo v20.0.0 ;;
  curl)
    : > "$9"
    if [[ -n ${REPLACE_PARENT:-} && ! -L $HOME/.local ]]; then /usr/bin/ln -s "$REPLACE_PARENT" "$HOME/.local"; fi ;;
  sha256sum) read -r hash path; [[ ${#hash} == 64 && -f $path ]] ;;
  tar)
    dest=${!#}
    mkdir -p "$dest/bin"
    case $dest in
      */nvim) /usr/bin/cp "$MOCK" "$dest/bin/nvim" ;;
      */kitty)
        /usr/bin/cp "$MOCK" "$dest/bin/kitty"
        /usr/bin/cp "$MOCK" "$dest/bin/kitten"
        mkdir -p "$dest/share/applications"
        printf 'Exec=kitty %%U\nTryExec=kitty\nIcon=kitty\n' > "$dest/share/applications/kitty.desktop" ;;
      */font) echo font > "$dest/font.ttf" ;;
    esac ;;
  gzip) printf '#!/bin/bash\nexit 0\n' ;;
  cp)
    dest=${!#}
    if [[ $FAIL == copy && $dest == */kitty.app || $FAIL == snapshots && $dest == */crash-sessions ]]; then
      mkdir -p "$dest"; echo partial > "$dest/partial"; exit 31
    fi
    /usr/bin/cp "$@"
    if [[ $FAIL == link && $dest == */FiraCodeNerdFont ]]; then echo foreign > "$HOME/.local/bin/kitty"; fi ;;
  nvim)
    [[ $1 != --version ]] || exit 0
    [[ $4 == --cmd && $5 == 'lua vim.g.configs_bootstrap=true' ]]
    echo new > "$HOME/.local/share/nvim/changes"
    if [[ $* == *Lazy* ]]; then cmd=lazy; else cmd=bootstrap; fi ;;
  verify.sh)
    [[ -L $HOME/.config/nvim && -e $HOME/.local/share/nvim/changes ]]
    [[ ! -e $HOME/.local/state/nvim/crash-sessions ]]
    if [[ $FAIL == replace ]]; then echo foreign > "$HOME/.local/share/applications/kitty.desktop"; fi ;;
  update-desktop-database|fc-cache)
    if [[ $FAIL == cache-persistent && $cmd == fc-cache ]]; then exit 31; fi
    # Fail once during install, let rollback rebuild the index.
    if [[ $FAIL == "$cmd" && $(/usr/bin/grep -c "^$cmd$" "$LOG") == 1 ]]; then exit 30; fi
    exit 0 ;;
  kitty|desktop-file-validate) ;;
  *) echo "Unexpected application: $cmd" >&2; exit 99 ;;
esac
if [[ $FAIL == "$cmd" ]]; then exit 30; fi
'''


def checkout(name):
    root = home / name
    for path in ('.git', '.config/nvim', '.config/kitty', 'scripts/install'):
        (root / path).mkdir(parents=True)
    for path in ('.git/HEAD', '.config/nvim/init.lua', '.config/kitty/kitty.conf'):
        (root / path).write_text(name + '\n')
    shutil.copy('scripts/install/switch.py', root / 'scripts/install')
    # No host discovery or staging outside this fixture, even on non-Ubuntu hosts.
    script = Path('install.sh').read_text().replace('/etc/os-release', str(os_release))
    script = script.replace('/etc/ssl/certs/ca-certificates.crt', str(os_release))
    script = script.replace('/tmp/configs-bootstrap.', '"${HOME}"/configs-bootstrap.')
    (root / 'install.sh').write_text(script)
    shutil.copy(tool, root / 'verify.sh')
    return root


def run(root, arg='--yes', *, code=0, answer='', **env):
    log.write_text('')
    command = ['/bin/bash', 'install.sh'] + ([arg] if arg else [])
    result = subprocess.run(command, cwd=root, input=answer, text=True, timeout=10,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            env={'HOME': str(home), 'PATH': str(tools), 'LOG': str(log),
                                 'MOCK': str(tool), 'FAIL': '', **env})
    assert result.returncode == code, (result.returncode, result.stdout)
    if arg == '--check':
        assert 'curl' not in log.read_text()
    return result.stdout


def snapshot():
    # Includes the old checkout, receipt, runtime contents and symlinks themselves.
    result = {}
    for path in home.rglob('*'):
        if path.is_relative_to(backups):
            continue
        info = path.lstat()
        value = path.readlink() if path.is_symlink() else None if path.is_dir() else path.read_bytes()
        result[path] = (info.st_ino, info.st_mode, value)
    return result


with tempfile.TemporaryDirectory(prefix='configs-test-', dir='/tmp') as tmp:
    tmp = Path(tmp)
    home = tmp / 'test home'
    backups = home / '.configs-backups'
    tools = tmp / 'tools'
    tools.mkdir()
    log = tmp / 'calls'
    tool = tools / 'mock'
    tool.write_text(mock)
    tool.chmod(0o755)
    for name in 'bash dirname sed sort mkdir mktemp chmod rm python3'.split():
        (tools / name).symlink_to('/usr/bin/' + name)
    for name in ('cp uname curl git pgrep tar gzip xz cc rg node fc-cache fc-match '
                 'xdg-open desktop-file-validate update-desktop-database wl-copy wl-paste xclip sha256sum').split():
        (tools / name).symlink_to(tool)
    os_release = tmp / 'os-release'
    os_release.write_text('ID=ubuntu\nVERSION_ID=24.04\n')
    old = checkout('old')
    new = checkout('new')
    before = snapshot()
    assert 'CHECK_OK' in run(old, '--check')
    assert 'Cancelled' in run(old, '', answer='no\n')
    assert 'local changes' in run(old, '--check', DIRTY=' M changed', code=1)
    for status in ('0', '2'):
        assert 'pgrep' in run(old, '--check', PGREP=status, code=1)
    for command, package in [('xclip', 'xclip'), ('node', 'nodejs'), ('cc', 'build-essential'), ('rg', 'ripgrep')]:
        (tools / command).unlink()
        assert package in run(old, '--check', code=20)
        (tools / command).symlink_to(tool)
    for invalid in (tmp, old, backups, home / '.cache', home / '..' / 'escape'):
        run(old, '--check', XDG_CONFIG_HOME=str(invalid), code=1)
    for path, target in [(home / '.local', old), (home / '.config', tmp), (backups, tmp)]:
        path.symlink_to(target)
        run(old, '--check', code=1)
        path.unlink()
    assert snapshot() == before and not backups.exists()
    (home / '.config').mkdir()
    unknown = home / '.config/nvim'
    unknown.symlink_to(tmp / 'unknown')
    assert 'Unknown' in run(old, code=1) and unknown.is_symlink()
    unknown.unlink()
    assert not backups.exists()
    run(old, FAIL='sha256sum', code=30)
    assert 'Unsafe parent' in run(old, REPLACE_PARENT=str(tmp), code=1)
    (home / '.local').unlink()
    assert not backups.exists()
    print('OK: check, cancel, packages, dirty checkout, sessions, unsafe paths and archive failure')

    assert 'Previous targets restored' in run(old, FAIL='verify.sh', code=1)
    failed, = backups.iterdir()
    first_plan = json.loads((failed / 'manifest.json').read_text())['targets']
    assert first_plan and all(old is None and not (home / path).exists() and not (home / path).is_symlink()
                              for path, old in first_plan.items())
    run(old, '', answer='DELETE\n')
    assert unknown.readlink() == old / '.config/nvim'
    assert 'Overlapping' in run(old, '--check', code=1)
    snapshot_file = home / '.local/state/nvim/crash-sessions/unsaved.json'
    snapshot_file.parent.mkdir()
    snapshot_file.write_text('unsaved')
    (home / '.local/share/nvim/changes').write_text('old data')
    foreign = home / '.local/bin/unrelated'
    foreign.write_text('keep')
    (old / '.git/HEAD').write_text('changed\n')
    assert 'Previous checkout' in run(new, '--check', code=1)
    (old / '.git/HEAD').write_text('old\n')
    incomplete = backups / 'run-incomplete'
    incomplete.mkdir()
    assert 'Unfinished' in run(new, '--check', code=1)
    incomplete.rmdir()
    # The first four directories can move, then the config links cannot.
    (home / '.config').chmod(0o500)
    before = snapshot()
    try:
        assert 'Previous targets restored' in run(new, code=1)
        assert snapshot() == before
    finally:
        (home / '.config').chmod(0o700)
    print('OK: changed revision, interrupted-run guard and partial backup rollback')
    before = snapshot()
    for failure in ('copy', 'desktop-file-validate', 'update-desktop-database', 'fc-cache',
                    'lazy', 'bootstrap', 'verify.sh', 'snapshots'):
        prior = set(backups.iterdir())
        output = run(new, FAIL=failure, code=1)
        assert 'Previous targets restored' in output, output
        assert before == snapshot(), failure
        backup, = set(backups.iterdir()) - prior
        assert (backup / 'RESTORED').exists() and (backup / 'failed/.local/opt/nvim-0.12.6/bin/nvim').exists()
        if failure != 'copy':
            assert log.read_text().splitlines()[-2:] == ['update-desktop-database', 'fc-cache']
        print('OK: restored after', failure)

    for failure, relative in [('link', '.local/bin/kitty'), ('replace', '.local/share/applications/kitty.desktop'),
                              ('cache-persistent', None)]:
        prior = set(backups.iterdir())
        output = run(new, FAIL=failure, code=1)
        backup, = set(backups.iterdir()) - prior
        assert 'Manual recovery required' in output and not (backup / 'RESTORED').exists(), output
        assert 'Unfinished' in run(new, '--check', code=1)
        if relative:
            path = home / relative
            assert 'Unrecognized object' in output and path.read_text() == 'foreign\n'
            assert not (backup / 'failed' / relative).exists()
            # Simulate the operator resolving a conflict in this disposable HOME.
            path.unlink()
            (backup / 'old' / relative).rename(path)
        assert snapshot() == before
        (backup / 'RESTORED').touch()
        print('OK: manual recovery guard after', failure)

    prior = set(backups.iterdir())
    run(new, ARCH='aarch64')
    backup, = set(backups.iterdir()) - prior
    manifest = json.loads((backup / 'manifest.json').read_text())
    assert manifest['previous_revision'] == 'old' and manifest['revision'] == 'new'
    assert manifest['targets']['.config/nvim']['link'] == str(old / '.config/nvim')
    assert stat.S_IMODE(backup.stat().st_mode) == 0o700
    assert stat.S_IMODE((backup / 'manifest.json').stat().st_mode) == 0o600
    assert (backup / 'INSTALLED').exists() and unknown.readlink() == new / '.config/nvim'
    assert (backup / 'old/.config/nvim').readlink() == old / '.config/nvim'
    assert (backup / 'old/.local/share/nvim/changes').read_text() == 'old data'
    assert (backup / 'old' / snapshot_file.relative_to(home)).read_text() == snapshot_file.read_text() == 'unsaved'
    assert foreign.read_text() == 'keep'
    assert (old / '.git/HEAD').read_text() == 'old\n'
    assert (old / '.config/nvim/init.lua').read_text() == 'old\n'
    assert 'CHECK_OK' in run(old, '--check')
    unknown.unlink()
    unknown.symlink_to(tmp)
    assert 'Unknown' in run(old, '--check', code=1) and unknown.readlink() == tmp
    print('OK: fresh install, switch, backups, snapshots and replaced-target refusal (simulated)')
PY
