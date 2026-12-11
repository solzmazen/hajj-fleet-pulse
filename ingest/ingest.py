import argparse
import asyncio
import json
import logging
import sys
import time
import urllib.request

import psycopg
import websockets

log = logging.getLogger("ingest")


def num(v, cast):
    """Convert a value or return None. Raw layer never rejects a record."""
    try:
        return None if v is None else cast(v)
    except (TypeError, ValueError):
        return None


def small(v):
    n = num(v, int)
    return n if n is not None and -32768 <= n <= 32767 else None


def to_row(rec):
    return (
        num(rec.get("bId"), int),
        num(rec.get("st"), int),
        num(rec.get("dt"), int),
        num(rec.get("lt"), float),
        num(rec.get("ln"), float),
        num(rec.get("sp"), float),
        small(rec.get("ang")),
        json.dumps(rec, ensure_ascii=False),  # original record kept as jsonb
    )


def http_get(url, token):
    headers = {"Authorization": f"Bearer {token}"} if token else {}
    req = urllib.request.Request(url, headers=headers)
    with urllib.request.urlopen(req, timeout=10) as r:
        return json.loads(r.read())


class Ingester:
    def __init__(self, a):
        self.a = a
        self.ws_url = a.ws_url + (f"?token={a.token}" if a.token else "")
        self.buf = []
        self.total = 0
        self.batches = 0
        self.finished = False
        self.stop = False
        self.last_data = time.time()

    async def flush(self, conn):
        if not self.buf:
            return
        rows = self.buf
        sts = [r[1] for r in rows if r[1] is not None]
        async with conn.cursor() as cur:
            async with cur.copy(
                "COPY raw.position (b_id, st, dt, lt, ln, sp, ang, payload) FROM STDIN"
            ) as cp:
                for r in rows:
                    await cp.write_row(r)
            await cur.execute(
                "INSERT INTO raw.load_audit (rows_count, first_st, last_st) VALUES (%s, %s, %s)",
                (len(rows), sts[0] if sts else None, sts[-1] if sts else None),
            )
        await conn.commit()
        self.buf = []  # cleared only after a successful commit
        self.total += len(rows)
        self.batches += 1
        if self.batches % 10 == 0:
            log.info("batches=%d total_rows=%d", self.batches, self.total)

    async def consume(self):
        backoff = 1
        while not self.stop:
            try:
                async with await psycopg.AsyncConnection.connect(self.a.dsn) as conn:
                    async with websockets.connect(self.ws_url, max_size=None) as ws:
                        log.info("connected to stream")
                        backoff = 1
                        last_flush = time.monotonic()
                        async for msg in ws:
                            positions = json.loads(msg).get("positions") or {}
                            for rec in positions.values():
                                self.buf.append(to_row(rec))
                            if positions:
                                self.last_data = time.time()
                            due = time.monotonic() - last_flush >= self.a.flush_sec
                            if len(self.buf) >= self.a.flush_rows or due:
                                await self.flush(conn)
                                last_flush = time.monotonic()
                            if self.finished and time.time() - self.last_data > self.a.grace_sec:
                                log.info("run finished, stopping")
                                self.stop = True
                                break
                    await self.flush(conn)
                    if self.finished:
                        self.stop = True
                    else:
                        log.warning("stream closed by server")
            except asyncio.CancelledError:
                raise
            except Exception as e:
                log.warning("disconnected: %r (retry in %ss)", e, backoff)
            if not self.stop:
                await asyncio.sleep(backoff)
                backoff = min(backoff * 2, 60)  # exponential backoff

    async def poll_status(self):
        conn = None
        while True:
            try:
                st = await asyncio.to_thread(http_get, self.a.api_url + "/status", self.a.token)
                self.finished = bool(st.get("finished"))
                if conn is None or conn.closed:
                    conn = await psycopg.AsyncConnection.connect(self.a.dsn, autocommit=True)
                await conn.execute(
                    "INSERT INTO raw.sim_status (runs, running, finished, window_start, window_end,"
                    " speed_factor, active_buses, reports_sent, payload) VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s::jsonb)",
                    (
                        st.get("runs"),
                        st.get("running"),
                        st.get("finished"),
                        st.get("windowStart"),
                        st.get("windowEnd"),
                        st.get("speedFactor"),
                        st.get("activeBuses"),
                        st.get("reportsSent"),
                        json.dumps(st),
                    ),
                )
            except Exception as e:
                log.warning("status poll failed: %r", e)
            await asyncio.sleep(self.a.poll_sec)


async def main():
    p = argparse.ArgumentParser()
    p.add_argument("--ws-url", default="ws://localhost:8080/ws/positions")
    p.add_argument("--api-url", default="http://localhost:8080")
    p.add_argument("--dsn", default="postgresql://student:student@127.0.0.1:5432/transit?connect_timeout=5")
    p.add_argument("--token")
    p.add_argument("--flush-sec", type=float, default=1.0)
    p.add_argument("--flush-rows", type=int, default=2000)
    p.add_argument("--poll-sec", type=float, default=60)
    p.add_argument("--grace-sec", type=float, default=20)
    a = p.parse_args()
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    ing = Ingester(a)
    poller = asyncio.create_task(ing.poll_status())
    try:
        await ing.consume()
    finally:
        poller.cancel()
        log.info("done: %d rows in %d batches", ing.total, ing.batches)


if __name__ == "__main__":
    if sys.platform == "win32":  # psycopg async needs the selector loop on Windows
        asyncio.set_event_loop_policy(asyncio.WindowsSelectorEventLoopPolicy())
    asyncio.run(main())