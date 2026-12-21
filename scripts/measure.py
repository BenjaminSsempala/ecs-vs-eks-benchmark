#!/usr/bin/env python3
"""Sample /api/products repeatedly during a manually triggered recovery test."""
import argparse
import csv
import datetime
import time
import urllib.error
import urllib.request

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('url', help='Frontend base URL, for example http://your-lab-alb')
parser.add_argument('--seconds', type=int, default=180)
parser.add_argument('--interval', type=float, default=1)
parser.add_argument('--output', default='recovery.csv')
args = parser.parse_args()
if args.seconds <= 0 or args.interval <= 0:
    parser.error('seconds and interval must be positive')
end = time.monotonic() + args.seconds
with open(args.output, 'w', newline='', encoding='utf-8') as file:
    writer = csv.writer(file)
    writer.writerow(['utc_time', 'status', 'latency_ms', 'error'])
    while time.monotonic() < end:
        started = time.monotonic()
        now = datetime.datetime.now(datetime.timezone.utc).isoformat()
        status, error = '', ''
        try:
            with urllib.request.urlopen(args.url.rstrip('/') + '/api/products', timeout=5) as response:
                status = response.status
                response.read()
        except urllib.error.HTTPError as exc:
            status, error = exc.code, str(exc)
        except (urllib.error.URLError, TimeoutError, OSError) as exc:
            error = str(exc)
        writer.writerow([now, status, round((time.monotonic() - started) * 1000, 1), error])
        file.flush()
        print(now, status or 'ERROR', error, flush=True)
        time.sleep(max(0, args.interval - (time.monotonic() - started)))
