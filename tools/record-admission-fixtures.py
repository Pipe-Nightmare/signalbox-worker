#!/usr/bin/env python3
"""Record labelled admission fixtures from the pinned private lease backend.

    python3 -B tools/record-admission-fixtures.py --scratch <owned-temporary-directory>

Each fixture is the pinned backend's own answers to a fixed scenario, taken through its
real `serve_worker` line transport in an isolated lease root. Host identity, process
table, simulator inventory, clock and tokens are injected fixture values, so no
simulator, live lease root or enrollment is read or changed. The Worker replays these
transcripts; it refuses the exchange when its own request differs from the recorded one.
Re-run after a reviewed re-pin of `AuthoritativeLeaseObserver.sourceHash` and read the diff.

    python3 -B tools/record-admission-fixtures.py --scratch <dir> --tool-root <selected> \
        --compare-tool-root <previous> --compare-revision <previous revision>

With a previous checkout, every admission and recovery exchange is recorded from both
scripts and the run stops if any answer differs. Both producers are then given the same
enrolled readiness inputs, and `lease-producers.json` keeps both observations so the
hosted tests can compare them and refuse the previous digest.
"""
import argparse
import hashlib
import importlib.util
import io
import json
from pathlib import Path
import re
import sys
import os
import tempfile
import uuid

REPO = Path(__file__).resolve().parent.parent
PIN = REPO / 'Services/WorkerService/ReadinessCollector.swift'
HOST = {'machine_id': 'fixture-physical-host', 'execution_uid': 501,
        'boot_session_id': 'fixture-boot', 'pid': 4242, 'process_start': 'fixture-start'}
A, B, U = (str(uuid.UUID(int=value)).upper() for value in (1, 2, 0xAA))
CONTROLLER, LOCAL = 'Unit partition 1 of 2 — supplied title', 'Local simulator job'


def attempt(number):
    return str(uuid.UUID(int=0x5050 + number))


# (note, inventory states, step). A step is origin, attempt key, action, UDID and label.
SCENARIOS = {
    'competing': [
        ('Controller request arrives while an unmanaged local simulator is booted',
         {U: 'Booted', A: 'Shutdown', B: 'Shutdown'}, ('controller', 1, 'acquire', A, CONTROLLER)),
        ('A local request for another simulator joins the same queue',
         {U: 'Booted', A: 'Shutdown', B: 'Shutdown'}, ('local', 2, 'acquire', B, LOCAL)),
        ('The second request polls and keeps its ticket',
         {U: 'Booted', A: 'Shutdown', B: 'Shutdown'}, ('local', 2, 'poll', B, LOCAL)),
        ('The unmanaged simulator shuts down; the second request is still behind the first',
         {U: 'Shutdown', A: 'Shutdown', B: 'Shutdown'}, ('local', 2, 'poll', B, LOCAL)),
        ('The first request takes the only place',
         {U: 'Shutdown', A: 'Shutdown', B: 'Shutdown'}, ('controller', 1, 'poll', A, CONTROLLER)),
        ('Its simulator is in use; the second request keeps waiting',
         {U: 'Shutdown', A: 'Booted', B: 'Shutdown'}, ('local', 2, 'poll', B, LOCAL)),
        ('Release before shutdown is confirmed stays held',
         {U: 'Shutdown', A: 'Booted', B: 'Shutdown'}, ('controller', 1, 'release', A, CONTROLLER)),
        ('Release after confirmed shutdown frees the place',
         {U: 'Shutdown', A: 'Shutdown', B: 'Shutdown'}, ('controller', 1, 'release', A, CONTROLLER)),
        ('The second request is admitted with its original ticket',
         {U: 'Shutdown', A: 'Shutdown', B: 'Shutdown'}, ('local', 2, 'poll', B, LOCAL)),
    ],
    'unknown': [
        ('Simulator inventory cannot be read', None, ('controller', 1, 'acquire', A, CONTROLLER)),
        ('Simulator inventory is older than thirty seconds',
         {'stale': True, A: 'Shutdown', B: 'Shutdown'}, ('controller', 1, 'acquire', A, CONTROLLER)),
        ('A simulator is in a transitional state',
         {U: 'Booting', A: 'Shutdown', B: 'Shutdown'}, ('controller', 1, 'acquire', A, CONTROLLER)),
    ],
    'cancelled': [
        ('A local request takes the only place',
         {A: 'Shutdown', B: 'Shutdown'}, ('local', 1, 'acquire', A, LOCAL)),
        ('A controller request waits behind it',
         {A: 'Booted', B: 'Shutdown'}, ('controller', 2, 'acquire', B, CONTROLLER)),
        ('The waiting request is cancelled',
         {A: 'Booted', B: 'Shutdown'}, ('controller', 2, 'cancel', B, CONTROLLER)),
    ],
}


def load(path, name):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def backend(tool_root, name='pinned_simulator_lease', revision=None):
    """The pinned script, or with a revision the previous one being compared against."""
    source = tool_root / 'scripts/simulator-lease.py'
    expected = re.search(r'static let sourceHash = "([0-9a-f]{64})"', PIN.read_text()).group(1)
    actual = hashlib.sha256(source.read_bytes()).hexdigest()
    if revision is None:
        revision = re.search(r'static let sourceRevision = "([0-9a-f]{40})"', PIN.read_text()).group(1)
        if actual != expected:
            raise SystemExit(f'lease backend {actual} is not the pinned {expected}; re-pin first')
    elif actual == expected or not re.fullmatch(r'[0-9a-f]{40}', revision):
        raise SystemExit('the compared backend must be another script, named by its full revision')
    if str(source.parent) not in sys.path:
        sys.path.insert(0, str(source.parent))
    return load(source, name), {'revision': revision, 'sha256': actual, 'api_version': 1}


def record(module, scratch, steps):
    root = Path(tempfile.mkdtemp(dir=scratch))
    (root / 'policy').write_text('simulator_slots=1\n')
    (root / 'state.json').write_text(json.dumps({'next': 0, 'claims': {}, 'tickets': []}) + '\n')
    current, counter, tokens, exchanges = {'states': None}, iter(range(1, 1000)), {}, []
    module.uuid.uuid4 = lambda: uuid.UUID(int=0x70CE0000 + next(counter))

    def inventory():
        states = current['states']
        if states is None:
            return None, {'status': 'unavailable', 'provider': 'fixture', 'observed_at': None}
        devices = [{'udid': udid, 'state': state} for udid, state in states.items() if udid != 'stale']
        return ({'devices': {'fixture-runtime': devices}},
                {'status': 'available', 'provider': 'fixture', 'observed_at': 60.0 if states.get('stale') else 100.0})

    with module.WorkerAdmission(root=root, config_path=root / 'policy',
            enrollment={'machine_id': HOST['machine_id'], 'execution_uid': HOST['execution_uid'],
                        'context': 'worker-one-simulator-v1'},
            host=lambda: dict(HOST), processes=lambda: {HOST['pid']: HOST['process_start']},
            inventory=inventory, now=lambda: 100.0) as authority:
        for note, states, (origin, key, action, udid, label) in steps:
            current['states'] = states
            request = {'operation': action, 'attempt_id': attempt(key)}
            if action == 'acquire':
                request.update(udid=udid, client=origin, label=label)
            elif action in ('cancel', 'release'):
                request['token'] = tokens[key]
            outgoing = io.StringIO()
            module.serve_worker(authority, io.BytesIO(json.dumps(request).encode() + b'\n'), outgoing)
            response = json.loads(outgoing.getvalue())
            if 'token' in response:
                tokens[key] = response['token']
            exchanges.append({'note': note, 'inventory': states,
                              'step': {'origin': origin, 'attempt': attempt(key), 'action': action,
                                       'udid': udid, 'label': label},
                              'request': request, 'response': response})
    return exchanges


def recovery(module, scratch, queued):
    """Two service lifetimes share one private root. The simulator shuts down between attempts."""
    root = Path(tempfile.mkdtemp(dir=scratch))
    policy = root / 'policy'
    policy.write_text('simulator_slots=1\n')
    state = root / 'state.json'
    state.write_text(json.dumps({'next': 0, 'claims': {}, 'tickets': []}) + '\n')
    host = dict(HOST)
    starts = {host['pid']: host['process_start']}
    device = {'udid': A, 'state': 'Shutdown'}
    devices = [device, {'udid': B, 'state': 'Shutdown'}]
    exchanges = []
    counter = iter(range(1, 100))
    module.uuid.uuid4 = lambda: uuid.UUID(int=0x70CE0000 + next(counter))

    def lifetime():
        return module.WorkerAdmission(root=root, config_path=policy,
            enrollment={'machine_id': HOST['machine_id'], 'execution_uid': HOST['execution_uid'],
                        'context': 'worker-one-simulator-v1'},
            host=lambda: dict(host), processes=lambda: dict(starts), now=lambda: 100.0,
            inventory=lambda: ({'devices': {'fixture-runtime': devices}},
                               {'status': 'available', 'provider': 'fixture', 'observed_at': 100.0}))

    def call(authority, request):
        outgoing = io.StringIO()
        module.serve_worker(authority, io.BytesIO(json.dumps(request).encode() + b'\n'), outgoing)
        reply = json.loads(outgoing.getvalue())
        exchanges.append(dict(request=request, response=reply, simulator=device['state']))
        return reply

    with lifetime() as first:
        grant = call(first, dict(operation='acquire', attempt_id=attempt(1), client='controller',
                                 udid=A, label=CONTROLLER))
    host.update(pid=4243, process_start='next-start')
    starts = {host['pid']: host['process_start']}
    if queued:
        starts[999] = 'live'
        data = json.loads(state.read_text())
        module.Pool.enqueue(data, dict(pid=999, start='live', label='neighbour', at=90), '999', B)
        state.write_text(json.dumps(data) + '\n')
    with lifetime() as second:
        prior = dict(operation='reconcile', attempt_id=attempt(1), udid=A, prior_owner=grant['owner'],
                     cleanup_confirmed=True, token_sha256=hashlib.sha256(grant['token'].encode()).hexdigest())
        following = dict(operation='acquire', attempt_id=attempt(2), client='local', udid=B, label=LOCAL)
        device['state'] = 'Booted'
        assert call(second, prior)['state'] == 'blocked'
        assert call(second, following)['state'] == 'blocked'
        device['state'] = 'Shutdown'
        assert call(second, prior)['state'] == 'reconciled'
        inode = state.stat().st_ino
        assert call(second, prior)['state'] == 'reconciled'
        assert state.stat().st_ino == inode
        if queued:
            assert json.loads(state.read_text())['tickets'] == data['tickets']
        answer = call(second, following)
        assert answer.get('position') == 2 if queued else answer['state'] == 'granted'
    return exchanges


# Readiness inputs given to both producers. The enrolled machine and boot session are what
# the Worker supplies; `now` is the observation time. Owner 4242 is live, 4343 is not.
ENROLLED = {'machine_id': '5A6B0000-0000-4000-8000-0000000000A1', 'boot_id': '5A6B0000-0000-4000-8000-0000000000B1'}
LIVE = {4242: 'Mon Dec 14 09:00:00 2026'}
OBSERVATIONS = {
    'idle': ({}, {A: 'Shutdown'}, 100.0),
    'occupied': ({A: 4242}, {A: 'Booted'}, 100.0),
    'expired': ({}, {A: 'Shutdown'}, 60.0),
    'stale-owner': ({A: 4343}, {A: 'Shutdown'}, 100.0),
}


def observe(tool_root, name, scratch):
    """One worker observation per scenario, from that checkout's own producer."""
    collect = load(tool_root / 'scripts/verification_fleet/worker.py', name).collect
    observations = {}
    for scenario, (claims, states, observed_at) in OBSERVATIONS.items():
        root = Path(tempfile.mkdtemp(dir=scratch))
        (root / 'policy').write_text('simulator_slots=1\n')
        owners = {udid: {'owners': {f'token-{pid}': {'pid': pid, 'start': LIVE.get(pid, 'Sun Dec 13 08:00:00 2026'),
                                                     'label': CONTROLLER, 'at': 90.0}}, 'label': CONTROLLER}
                  for udid, pid in claims.items()}
        (root / 'state.json').write_text(json.dumps({'next': len(claims), 'claims': owners, 'tickets': []}) + '\n')
        for file in ('policy', 'state.json'):
            os.utime(root / file, (90.0, 90.0))
        result = collect(root=root, config_path=root / 'policy', capacity_override=None, processes=dict(LIVE),
                         inventory={'devices': {'fixture-runtime': [{'udid': u, 'state': s} for u, s in states.items()]}},
                         inventory_source={'status': 'available', 'provider': 'fixture', 'observed_at': observed_at},
                         machine_id=ENROLLED['machine_id'], boot_id=ENROLLED['boot_id'], now=100.0, sequence='1')
        text = json.dumps(result, sort_keys=True, allow_nan=False).replace(str(root), '<lease root>')
        observations[scenario] = json.loads(text)
    return observations


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--tool-root', default=str(Path.home() / '.claude'))
    parser.add_argument('--scratch', required=True, help='existing owned directory for the isolated lease roots')
    parser.add_argument('--out', default=str(REPO / 'Resources/Fixtures'))
    parser.add_argument('--compare-tool-root', help='checkout of the previously pinned script')
    parser.add_argument('--compare-revision', help='full revision of that checkout')
    args = parser.parse_args()
    module, provenance = backend(Path(args.tool_root))
    previous = None
    if args.compare_tool_root:
        root = Path(args.compare_tool_root)
        for shared in ('verification_fleet/worker.py', 'verification_fleet/snapshot.py'):
            if (root / 'scripts' / shared).read_bytes() != (Path(args.tool_root) / 'scripts' / shared).read_bytes():
                raise SystemExit(f'{shared} differs; this comparison covers the lease script alone')
        previous = backend(root, 'previous_simulator_lease', args.compare_revision or '')

    def same(label, recorded, again):
        if previous and again(previous[0]) != recorded:
            raise SystemExit(f'{label}: the previous script answers differently; review before re-pinning')
        return recorded

    transcript = {'backend': provenance,
                  'confirmed': same('recovery', recovery(module, args.scratch, False), lambda m: recovery(m, args.scratch, False)),
                  'neighbour': same('neighbour', recovery(module, args.scratch, True), lambda m: recovery(m, args.scratch, True))}
    path = Path(args.out) / 'recovery.json'
    path.write_text(json.dumps(transcript, indent=2, sort_keys=True, ensure_ascii=False) + '\n')
    for name, steps in SCENARIOS.items():
        fixture = {'fixture': name,
                   'label': 'Fixture — recorded from the pinned lease backend with injected host, '
                            'process and inventory values. No simulator or live lease was used.',
                   'backend': provenance,
                   'identity': {'machine_id': HOST['machine_id'], 'execution_uid': HOST['execution_uid'],
                                'process_id': HOST['pid']},
                   'exchanges': same(name, record(module, args.scratch, steps), lambda m: record(m, args.scratch, steps))}
        path = Path(args.out) / f'admission-{name}.json'
        path.write_text(json.dumps(fixture, indent=2, sort_keys=True, ensure_ascii=False) + '\n')
        print(path.name, [exchange['response']['state'] for exchange in fixture['exchanges']])
    if previous:
        fixture = {'fixture': 'lease-producers',
                   'label': 'Fixture — both lease scripts given the same enrolled readiness inputs. '
                            'No simulator or live lease was used.',
                   'enrolled': ENROLLED, 'now': 100.0, 'sequence': 1,
                   'producers': {'selected': dict(provenance, observations=observe(Path(args.tool_root), 'selected_worker', args.scratch)),
                                 'previous': dict(previous[1], observations=observe(root, 'previous_worker', args.scratch))}}
        path = Path(args.out) / 'lease-producers.json'
        path.write_text(json.dumps(fixture, indent=2, sort_keys=True, ensure_ascii=False) + '\n')
        print(path.name, {name: value['simulator_pool']['state']
                          for name, value in fixture['producers']['selected']['observations'].items()})


if __name__ == '__main__':
    main()
