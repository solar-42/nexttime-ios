"""Stage only the pinned r8 channel, manifest and compressed snapshot for an offline build."""
import hashlib
import json
from pathlib import Path
import sys

source = Path(sys.argv[1])
target = Path(__file__).resolve().parents[1] / 'App'

def verified(name, digest):
    data = (source / name).read_bytes()
    if hashlib.sha256(data).hexdigest() != digest:
        raise ValueError('Unexpected r8 file: ' + name)
    return data

channel = verified('latest.json', '528d7c76aea2689c97a56ac96ff71c5711d2a2a82ec9fac551a579ec0508b4e1')
manifest = verified('manifest.json', json.loads(channel)['manifest']['sha256'])
snapshot = verified('snapshot.ndjson.gz', json.loads(manifest)['snapshot']['sha256'])
for name, data in [('channel', channel), ('manifest', manifest), ('snapshot', snapshot)]:
    (target / ('fddm-seed-' + name + '.bin')).write_bytes(data)
