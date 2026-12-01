"""Run from sql/bench against two new disposable databases using the same fixture.

    gsql -X -d postgres -c "CREATE DATABASE course_perf_before DBCOMPATIBILITY 'A'"
    gsql -X -d postgres -c "CREATE DATABASE course_perf_after DBCOMPATIBILITY 'A'"
    gsql -X -d course_perf_before -v ON_ERROR_STOP=1 -f fixture.sql
    gsql -X -d course_perf_after -v ON_ERROR_STOP=1 -f fixture.sql
    python3 -B compare.py prepare
    python3 -B workload.py course_perf_before before
    python3 -B workload.py course_perf_after after
    python3 -B compare.py read
    python3 -B compare.py write

Use the target installation's GAUSSHOME, PGHOST and PGPORT. Only the Python
standard library and libpq from openGauss are required. The prepare step takes
the wrong-question routine and index from the production SQL. The benchmark
calls the shared business functions as the fixture owner to isolate SQL changes from
authentication and network latency. 20 separate persistent connections issue
full, committed writes and read both reports.
"""
import argparse
import collections
import concurrent.futures
import ctypes as c
import json
import math
import os
from pathlib import Path
import threading
import time
import uuid


def library():
    lib = c.CDLL(str(Path(os.environ["GAUSSHOME"]) / "lib/libpq.so.5"))
    ptr, integer, string = c.c_void_p, c.c_int, c.c_char_p
    for name, result, args in (
        ("PQconnectdb", ptr, [string]), ("PQstatus", integer, [ptr]),
        ("PQerrorMessage", string, [ptr]), ("PQexec", ptr, [ptr, string]),
        ("PQresultStatus", integer, [ptr]), ("PQresultErrorMessage", string, [ptr]),
        ("PQntuples", integer, [ptr]), ("PQnfields", integer, [ptr]),
        ("PQgetisnull", integer, [ptr, integer, integer]),
        ("PQgetvalue", string, [ptr, integer, integer]),
        ("PQclear", None, [ptr]), ("PQfinish", None, [ptr]),
    ):
        fn = getattr(lib, name)
        fn.restype, fn.argtypes = result, args
    return lib


class OperationFailure(RuntimeError):
    pass


class Connection:
    def __init__(self, lib, database):
        self.lib = lib
        self.handle = lib.PQconnectdb(("dbname=" + database).encode())
        if lib.PQstatus(self.handle):
            error = lib.PQerrorMessage(self.handle).decode()
            lib.PQfinish(self.handle)
            raise RuntimeError(error)

    def query(self, sql, *, preserve_nulls=False):
        lib = self.lib
        result = lib.PQexec(self.handle, sql.encode())
        if not result:
            raise RuntimeError(lib.PQerrorMessage(self.handle).decode())
        try:
            if lib.PQresultStatus(result) not in (1, 2):
                raise RuntimeError(lib.PQresultErrorMessage(result).decode())
            return [[None if preserve_nulls and lib.PQgetisnull(result, row, col)
                     else lib.PQgetvalue(result, row, col).decode()
                     for col in range(lib.PQnfields(result))]
                    for row in range(lib.PQntuples(result))]
        finally:
            lib.PQclear(result)

    def close(self):
        self.lib.PQfinish(self.handle)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("database", choices=["course_perf_before", "course_perf_after"])
    parser.add_argument("variant", choices=["before", "after"])
    parser.add_argument("--seconds", type=int, default=300)
    parser.add_argument("--clients", type=int, default=20)
    args = parser.parse_args()
    if not args.database.endswith(args.variant) or args.seconds < 1 or not 1 <= args.clients <= 1000:
        parser.error("use a matched fixture and a positive duration/client count")
    lib = library()
    run_id = uuid.uuid4().hex
    start_time = []
    ready = threading.Barrier(args.clients, action=lambda: start_time.append(time.monotonic()))
    time_filter = "'2026-11-01 00:00+08'::timestamptz,'2026-12-01 00:00+08'::timestamptz"

    def worker(worker_id):
        conn = Connection(lib, args.database)
        samples = collections.defaultdict(list)
        failures = collections.Counter()
        errors = {}
        learner = worker_id + 2

        def timed(name, sql, record):
            begin = time.monotonic()
            try:
                result = conn.query(sql)
            except Exception as exc:
                if record:
                    failures[name] += 1
                    errors.setdefault(name, str(exc)[:450])
                    raise OperationFailure(name) from exc
                raise
            if record:
                samples[name].append((time.monotonic() - begin) * 1000)
            return result

        def cycle(i, record):
            topic = 1 + (worker_id * 7 + i) % 40
            key = f"{run_id}-{worker_id}-{i}"
            attempt = int(timed("open", f"SELECT open_practice({learner},{topic},'{key}')", record)[0][0])
            questions = conn.query(f"SELECT question_id FROM answer_item WHERE attempt_id={attempt} ORDER BY position")
            if len(questions) != 5:
                raise RuntimeError("fixture expected five questions")
            rev = 1
            for position, (qid,) in enumerate(questions):
                choice = "B" if (i + position) % 3 == 0 else "A"
                rev = int(timed("save", f"SELECT save_answer({learner},{attempt},{rev},{int(qid)},'{choice}')", record)[0][0])
            timed("submit", f"SELECT submit_practice({learner},{attempt},{rev})", record)
            path = ("v_wrong_questions WHERE learner_id=" + str(learner)
                    if args.variant == "before" else f"wrong_questions_for({learner})")
            timed("wrong20", f"SELECT * FROM {path} ORDER BY submitted_at DESC,attempt_id DESC,position LIMIT 20", record)
            timed("resource_report", f"SELECT * FROM resource_stats(1,{topic},{time_filter}) ORDER BY resource_id", record)
            timed("question_report", f"SELECT * FROM question_stats(1,{topic},{time_filter}) ORDER BY question_id", record)

        try:
            conn.query("SET search_path TO course_learning")
            cycle(0, False)
            ready.wait(timeout=120)
            start = start_time[0]
            i = 1
            while time.monotonic() < start + args.seconds:
                tick = start + 2 * (i - 1)
                if tick >= start + args.seconds:
                    break
                if tick > time.monotonic():
                    time.sleep(tick - time.monotonic())
                try:
                    cycle(i, True)
                except OperationFailure:
                    if sum(failures.values()) >= 3:
                        raise
                i += 1
            remaining = start + args.seconds - time.monotonic()
            if remaining > 0:
                time.sleep(remaining)
        except Exception:
            ready.abort()
            raise
        finally:
            conn.close()
        return samples, failures, errors

    agg = collections.defaultdict(list)
    errors, failures = {}, collections.Counter()
    with concurrent.futures.ThreadPoolExecutor(args.clients) as pool:
        for samples, failed, messages in pool.map(worker, range(args.clients)):
            for name, times in samples.items():
                agg[name].extend(times)
            failures.update(failed)
            errors.update(messages)
    stats = {}
    for name, times in agg.items():
        times.sort()
        stats[name] = {
            "ok": len(times),
            "fail": failures[name],
            "p95_ms": round(times[math.ceil(.95 * len(times)) - 1], 3),
            "median_ms": round(times[(len(times) - 1) // 2], 3),
        }
    conn = Connection(lib, args.database)
    try:
        duplicates = conn.query(
            "SELECT (SELECT count(*) FROM (SELECT 1 FROM course_learning.question_award "
            "GROUP BY learner_id,question_id HAVING count(*)>1) q),"
            "(SELECT count(*) FROM (SELECT 1 FROM course_learning.resource_award "
            "GROUP BY learner_id,resource_id HAVING count(*)>1) r)")
    finally:
        conn.close()
    print(json.dumps({"variant": args.variant, "seconds": args.seconds, "clients": args.clients,
                      "operations": stats, "errors": errors, "duplicates": duplicates[0]}, indent=2))
    if errors or duplicates != [["0","0"]]:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
