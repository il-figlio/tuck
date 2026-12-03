#!/bin/bash
# Read-only observer: never launches, signals, attaches to, or changes the target.
set -euo pipefail
exec python3 - "$@" <<'PY'
import argparse
import csv
import datetime
import json
import math
import os
import subprocess
import sys
import time

parser = argparse.ArgumentParser(description='Bounded read-only sampling of an existing PID using macOS ps. CPU is ps %cpu, RSS is KiB. No GUI interaction or launch.')
parser.add_argument('--pid', type=int, required=True)
parser.add_argument('--samples', type=int, default=60)
parser.add_argument('--interval', type=float, default=5)
parser.add_argument('--format', choices=('json', 'csv'), default='json')
parser.add_argument('--output', help='New output file; default stdout. Existing files are never overwritten.')
parser.add_argument('--dry-run', '--validate', action='store_true')
args = parser.parse_args()
if args.pid <= 0 or not 1 <= args.samples <= 10000:
    parser.error('PID must be positive; samples must be 1..10000')
if not math.isfinite(args.interval) or not 0.1 <= args.interval <= 3600 or (args.samples - 1) * args.interval > 86400:
    parser.error('interval must be 0.1..3600 seconds; total scheduled duration must not exceed 24 hours')
if args.output and os.path.lexists(args.output):
    parser.error('output file already exists')

def ps(fields):
    result = subprocess.run(['/bin/ps', '-p', str(args.pid), '-o', fields], text=True, capture_output=True)
    if result.returncode != 0 or not result.stdout.strip():
        raise RuntimeError('target process exited or is not readable')
    return result.stdout.strip()

try:
    identity = ps('lstart=')
    if args.dry_run:
        print(json.dumps({'pid': args.pid, 'process_start': identity, 'samples': args.samples,
                          'interval_seconds': args.interval, 'format': args.format,
                          'output': args.output, 'read_only': True}))
        sys.exit(0)
    rows = []
    error = None
    start = time.monotonic()
    try:
        for index in range(args.samples):
            if index:
                time.sleep(max(0, start + index * args.interval - time.monotonic()))
            if ps('lstart=') != identity:
                raise RuntimeError('PID was reused; stopping')
            values = ps('%cpu=,rss=,etime=').split()
            if len(values) != 3:
                raise RuntimeError('unexpected ps output')
            if ps('lstart=') != identity:
                raise RuntimeError('PID changed while sampling; stopping')
            rows.append({'timestamp_utc': datetime.datetime.now(datetime.timezone.utc).isoformat(),
                         'pid': args.pid, 'process_start': identity,
                         'sample_elapsed_seconds': round(time.monotonic() - start, 3),
                         'cpu_percent': float(values[0]), 'rss_kib': int(values[1]),
                         'process_elapsed': values[2]})
    except (RuntimeError, KeyboardInterrupt) as exc:
        error = str(exc) or 'interrupted'
    output = open(args.output, 'x', newline='') if args.output else sys.stdout
    try:
        if args.format == 'json':
            json.dump({'pid': args.pid, 'interval_seconds': args.interval, 'requested_samples': args.samples,
                       'completed_samples': len(rows), 'error': error, 'samples': rows}, output, indent=2)
            output.write('\n')
        else:
            fields = ['timestamp_utc', 'pid', 'process_start', 'sample_elapsed_seconds', 'cpu_percent', 'rss_kib', 'process_elapsed']
            writer = csv.DictWriter(output, fieldnames=fields)
            writer.writeheader()
            writer.writerows(rows)
    finally:
        if args.output:
            output.close()
    if error:
        print(error, file=sys.stderr)
        sys.exit(1)
except (RuntimeError, OSError, ValueError) as exc:
    print(str(exc), file=sys.stderr)
    sys.exit(1)
PY
