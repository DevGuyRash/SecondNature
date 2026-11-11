#!/usr/bin/env python3
"""Record fixed per-setting App and settings-form contracts without claiming live QA."""

import argparse
from collections import Counter
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'tools'))
import build
import completion

CONTRACT = ROOT / 'tests/acceptance/settings-contract.json'
LUA = ROOT / 'tests/acceptance/settings-facets.lua'
EFFECTS = ROOT / 'tests/acceptance/settings-effects.lua'
CONSUMERS = ROOT / 'tests/acceptance/settings-consumers.lua'
BOOTSTRAP = ROOT / 'tests/acceptance/settings-bootstrap.lua'
FACETS = {'default', 'change', 'invalid', 'persist', 'reset', 'unsupported'}


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def check_contract(value):
    if value.get('schema') != 1 or not value.get('oraclePolicy'):
        raise ValueError('A fixed, sourced expectations contract is required')
    rows = value.get('settings', [])
    keys = [row['key'] for row in rows]
    if not keys or len(keys) != len(set(keys)):
        raise ValueError('The settings contract contains missing or duplicate keys')
    for row in rows:
        if row['type'] not in {'enum', 'boolean', 'number', 'integer', 'string', 'shortcut'}:
            raise ValueError('Unknown contract type for ' + row['key'])
        if row['default'] == row['change'] or not row['invalid'] or not row['defaultProvenance']:
            raise ValueError('Each setting needs distinct change, invalid cases, and default provenance')
        if not row['scopes'] or not set(row['scopes']) <= {'global', 'world', 'session'}:
            raise ValueError('Invalid scopes for ' + row['key'])
    required = value.get('consumerEffects', [])
    unsupported = value.get('unsupportedConsumers', {})
    if (not value.get('consumerPolicy') or len(required) != len(set(required))
            or set(required) & set(unsupported) or set(required) | set(unsupported) != set(keys)
            or any(not isinstance(reason, str) or not reason for reason in unsupported.values())):
        raise ValueError('Every setting needs a consumer expectation or an explicit unsupported reason')
    return keys


def collect(output, keys):
    results = {}
    for line in output.splitlines():
        if line.startswith('SETTINGS_RECEIPT '):
            row = json.loads(line.removeprefix('SETTINGS_RECEIPT '))
            key, result = row['key'], row['result']
            if key not in keys or key in results:
                raise ValueError('Unexpected or duplicate receipt ' + key)
            assertions = result['assertions']
            if {item['facet'] for item in assertions} != FACETS:
                raise ValueError('Missing setting facets for ' + key)
            for item in assertions:
                if item['passed'] is not True or item['actual'] != item['expected']:
                    raise ValueError('Failed settings assertion ' + key + ' ' + item['name'])
            results[key] = result
    effect_keys = set()
    for line in output.splitlines():
        if line.startswith('SETTINGS_EFFECT '):
            row = json.loads(line.removeprefix('SETTINGS_EFFECT '))
            item = row['assertion']
            key = row['key']
            if key not in results or item.get('passed') is not True or item['actual'] != item['expected']:
                raise ValueError('Invalid consumer-effect receipt ' + key)
            results[key]['assertions'].append(item)
            effect_keys.add(key)
    expected_effects = set(json.loads(CONTRACT.read_text(encoding='utf-8'))['consumerEffects'])
    if effect_keys != expected_effects:
        raise ValueError('Missing or unexpected required consumer effects ' + str(effect_keys ^ expected_effects))
    if set(results) != set(keys):
        raise ValueError('Incomplete receipts, missing ' + ', '.join(sorted(set(keys) - set(results))))
    unsupported = json.loads(CONTRACT.read_text(encoding='utf-8'))['unsupportedConsumers']
    for key, result in results.items():
        result['consumerQualification'] = ({'status': 'unsupported', 'reason': unsupported[key]} if key in unsupported
                                           else {'status': 'observed', 'scope': 'Declared synthetic consumer fixtures. Live game effects remain pending.'})
        result['consumerAssertions'] = sum('effectContext' in item for item in result['assertions'])
        result['facetQualification'] = {
            'default': 'Observed fixed values and actual editor fields in the declared test context. Rendered default remains pending.',
            'change': 'Observed App, form callbacks, and explicit preset import. Only enumerated consumerAssertions exercise downstream effects. Live input and effects remain pending.',
            'invalid': 'Observed public input rejection and invalid saved-override fallback without layer mutation.',
            'persist': 'Observed production Storage codec plus new App construction with in-memory file I/O. Native files and actual restart or reconnect remain pending.',
            'reset': 'Observed scope-local reset and new App construction. Live reset controls remain pending.',
            'unsupported': 'Observed declared per-setting editor gates with capabilities absent. Other downstream unavailable behavior remains pending.'}
    return results


def run(command, cwd, log, timeout):
    started = time.monotonic()
    result = subprocess.run(command, cwd=cwd, text=True, capture_output=True, timeout=timeout)
    output = result.stdout + result.stderr
    log.write_text(output, encoding='utf-8')
    return result.returncode, output, time.monotonic() - started


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--evidence', type=Path, required=True)
    parser.add_argument('--game', type=Path)
    parser.add_argument('--expected-jar-sha256')
    args = parser.parse_args()
    evidence = args.evidence.expanduser().resolve()
    if evidence.exists() and any(evidence.iterdir()):
        parser.error('Use a fresh evidence directory')
    if args.expected_jar_sha256 and not args.game:
        parser.error('--expected-jar-sha256 requires --game')
    evidence.mkdir(parents=True, exist_ok=True)
    value = json.loads(CONTRACT.read_text(encoding='utf-8'))
    keys = check_contract(value)
    fingerprint = completion.runtime_fingerprint()
    package = build.build(evidence / 'KnoxAtlas.zip')
    source_hashes = {str(path.relative_to(ROOT)): digest(path) for path in [CONTRACT, LUA, EFFECTS, CONSUMERS, BOOTSTRAP, Path(__file__), ROOT / 'tools/build.py', ROOT / 'tools/completion.py', ROOT / 'tests/native/run.py', ROOT / 'tests/native/KahluaProbe.java', ROOT / 'PRD.md', ROOT / 'docs/approved-scope.md', ROOT / 'docs/settings-verification.md', ROOT / 'Contents/mods/KnoxAtlas/42/media/lua/client/KnoxAtlas.lua', *(ROOT / ('Contents/mods/KnoxAtlas/42/media/lua/client/KnoxAtlas/' + name + '.lua') for name in ['Settings', 'App', 'UI', 'Storage', 'MapOverlay'])]}
    (evidence / 'settings-contract.json').write_text(json.dumps(value, indent=2) + '\n', encoding='utf-8')
    outcomes = {}
    with tempfile.TemporaryDirectory(prefix='settings-contract-') as scratch:
        wrapper = Path(scratch) / 'settings-facets.lua'
        payload = CONTRACT.read_text(encoding='utf-8')
        if ']====]' in payload:
            raise ValueError('Unsupported Lua long-string delimiter in fixed contract')
        modules = ROOT / 'Contents/mods/KnoxAtlas/42/media/lua/client'
        wrapper.write_text('if package then package.path=' + json.dumps(str(modules / '?.lua') + ';') + '..package.path end\n'
                           + 'SETTINGS_CONTRACT=assert(require("KnoxAtlas/Json").decode([====[' + payload + ']====]))\n'
                           + LUA.read_text(encoding='utf-8') + EFFECTS.read_text(encoding='utf-8') + CONSUMERS.read_text(encoding='utf-8') + BOOTSTRAP.read_text(encoding='utf-8') + '\nreturn \"PASS settings acceptance\"\n', encoding='utf-8')
        lua = shutil.which('lua5.1')
        if not lua:
            raise ValueError('lua5.1 is required for the portable setting contracts')
        lanes = [('domain', [lua, str(wrapper)], ROOT)]
        if args.game:
            command = [sys.executable, str(ROOT / 'tests/native/run.py'), '--game', str(args.game.expanduser().resolve()), '--evidence', str(evidence / 'native-engine'), '--timeout', '600']
            if args.expected_jar_sha256:
                command += ['--expected-jar-sha256', args.expected_jar_sha256]
            command.append(str(wrapper))
            lanes.append(('native', command, ROOT))
        for context, command, cwd in lanes:
            code, output, duration = run(command, cwd, evidence / (context + '.log'), 660)
            if code:
                raise ValueError(context + ' settings contract failed, see ' + str(evidence / (context + '.log')))
            results = collect(output, keys)
            receipt = {'schema': 1, 'context': context, 'runtimeFingerprint': fingerprint,
                       'packageSha256': package['sha256'], 'build': '42.22.2 Stable target',
                       'engineJarSha256': digest(args.game.expanduser().resolve() / 'projectzomboid.jar') if context == 'native' else None,
                       'settings': results, 'sourceHashes': source_hashes,
                       'coverage': {'facetAssertions': dict(Counter(item['facet'] for row in results.values() for item in row['assertions'])), 'consumerSettings': sum(row['consumerAssertions'] > 0 for row in results.values()), 'consumerAssertions': sum(row['consumerAssertions'] for row in results.values()), 'unsupportedConsumers': len(value['unsupportedConsumers'])},
                       'durationSeconds': duration, 'recordedAt': datetime.now(timezone.utc).isoformat(),
                       'qualification': {'complete': False, 'liveSettingsQualified': 0, 'scope': 'Real App.dispatch and Workspace.editSetting callbacks with synthetic game and form widgets. Storage codec persists into disposable in-memory files. Native lane uses the installed Kahlua engine without launching a game.',
                                         'pending': ['Per-setting consumer effects through normal game input', 'Native filesystem plus client restart and reconnect', 'Singleplayer, dedicated normal client, and hosted multiplayer', 'Rendered unsupported states, keyboard and controller paths']}}
            receipt_path = evidence / (context + '-receipt.json')
            receipt_path.write_text(json.dumps(receipt, indent=2, allow_nan=False) + '\n', encoding='utf-8')
            outcomes[context] = {'status': 'pass', 'settings': len(results), 'assertions': sum(len(row['assertions']) for row in results.values()),
                                 'consumerSettings': receipt['coverage']['consumerSettings'], 'consumerAssertions': receipt['coverage']['consumerAssertions'],
                                 'receipt': receipt_path.name, 'sha256': digest(receipt_path)}
    if completion.runtime_fingerprint() != fingerprint:
        raise ValueError('Runtime source changed during settings verification')
    if source_hashes != {name: digest(ROOT / name) for name in source_hashes}:
        raise ValueError('Verification source changed during settings verification')
    report = {'schema': 1, 'complete': False, 'runtimeFingerprint': fingerprint, 'packageSha256': package['sha256'],
              'sourceHashes': source_hashes, 'contexts': outcomes,
              'scope': 'Six contract facets for every setting, downstream effects for every supported setting, and explicit unsupported-control gates. These receipts do not complete the PRD real-game requirement.',
              'liveSettingsPending': keys}
    (evidence / 'report.json').write_text(json.dumps(report, indent=2) + '\n', encoding='utf-8')
    print(json.dumps(report, indent=2))
    return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, subprocess.SubprocessError) as failure:
        print(str(failure), file=sys.stderr)
        raise SystemExit(1)
