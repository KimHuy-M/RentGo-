"""Background jobs: pickup deadlines (ST-06), reconfirmation reminders, clean-up and push delivery.

    python -m backend.worker

Run it next to the API with the same DATABASE_URL.
"""
import logging
import time
from contextlib import contextmanager

from backend.app import db, operations

log = logging.getLogger('rentgo.worker')


def run_once():
    for job in (operations.tick, operations.push):
        try:
            with contextmanager(db)() as c:
                job(c)
        except Exception:
            # One failing job or an unavailable database must not stop later checks.
            log.exception('%s failed; retrying next cycle', job.__name__)


def run(interval=15):
    logging.basicConfig(level=logging.INFO, format='%(asctime)s %(levelname)s %(name)s: %(message)s')
    log.info('RentGo worker started, checking every %s seconds', interval)
    while True:
        run_once()
        time.sleep(interval)


if __name__ == '__main__':
    run()
