#!/usr/bin/env python3
"""Sync app/Translations/MONEI Payments.es-ES.xlf with the generated MONEI Payments.g.xlf.

Usage:
  python3 scripts/sync-xlf.py <MONEI Payments .app or .g.xlf>          write the es-ES file, then check it
  python3 scripts/sync-xlf.py --check <MONEI Payments .app or .g.xlf>  check only

The compiler writes the .g.xlf into the .app package (Translations/), so the Apps artifact of a CI run works
as input. Targets are kept by trans-unit id. New units get an empty target. The check fails on an empty target,
a target whose source changed, a %1 placeholder set that differs from the source, an option caption with
another number of commas, and an id that the .g.xlf no longer has.
"""
import re
import sys
import zipfile
from io import BytesIO
from pathlib import Path
from xml.etree import ElementTree as ET
from xml.sax.saxutils import escape, quoteattr

NS = {'x': 'urn:oasis:names:tc:xliff:document:1.2'}
XML_NS = '{http://www.w3.org/XML/1998/namespace}'
TARGET_FILE = Path(__file__).resolve().parent.parent / 'app' / 'Translations' / 'MONEI Payments.es-ES.xlf'
TARGET_LANGUAGE = 'es-ES'


def read_generated(path: Path) -> bytes:
    data = path.read_bytes()
    if path.suffix.lower() != '.app':
        return data
    # A .app file is a NAVX header followed by a zip package.
    package = zipfile.ZipFile(BytesIO(data[data.find(b'PK\x03\x04'):]))
    names = [n for n in package.namelist() if n.startswith('Translations/') and n.endswith('.g.xlf')]
    if len(names) != 1:
        sys.exit(f'Expected one Translations/*.g.xlf in {path}, found {names}')
    return package.read(names[0])


def parse_units(data: bytes) -> list[dict]:
    root = ET.fromstring(data)
    units = []
    for unit in root.iterfind('.//x:trans-unit', NS):
        target = unit.find('x:target', NS)
        units.append({
            'id': unit.get('id'),
            'attrib': {k.replace(XML_NS, 'xml:'): v for k, v in unit.attrib.items() if k != 'id'},
            'source': unit.findtext('x:source', '', NS),
            'target': '' if target is None else (target.text or ''),
            'state': '' if target is None else target.get('state', ''),
            'notes': [(n.attrib, n.text or '') for n in unit.iterfind('x:note', NS)],
        })
    return units


def note_text(unit: dict) -> str:
    return next((text for attrib, text in unit['notes'] if attrib.get('from') == 'Xliff Generator'), unit['id'])


def find_problems(generated: list[dict], translated: list[dict]) -> list[str]:
    generated_ids = {u['id'] for u in generated}
    by_id = {u['id']: u for u in translated}
    problems = [f'Not in the .g.xlf: {u["id"]}' for u in translated if u['id'] not in generated_ids]
    for unit in generated:
        name = note_text(unit)
        other = by_id.get(unit['id'])
        if other is None or not other['target'].strip():
            problems.append(f'No translation: {name}: {unit["source"]}')
            continue
        if other['source'] != unit['source']:
            problems.append(f'Source changed, translate again: {name}: {unit["source"]}')
        if sorted(re.findall(r'%\d+', unit['source'])) != sorted(re.findall(r'%\d+', other['target'])):
            problems.append(f'Placeholders differ: {name}: {other["target"]}')
        if name.endswith('OptionCaption') and unit['source'].count(',') != other['target'].count(','):
            problems.append(f'Option count differs: {name}: {other["target"]}')
    return problems


def render(generated_data: bytes, generated: list[dict], targets: dict[str, tuple[str, str]]) -> str:
    original = re.search(rb'original="([^"]*)"', generated_data).group(1).decode()
    lines = [
        '<?xml version="1.0" encoding="utf-8"?>',
        '<xliff version="1.2" xmlns="urn:oasis:names:tc:xliff:document:1.2" '
        'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" '
        'xsi:schemaLocation="urn:oasis:names:tc:xliff:document:1.2 xliff-core-1.2-transitional.xsd">',
        f'  <file datatype="xml" source-language="en-US" target-language="{TARGET_LANGUAGE}" original={quoteattr(original)}>',
        '    <body>',
        '      <group id="body">',
    ]
    for unit in generated:
        attrs = ''.join(f' {k}={quoteattr(v)}' for k, v in unit['attrib'].items())
        lines.append(f'        <trans-unit id={quoteattr(unit["id"])}{attrs}>')
        lines.append(f'          <source>{escape(unit["source"])}</source>')
        target, source = targets.get(unit['id'], ('', ''))
        if target and source == unit['source']:
            lines.append(f'          <target state="translated">{escape(target)}</target>')
        elif target:
            lines.append(f'          <target state="needs-review-translation">{escape(target)}</target>')
        else:
            lines.append('          <target state="needs-translation"></target>')
        for attrib, text in unit['notes']:
            note_attrs = ''.join(f' {k}={quoteattr(v)}' for k, v in attrib.items())
            lines.append(f'          <note{note_attrs}>{escape(text)}</note>')
        lines.append('        </trans-unit>')
    lines += ['      </group>', '    </body>', '  </file>', '</xliff>', '']
    return '\n'.join(lines)


def main() -> None:
    args = sys.argv[1:]
    is_check_only = bool(args) and args[0] == '--check'
    if is_check_only:
        args = args[1:]
    if len(args) != 1:
        sys.exit(__doc__)

    generated_data = read_generated(Path(args[0]))
    generated = parse_units(generated_data)
    translated = parse_units(TARGET_FILE.read_bytes()) if TARGET_FILE.exists() else []

    if not is_check_only:
        targets = {u['id']: (u['target'], u['source']) for u in translated}
        TARGET_FILE.parent.mkdir(parents=True, exist_ok=True)
        TARGET_FILE.write_text(render(generated_data, generated, targets), encoding='utf-8')
        translated = parse_units(TARGET_FILE.read_bytes())

    problems = find_problems(generated, translated)
    for problem in problems:
        print(problem)
    print(f'{len(generated)} units, {len(problems)} problems')
    sys.exit(1 if problems else 0)


if __name__ == '__main__':
    main()
