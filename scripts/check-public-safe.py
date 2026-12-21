"""Check public setup files and commit messages without printing matched content."""

import argparse
import ipaddress
import os
from pathlib import Path
import re
import subprocess
import sys
from urllib.parse import unquote, urlsplit


# Exact matches only: a public hosting service can also host private subdomains.
PUBLIC_HOSTS = {
    'github.com', 'raw.githubusercontent.com', 'registry.npmjs.org',
    'localhost', 'example.com', 'example.org', 'example.net',
}
LOCAL_FILE = re.compile(
    r'(?:^|/)(?:\.env(?!\.example$)(?:\..*)?|auth\.json|\.?credentials\.json|'
    r'privacy\.deny|.*\.local\..*|history\.jsonl|(?:models|cliproxyapi)\.ya?ml|'
    r'secrets\..*|(?:sessions|terminal-sessions|telemetry|file-history|projects|logs|cache)/.*)$', re.I)
SECRET = re.compile(
    r'sk-[\w-]{20,}|github_pat_\w{20,}|gh[pousr]_\w{20,}|BEGIN [A-Z ]*PRIVATE KEY|'
    r'\b(?:refresh[_-]?token|access[_-]?token|client[_-]?secret|api[_-]?key|password|authorization)'
    r'''["']?\s*[:=]\s*["']?(?:bearer\s+)?[\w.~+/=-]{20,}''', re.I)
HOME_PATH = re.compile(r'(?<![\w.-])/(?:home|Users)/[^/\s\'\"`$<>]+|[a-z]:/+Users/[^/\s]+', re.I)
EMAIL = re.compile(r'[\w.+%-]+@[\w.-]+\.[a-z]{2,}\b', re.I)
URL = re.compile(r'''\b(?:https?|wss?|socks5h?|ftp|ssh|git|tcp)://[^\s/\'"`<>?#]+''', re.I)
# In prose, distinguish host names from extensions such as .md, .sh and .json.
HOST = re.compile(
    r'(?<![\w@.-])(?:[a-z0-9-]+\.)+(?:[a-z]{2,}(?=:\d)|'
    r'com|org|net|io|ai|dev|link|app|cloud|xyz|cn|me|co|cc|info|tech|site|'
    r'local|lan|home|corp|internal|private|arpa)(?![\w(-])', re.I)
IP = re.compile(r'(?<![\w.])(?:\d{1,3}\.){3}\d{1,3}(?![\w.])|(?<![\w:])[\da-f:]*:[\da-f:]*:[\da-f:]+', re.I)


def private_address(host):
    try:
        addr = ipaddress.ip_address(host)
    except ValueError:
        return False
    if addr.version == 6 and addr.ipv4_mapped:
        addr = addr.ipv4_mapped
    return not addr.is_global and not addr.is_loopback


def host_risk(host):
    name = host.lower().rstrip('.')
    if name in PUBLIC_HOSTS or name.endswith(('.invalid', '.example', '.example.com', '.example.org', '.example.net')):
        return None
    if private_address(name):
        return 'private network address'
    if name not in ('127.0.0.1', '::1'):
        return 'unapproved host'
    return None


def local_rules():
    state = Path(os.environ.get('CODING_AGENT_SETUPS_HOME') or Path.home() / '.coding-agent-setups')
    try:
        lines = (state / 'privacy.deny').read_text(encoding='utf-8').splitlines()
    except FileNotFoundError:
        return ()
    return tuple(s.casefold() for s in map(str.strip, lines) if s and not s.startswith('#'))


def risk(line, deny):
    text = unquote(line).replace('\\/', '/').replace('\\', '/')
    if SECRET.search(text):
        return 'possible credential'
    if HOME_PATH.search(text):
        return 'absolute home path'
    for match in URL.finditer(text):
        authority = match.group().split('://', 1)[1]
        if '@' in authority:
            return 'URL credentials'
        if authority.startswith(('$', '{', '<')):
            continue
        try:
            host = urlsplit(match.group()).hostname
        except ValueError:
            return 'invalid endpoint'
        issue = host_risk(host or '')
        if issue:
            return issue
    text = EMAIL.sub('', text)
    if deny:
        folded = text.casefold()
        if any(s in folded for s in deny):
            return 'local privacy rule'
    if any(private_address(m.group()) for m in IP.finditer(text)):
        return 'private network address'
    for m in HOST.finditer(text):
        issue = host_risk(m.group())
        if issue:
            return issue
    return None


def git(*args):
    return subprocess.check_output(['git', *args], stderr=subprocess.DEVNULL)


def files(staged):
    if staged:
        # Read Git's selected index, including partial commits and alternative indexes.
        entries = git('ls-files', '--stage', '-z').split(b'\0')
        with subprocess.Popen(['git', 'cat-file', '--batch'], stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE, stderr=subprocess.DEVNULL) as batch:
            for entry in entries:
                if not entry:
                    continue
                meta, path = entry.split(b'\t', 1)
                mode, oid, stage = meta.split()
                if stage != b'0' or mode == b'160000':
                    raise ValueError('Cannot scan an unmerged file or submodule')
                batch.stdin.write(oid + b'\n')
                batch.stdin.flush()
                found, kind, size = batch.stdout.readline().split()
                if found != oid or kind != b'blob':
                    raise ValueError('Missing blob')
                data = batch.stdout.read(int(size))
                if batch.stdout.read(1) != b'\n':
                    raise ValueError('Incomplete blob')
                yield os.fsdecode(path), data
            batch.stdin.close()
            if batch.wait():
                raise ValueError('Cannot read Git objects')
    else:
        paths = git('ls-files', '--cached', '--others', '--exclude-standard', '-z')
        for name in paths.split(b'\0'):
            if not name:
                continue
            path = Path(os.fsdecode(name))
            if path.is_symlink():
                yield str(path), os.readlink(path)
            elif path.exists():
                yield str(path), path.read_bytes()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument('--staged', action='store_true')
    modes.add_argument('--message', type=Path)
    args = parser.parse_args()
    deny = local_rules()
    inputs = [('commit message', args.message.read_bytes())] if args.message else files(args.staged)
    failed = False
    for name, data in inputs:
        reason = risk(name, deny)
        if reason or not name.isprintable():
            print('Blocked file name: ' + (reason or 'control character'), file=sys.stderr)
            failed = True
            continue
        if LOCAL_FILE.search(name):
            print(f'{name}: local-only file', file=sys.stderr)
            failed = True
            continue
        if isinstance(data, bytes):
            data = data.decode('utf-8')
        for number, line in enumerate(data.splitlines(), 1):
            reason = risk(line, deny)
            if reason:
                print(f'{name}:{number}: {reason}', file=sys.stderr)
                failed = True
    if not failed and not (args.staged or args.message):
        print('Privacy check passed.')
    return int(failed)


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (OSError, ValueError, subprocess.CalledProcessError):
        sys.exit('Privacy check could not read the Git snapshot, UTF-8 input or local rules. Aborting.')
