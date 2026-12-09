#!/usr/bin/env python3
"""Verify BrainBro default and opt-in rendered Compose models (example credentials only)."""
import json
import sys

mode = sys.argv[1]
assert mode in {'default', 'opt-in'}
model = json.load(sys.stdin)
services = model['services']
base = {'brainbro', 'brainbro-postgres', 'brainbro-redis', 'brainbro-embedder', 'brainbro-migrate', 'brainbro-worker'}
optional = {'brainbro-extractor', 'brainbro-indexer'}
assert set(services) == base | (optional if mode == 'opt-in' else set()), 'unexpected services or active file indexing by default'
assert model['networks']['brainbro-internal']['internal'] is True
for name, service in services.items():
    assert not service.get('ports'), name
    assert not service.get('privileged'), name
    assert service.get('network_mode') is None, name
    if name not in {'brainbro', 'brainbro-worker'}:
        assert set(service['networks']) == {'brainbro-internal'}, name
    for mount in service.get('volumes', []):
        assert mount['type'] == 'volume', name
        assert mount['source'] in model['volumes'], name
expected_url = 'http://brainbro-extractor:8000' if mode == 'opt-in' else ''
for name in {'brainbro', 'brainbro-worker', 'brainbro-migrate'} | ({'brainbro-indexer'} if mode == 'opt-in' else set()):
    assert services[name]['environment'].get('EXTRACTOR_URL') == expected_url, 'file extractor URL must be empty by default'
if mode == 'opt-in':
    for name in optional:
        assert services[name]['profiles'] == ['brainbro-file-indexing'], name
    indexer = services['brainbro-indexer']
    assert indexer['command'] == ['indexer']
    assert indexer['depends_on']['brainbro-migrate']['condition'] == 'service_completed_successfully'
    assert indexer['depends_on']['brainbro-extractor']['condition'] == 'service_healthy'
    assert [(v['source'], v['target'], v['read_only']) for v in indexer['volumes']] == [('brainbro_storage', '/data/storage', True)]
    assert not services['brainbro-extractor'].get('volumes')
    assert 'POSTGRES_PASSWORD' not in services['brainbro-extractor']['environment']
assert set(model['volumes']) == {'brainbro_postgres', 'brainbro_redis', 'brainbro_storage', 'brainbro_backups', 'brainbro_exports'}
print(f'BrainBro {mode}: services, extraction gate, private networks and persistent volumes verified')
