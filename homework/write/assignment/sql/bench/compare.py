"""Compare read plans/equivalence or measure first-completion writes.

Run 'python3 -B compare.py prepare' once after seeding both fixtures, then run
both workloads. 'python3 -B compare.py read' checks row equivalence and plans.
Use 'python3 -B compare.py write' once after both five-minute runs; it inserts
the same 2,000 additional first completions in each disposable database.
"""
import argparse
import json
import math
from pathlib import Path
import re
import statistics
import time
from workload import Connection, library

BEFORE = "course_perf_before"
AFTER = "course_perf_after"
INDEX = "course_learning.ix_resource_award_by_time"
MONTH_ARGS = ("1", "31", "TIMESTAMPTZ '2026-11-01 00:00+08'", "TIMESTAMPTZ '2026-12-01 00:00+08'")
ORDER = " ORDER BY submitted_at DESC, attempt_id DESC, position LIMIT 20"


def prepare(after):
    sql_dir = Path(__file__).resolve().parents[1]
    access_sql = (sql_dir / "05_access.sql").read_text(encoding="utf-8")
    routine = re.search(r"^CREATE (?:OR REPLACE )?FUNCTION course_learning\.wrong_questions_for\(.*?^\$\$;",
                        access_sql, flags=re.MULTILINE | re.DOTALL)
    if routine is None:
        raise RuntimeError("wrong_questions_for definition missing in 05_access.sql")
    after.query("BEGIN")
    after.query(routine.group())
    after.query((sql_dir / "07_indexes.sql").read_text(encoding="utf-8"))
    after.query("COMMIT")
    after.query("ANALYZE course_learning.resource_award")


def read(before, after):
    def show_plan(title, conn, query):
        print(title)
        plan = conn.query("EXPLAIN (ANALYZE,BUFFERS) " + query)
        print("\n".join(row[0] for row in plan))

    def function_body(conn, name, arguments):
        # Read the installed SQL to expose the join/scan plan inside the function.
        sql = conn.query("SELECT prosrc FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace "
                         f"WHERE n.nspname='course_learning' AND p.proname='{name}'")[0][0]
        return re.sub(r"\$(\d+)", lambda match: arguments[int(match[1]) - 1], sql)

    monthly = "SELECT * FROM course_learning.resource_stats(" + ",".join(MONTH_ARGS) + ") ORDER BY resource_id"
    if before.query(monthly) != after.query(monthly):
        raise RuntimeError("monthly report returned different rows")
    readers = range(2, 22)
    for learner in readers:
        old = "SELECT * FROM course_learning.v_wrong_questions WHERE learner_id=" + str(learner) + ORDER
        new = f"SELECT * FROM course_learning.wrong_questions_for({learner})" + ORDER
        # Both queries use the SAME snapshot of the data on the optimized side.
        after.query("BEGIN ISOLATION LEVEL REPEATABLE READ")
        old_rows = after.query(old, preserve_nulls=True)
        new_rows = after.query(new, preserve_nulls=True)
        after.query("COMMIT")
        if old_rows != new_rows:
            raise RuntimeError(f"wrong-question rows differ for learner {learner}")
        if learner == 2:
            show_plan("Old wrong-question query", after, old)
            inner_sql = function_body(after, "wrong_questions_for", (str(learner),))
            show_plan("New wrong-question query body", after, inner_sql)
    for name, conn in [("before", before), ("after", after)]:
        show_plan(name + " monthly report", conn, function_body(conn, "resource_stats", MONTH_ARGS))
    print("Wrong-question rows and order agree for", len(readers), "learners")


def write(before, after):
    result = {}
    runs = {"before": [], "after": []}
    expected_initial = 100000
    initial_size = after.query(f"SELECT pg_relation_size('{INDEX}')")[0][0]
    for conn in [before, after]:
        if int(conn.query("SELECT count(*) FROM course_learning.resource_award")[0][0]) != expected_initial:
            raise RuntimeError("use a fresh fixture: write probes may run once")
    for batch in range(101, 141):
        pairs = [("before", before), ("after", after)]
        if batch % 2:
            pairs.reverse()
        for label, conn in pairs:
            # n=1..100 already exist. n=101..140 are new distinct resources
            # for each learner because 3 is coprime with the 400 resource IDs.
            q = (f"SELECT count(course_learning.report_progress(u+1,1+(u*17+{batch}*3)%400,1)) "
                 "FROM generate_series(1,50) u")
            start = time.monotonic()
            conn.query(q)
            runs[label].append(1000 * (time.monotonic() - start))
    for label, conn in [("before", before), ("after", after)]:
        count = int(conn.query("SELECT count(*) FROM course_learning.resource_award")[0][0])
        if count != expected_initial + 2000:
            raise RuntimeError("a completion did not produce an award")
        times = sorted(runs[label])
        result[label] = {
            "committed_batches": len(times),
            "awards_per_batch": 50,
            "total_batch_ms": round(sum(times), 3),
            "median_batch_ms": round(statistics.median(times), 3),
            "p95_batch_ms": round(times[math.ceil(.95 * len(times)) - 1], 3),
        }
    result["index_bytes_at_100000"] = int(initial_size)
    result["index_bytes_at_102000"] = int(after.query(f"SELECT pg_relation_size('{INDEX}')")[0][0])
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("mode", choices=["prepare", "read", "write"])
    args = parser.parse_args()
    lib = library()
    before, after = Connection(lib, BEFORE), Connection(lib, AFTER)
    try:
        if args.mode == "prepare":
            prepare(after)
        elif args.mode == "read":
            read(before, after)
        else:
            write(before, after)
    finally:
        before.close()
        after.close()
