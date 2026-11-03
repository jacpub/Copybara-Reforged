"""Build and verify a Retail beta without network or credential access."""
import argparse
import hashlib
import io
import json
from pathlib import Path, PurePosixPath
import posixpath
import re
import subprocess
import xml.etree.ElementTree as ET
import zipfile


def require(condition, message):
    if not condition:
        raise ValueError(message)


def portable(name):
    parts = name.split('/')
    reserved = {'CON', 'PRN', 'AUX', 'NUL', *(f'COM{i}' for i in range(1, 10)),
                *(f'LPT{i}' for i in range(1, 10))}
    require(all(p and p not in ('.', '..') and not p.endswith((' ', '.'))
                and p.split('.')[0].upper() not in reserved
                and not re.search(r'[\x00-\x1f<>:"\\|?*]', p) for p in parts),
            f'Nonportable archive path: {name}')


def payload(root, version):
    require(bool(re.fullmatch(r'\d+\.\d+\.\d+-[A-Za-z0-9][A-Za-z0-9.-]*', version)),
            'Use the prepared prerelease version from the TOC')
    addon = root / 'Copybara'
    require(addon.is_dir() and not addon.is_symlink(), 'Missing regular Copybara directory')
    files = {}
    folded = set()

    def add(name, data):
        portable(name)
        require(name.casefold() not in folded, f'Duplicate/case-colliding path: {name}')
        folded.add(name.casefold())
        files[name] = data

    for p in sorted(addon.rglob('*')):
        require(not p.is_symlink() and not p.is_junction(), f'Linked source path: {p.name}')
        if p.is_dir():
            continue
        require(p.is_file(), f'Nonregular source path: {p.name}')
        name = p.relative_to(root).as_posix()
        portable(name)
        if p.name in ('Copybara_Vanilla.toc', 'Copybara_Wrath.toc'):
            continue
        require(p.suffix.lower() in ('.lua', '.xml', '.toc', '.png', '.tga', '.md', '.txt', '.ld', '.html', '.css'),
                f'Unexpected packaged file: {name}')
        require(p.suffix.lower() != '.toc' or p.parent != addon or name == 'Copybara/Copybara.toc',
                f'Unreviewed client TOC: {name}')
        add(name, p.read_bytes())
    toc = files['Copybara/Copybara.toc'].decode('utf-8')

    def field(key):
        values = re.findall(r'^## ' + re.escape(key) + r': ([^\r\n]+)', toc, re.M)
        require(len(values) == 1, f'Expected one TOC field: {key}')
        return values[0]

    require(field('Version') == version, 'Requested version differs from TOC')
    interface = field('Interface')
    require(interface in ('120105', '120105, 16001'),
            'Expected reviewed Retail interface 120105, optionally paired with Forever 16001')
    require(field('Title') == 'Copybara Reforged' and field('Author') == 'MickeyPickey'
            and field('SavedVariables') == 'CopybaraDB', 'Technical identity/credit changed')
    icon = field('IconTexture').replace('\\', '/')
    require(icon.startswith('Interface/AddOns/'), 'IconTexture must use an addon path')
    require(icon.removeprefix('Interface/AddOns/') in files, 'Missing packaged IconTexture')

    def check_reference(owner, entry):
        entry = entry.replace('\\', '/')
        require(not entry.startswith('/') and not re.match(r'^[A-Za-z]:', entry),
                f'Absolute load reference in {owner}')
        target = posixpath.normpath(str(PurePosixPath(owner).parent / entry))
        require(target.startswith('Copybara/') and target in files,
                f'Missing/escaping load reference: {owner}: {entry}')

    for line in toc.splitlines():
        line = line.strip()
        if line and not line.startswith('#'):
            check_reference('Copybara/Copybara.toc', line)
    for name, data in files.items():
        if name.endswith('.xml'):
            for node in ET.fromstring(data).iter():
                if node.tag.rsplit('}', 1)[-1] in ('Include', 'Script') and 'file' in node.attrib:
                    check_reference(name, node.attrib['file'])
    notes_path = root / 'docs' / 'releases' / f'{version}.md'
    for p in (root / 'NOTICE.txt', notes_path):
        require(p.is_file() and not p.is_symlink() and p.resolve().is_relative_to(root),
                f'Missing regular notice/notes: {p.name}')
    notes = notes_path.read_text(encoding='utf-8')
    require(notes.splitlines()[0] == f'# Copybara Reforged {version}', 'Release notes/version mismatch')
    add('Copybara/NOTICE.txt', (root / 'NOTICE.txt').read_bytes())
    add('Copybara/REFORGED-CHANGELOG.md', notes_path.read_bytes())
    return files, notes


def publication_guard(root, version):
    def git(*args):
        return subprocess.check_output(['git', *args], cwd=root, text=True).strip()
    require(git('branch', '--show-current') == 'main', 'Uploads require main')
    require(not git('status', '--porcelain', '--untracked-files=all'), 'Uploads require a clean checkout')
    head = git('rev-parse', 'HEAD')
    require(git('rev-parse', f'refs/tags/v{version}^{{commit}}') == head,
            'Uploads require an existing version tag exactly at HEAD')
    return head


def build(root, version, output, publish_check=False):
    root, output = root.resolve(), output.resolve()
    require(not output.is_relative_to(root / 'Copybara'), 'Output cannot be inside addon source')
    files, notes = payload(root, version)
    commit = publication_guard(root, version) if publish_check else None
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, 'w', compression=zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for name, data in sorted(files.items()):
            info = zipfile.ZipInfo(name, (1980, 1, 1, 0, 0, 0))
            info.create_system = 3
            info.external_attr = 0o100644 << 16
            info.compress_type = zipfile.ZIP_DEFLATED
            z.writestr(info, data, compresslevel=9)
    archive = buffer.getvalue()
    with zipfile.ZipFile(io.BytesIO(archive)) as z:
        require(z.testzip() is None, 'ZIP CRC failure')
        require(len(z.namelist()) == len(set(z.namelist())) == len(files), 'Duplicate ZIP entries')
        require({n: z.read(n) for n in z.namelist()} == files, 'ZIP/source mismatch')
    artifacts = {
        f'Copybara-Reforged-{version}-Retail.zip': archive,
        'curseforge-metadata.json': (json.dumps({
            'displayName': f'Copybara Reforged {version}', 'changelog': notes,
            'changelogType': 'markdown', 'releaseType': 'beta',
            'gameVersionNames': ['12.1.5']}, indent=2) + '\n').encode(),
        'wago-metadata.json': (json.dumps({
            'label': version, 'stability': 'beta', 'changelog': notes,
            'supported_retail_patch': '12.1.5'}, indent=2) + '\n').encode(),
    }
    manifest = {'version': version, 'channel': 'beta', 'client': 'Retail',
                'interface': 120105, 'publication_checked_commit': commit,
                'files': [{'path': n, 'bytes': len(b), 'sha256': hashlib.sha256(b).hexdigest()}
                          for n, b in sorted(files.items())],
                'archive_sha256': hashlib.sha256(archive).hexdigest()}
    artifacts['manifest.json'] = (json.dumps(manifest, indent=2) + '\n').encode()
    # Validate all existing outputs before writing any of this build.
    for name, data in artifacts.items():
        dest = output / name
        require(not dest.is_symlink(), 'Linked output path')
        require(not dest.exists() or dest.read_bytes() == data, f'Refusing different existing output: {name}')
    output.mkdir(parents=True, exist_ok=True)
    for name, data in artifacts.items():
        dest = output / name
        if not dest.exists():
            with dest.open('xb') as handle:
                handle.write(data)
    return manifest


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--root', type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument('--version', required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--publish-check', action='store_true')
    args = parser.parse_args()
    try:
        result = build(args.root, args.version, args.output, args.publish_check)
    except (ValueError, OSError, KeyError, ET.ParseError, subprocess.CalledProcessError) as exc:
        parser.exit(1, f'Package rejected: {exc}\n')
    print(json.dumps({'files': len(result['files']), 'archive_sha256': result['archive_sha256'],
                      'publication_checked_commit': result['publication_checked_commit']}))
