"""在独立验收库上测试竞争写入，每次创建新的运输、制作单及批次。"""

import argparse
from concurrent.futures import ThreadPoolExecutor
from decimal import Decimal
from threading import Barrier
from uuid import uuid4

from workflow_acceptance import Client


def run(base):
    def login(username="admin"):
        client = Client(base)
        client.call("login", {"username": username, "password": "Dessert123!"})
        return client

    admin = login()
    # Separate sessions can execute simultaneously on separate JDBC connections.
    workers = [login(), login()]
    prefix = "RACE-" + uuid4().hex[:8]
    snapshot = admin.call("data")
    source = next(s for s in snapshot["source_lot"] if s["lot_no"] == "STRAW-01")
    assert source["expires_on"] >= snapshot["business_date"], "请在新初始化的验收库执行"
    actor = admin.call("me")["id"]

    def parallel(actions):
        barrier = Barrier(len(actions))

        def perform(pair):
            client, (name, args) = pair
            barrier.wait(timeout=10)
            # Keep the HTTP status and server message for failed competitors.
            from urllib.request import Request
            from urllib.error import HTTPError
            import json
            req = Request(client.base + "action/" + name, data=json.dumps(args).encode(),
                          headers={"Content-Type": "application/json"})
            try:
                with client.open(req, timeout=30) as res:
                    return res.status, json.load(res)
            except HTTPError as exc:
                return exc.code, json.load(exc)

        with ThreadPoolExecutor(max_workers=2) as pool:
            return list(pool.map(perform, zip(workers, actions)))

    def create_transport(suffix, qty):
        shipment = admin.save("shipment", shipment_no=prefix+suffix, supplier_id=source["supplier_id"],
                              carrier_name="实验配送", tracking_no=prefix+suffix, logistics_owner_id=actor,
                              lines=[{"source_lot_id": source["id"], "shipped_quantity": str(qty)}])
        admin.action("dispatch", id=shipment)
        admin.action("arrive", id=shipment)
        line = next(r["id"] for r in admin.call("data")["shipment_line"] if r["shipment_id"] == shipment)
        return shipment, line

    def receipt_for(transport, suffix, qty, warehouse_owner=None):
        ship, line = transport
        receipt = admin.save("receipt", receipt_no=prefix+suffix, shipment_id=ship,
                             received_by=actor, warehouse_owner_id=warehouse_owner or actor,
                             lines=[dict(shipment_line_id=line, delivered_quantity=str(qty),
                                         accepted_quantity=str(qty), rejected_quantity="0",
                                         batch_code=prefix+suffix, storage_location="验收区")])
        admin.action("inspect", id=receipt)
        return receipt

    def row(data, table, key):
        return next(r for r in data[table] if r["id"] == key)

    def check_post(data, doc, expected_lines):
        lines = [l["id"] for l in data["stock_document_line"] if l["document_id"] == doc]
        amounts = [Decimal(m["quantity_delta"]) for m in data["stock_movement"] if m["line_id"] in lines]
        assert len(lines) == len(expected_lines) and sorted(amounts) == sorted(expected_lines)

    transport = create_transport("-SHIP", 1000)
    receipt = receipt_for(transport, "-A", 1000)
    answers = parallel([("post_receipt", {"id": receipt})]*2)
    assert all(status == 200 and body["id"] == receipt for status, body in answers), answers
    data = admin.call("data")
    batches = [r for r in data["ingredient_batch"] if r["batch_code"] == prefix+"-A"]
    documents = [r for r in data["stock_document"] if r["receipt_id"] == receipt]
    assert len(batches) == len(documents) == 1
    batch = batches[0]["id"]
    check_post(data, documents[0]["id"], [1000])
    print("A12 双请求确认同一验收单：两次均返回同一编号，批次、入库单、流水各一条")

    t2 = create_transport("-SHIP2", 1000)
    keeper = login("keeper")
    keeper_id = keeper.call("me")["id"]
    receipt_ids = [receipt_for(t2, suffix, 700, keeper_id) for suffix in ["-B", "-C"]]
    answers = parallel([("post_receipt", {"id": i}) for i in receipt_ids])
    assert sorted(status for status, _ in answers) == [200, 400], answers
    data = admin.call("data")
    assert sorted(row(data, "receipt", i)["status"] for i in receipt_ids) == ["INSPECTED", "POSTED"]
    assert sum(Decimal(r["quantity_on_hand"]) for r in data["ingredient_batch"]
               if r["batch_code"] in [prefix+"-B", prefix+"-C"]) == 700
    failed = next(key for key in receipt_ids if row(data, "receipt", key)["status"] == "INSPECTED")
    posted = next(key for key in receipt_ids if key != failed)
    original_lines = [r for r in data["receipt_line"] if r["receipt_id"] == failed]
    reason = "两张验收单重复登记同一到货，撤销未入账的记录"
    admin.action("close_shipment", expected=400, id=t2[0], shortage_reason="少装 300 g")
    login("clerk").action("cancel_receipt", expected=403, id=failed, note=reason)
    keeper.action("cancel_receipt", expected=400, id=failed, note="")
    keeper.action("cancel_receipt", expected=400, id=posted, note=reason)
    for _ in range(2):
        assert keeper.action("cancel_receipt", id=failed, note=reason)["id"] == failed
    keeper.action("post_receipt", expected=400, id=failed)
    admin.action("close_shipment", id=t2[0], shortage_reason="少装 300 g")
    data = admin.call("data")
    assert row(data, "receipt", failed)["status"] == "CANCELLED"
    assert [r for r in data["receipt_line"] if r["receipt_id"] == failed] == original_lines
    assert not any(r["receipt_id"] == failed for r in data["stock_document"])
    events = [e for e in data["trace_event"] if e["event_type"] == "验收撤销" and e["receipt_id"] == failed]
    assert len(events) == 1
    assert (events[0]["detail"], events[0]["actor_user_id"], events[0]["responsible_user_id"]) == (reason, keeper_id, keeper_id)
    assert events[0]["occurred_at"]
    assert row(data, "shipment", t2[0])["status"] == "CLOSED"
    assert Decimal(row(data, "shipment_line", t2[1])["shortage_quantity"]) == 300
    print("A13 发货 1000 g、两笔 700 g 竞争：仅一笔入账，库管撤销失败单并保留原明细和一条事件，差额 300 g 结单")

    def make_run(suffix):
        return admin.save("production_run", production_no=prefix+suffix, product_name="并发测试甜品", maker_id=actor)

    def issue(run_id, suffix, qty):
        return admin.save("stock_document", document_no=prefix+suffix, type="ISSUE",
                          production_run_id=run_id, handled_by=actor, purpose="制作",
                          lines=[{"batch_id": batch, "quantity": str(qty)}])

    runs = [make_run("-R1"), make_run("-R2")]
    docs = [issue(runs[0], "-I1", 700), issue(runs[1], "-I2", 700)]
    answers = parallel([("post_stock", {"id": i}) for i in docs])
    assert sorted(status for status, _ in answers) == [200, 400], answers
    winner = next(i for i in range(2) if answers[i][0] == 200)
    data = admin.call("data")
    assert Decimal(row(data, "ingredient_batch", batch)["quantity_on_hand"]) == 300
    assert sorted(row(data, "stock_document", d)["status"] for d in docs) == ["DRAFT", "POSTED"]
    check_post(data, docs[winner], [-700])
    print("A19 两个制作单竞争 1000 g 库存，各领 700 g：一单成功、一单保持草稿，结余 300 g")

    repeat = issue(runs[winner], "-REP", 50)
    answers = parallel([("post_stock", {"id": repeat})]*2)
    assert all(status == 200 and body["id"] == repeat for status, body in answers), answers
    data = admin.call("data")
    assert Decimal(row(data, "ingredient_batch", batch)["quantity_on_hand"]) == 250
    check_post(data, repeat, [-50])
    print("A20 同一张 50 g 领用单并发确认：仅一条负流水，结余 250 g")

    last = issue(runs[winner], "-LAST", 60)
    answers = parallel([("complete_run", {"id": runs[winner], "output_quantity": 5}),
                        ("post_stock", {"id": last})])
    assert answers[0][0] == 200 and answers[1][0] in (200, 400), answers
    after = admin.call("data")
    last_posted = answers[1][0] == 200
    assert row(after, "production_run", runs[winner])["status"] == "COMPLETED"
    assert row(after, "stock_document", last)["status"] == ("POSTED" if last_posted else "DRAFT")
    balance = Decimal(row(after, "ingredient_batch", batch)["quantity_on_hand"])
    assert balance == (190 if last_posted else 250)
    totals = [r for r in after["stock_document_line"] if r["batch_id"] == batch]
    ids = {r["id"] for r in totals}
    assert sum(Decimal(r["quantity_delta"]) for r in after["stock_movement"] if r["line_id"] in ids) == balance
    print(f"A30 制作完成与追加领用并发后状态为 COMPLETED，余额 {balance} g，与流水合计一致")
    print("可复核批次", prefix + "-A")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("base", help="独立验收实例，例如 http://127.0.0.1:18731")
    run(parser.parse_args().base)
