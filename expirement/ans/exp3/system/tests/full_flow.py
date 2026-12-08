"""通过不同岗位账号从空白业务单据录入草莓案例，需使用独立验收库。"""

import argparse
from datetime import date, timedelta
from decimal import Decimal
from urllib.parse import urlencode
from uuid import uuid4

from workflow_acceptance import Client


def run(base):
    sessions, actors = {}, {}
    for username in ("admin", "buyer", "logistics", "inspector", "keeper", "maker", "clerk"):
        client = Client(base)
        identity = client.call("login", dict(username=username, password="Dessert123!"))
        sessions[username], actors[username] = client, identity["id"]
    admin, buyer, logistics, inspector, keeper, maker, clerk = sessions.values()
    prefix = "FLOW-" + uuid4().hex[:8]
    initial = admin.call("data")
    today = date.fromisoformat(initial["business_date"])
    ingredient = next(i["id"] for i in initial["ingredient"] if i["code"] == "FR-001")
    origin = next(o["id"] for o in initial["origin_site"] if o["code"] == "ORG-01")
    # A dedicated supplier gives this run its own statistical scope even across reruns.
    supplier = admin.save("supplier", code=prefix, name=prefix+" 教学合作社", purchase_owner_id=actors["buyer"])
    lot = buyer.save("source_lot", lot_no=prefix, ingredient_id=ingredient, origin_id=origin, supplier_id=supplier,
                     harvested_on=(today-timedelta(days=1)).isoformat(), expires_on=(today+timedelta(days=3)).isoformat(),
                     purchase_owner_id=actors["buyer"])
    buyer.action("confirm_source", id=lot)
    ship = logistics.save("shipment", shipment_no=prefix, supplier_id=supplier, tracking_no=prefix,
                          carrier_name="教学冷链", carrier_contact="林师傅", logistics_owner_id=actors["logistics"],
                          lines=[dict(source_lot_id=lot, shipped_quantity="5000")])
    logistics.action("dispatch", id=ship)
    logistics.action("append_node", shipment_id=ship, event_type="TRANSIT", occurred_at=today.isoformat()+"T01:00",
                     responsible_user_id=actors["logistics"], location="福州中转区", external_handler="林师傅", note="冷链转运")
    logistics.action("arrive", id=ship)
    sl = next(s["id"] for s in admin.call("data")["shipment_line"] if s["shipment_id"]==ship)
    receipts, batches = [], []
    for suffix, delivered, accepted, rejected in [("A",3000,2800,200),("B",1800,1800,0)]:
        code = prefix+"-"+suffix
        rid = inspector.save("receipt", receipt_no=code, shipment_id=ship, received_by=actors["inspector"],
                             warehouse_owner_id=actors["keeper"], lines=[
                                 dict(shipment_line_id=sl, delivered_quantity=str(delivered), accepted_quantity=str(accepted),
                                      rejected_quantity=str(rejected), reject_reason="挤压破损" if rejected else None,
                                      inspection_note="果面和包装检查", batch_code=code, storage_location="冷藏间")])
        inspector.action("inspect", id=rid)
        keeper.action("post_receipt", id=rid)
        batch = next(b for b in admin.call("data")["inventory"] if b["batch_code"]==code)
        assert Decimal(batch["quantity_on_hand"]) == accepted
        receipts.append(rid)
        batches.append(batch["id"])
    logistics.action("close_shipment", id=ship, shortage_reason="装箱短装 200 g")
    production = maker.save("production_run", production_no=prefix, product_name="草莓蛋糕", maker_id=actors["maker"])
    issue = maker.save("stock_document", document_no=prefix+"-I", type="ISSUE", handled_by=actors["maker"],
                       production_run_id=production, purpose="制作草莓蛋糕", lines=[
                           dict(batch_id=batches[0],quantity="1000"),dict(batch_id=batches[1],quantity="500")])
    maker.action("post_stock", id=issue)
    waste = clerk.save("stock_document", document_no=prefix+"-W", type="WASTE", handled_by=actors["clerk"],
                       waste_reason="制作修整", disposal_note="称重后分类处置", lines=[dict(batch_id=batches[0],quantity="100")])
    admin.action("post_stock", id=waste)
    maker.action("complete_run", id=production, output_quantity=12)

    data = admin.call("data")
    sl_row=next(s for s in data["shipment_line"] if s["id"]==sl)
    assert Decimal(sl_row["shipped_quantity"])==5000 and Decimal(sl_row["shortage_quantity"])==200
    assert sl_row["shortage_reason"]=="装箱短装 200 g"
    values=[Decimal(next(b["quantity_on_hand"] for b in data["inventory"] if b["id"]==bid)) for bid in batches]
    assert values==[1700,1300]
    print("A09、A11、A15、A16 发货 5000，两次合格 2800/1800、拒收 200、短缺 200；领用 1000/500、损耗 100，结余 1700/1300 g")

    result=admin.call("stats?"+urlencode(dict(ingredient_id=ingredient,supplier_id=supplier,start=today.isoformat(),end=today.isoformat())))
    assert len(result["rows"])==1
    totals=result["rows"][0]
    metrics=["received","accepted","rejected","shortage","issued","wasted","stock"]
    assert [Decimal(totals[k]) for k in metrics]==[4800,4600,200,200,1500,100,3000]
    print("A24 独立供应商统计：实收/合格/拒收/短缺/领用/损耗/库存",*[totals[k] for k in metrics])
    logistics.action("append_node", shipment_id=ship, event_type="HANDLING", occurred_at=today.isoformat()+"T02:00",
                     location="福州中转区", note="补录复查记录")
    repeat=admin.call("stats?"+urlencode(dict(ingredient_id=ingredient,supplier_id=supplier,start=today.isoformat(),end=today.isoformat())))
    assert repeat["rows"]==result["rows"]
    print("A27 增加一条物流节点后，入账统计逐字段一致")

    def trace(kind,key):
        return admin.call("trace?"+urlencode(dict(kind=kind,id=key)))

    forward=trace("source_lot",lot)
    backward=trace("production_run",production)
    for result in (forward, backward):
        assert [s["id"] for s in result["sources"]]==[lot]
        assert [s["id"] for s in result["shipments"]]==[ship]
        assert {r["id"] for r in result["receipts"]}==set(receipts)
        assert {r["id"] for r in result["batches"]}==set(batches)
        assert [p["id"] for p in result["runs"]]==[production]
        assert [(r["batch_id"],Decimal(r["quantity"])) for r in result["usage"] if r["type"]=="ISSUE"]==list(zip(batches,[1000,500]))
    assert any(u["document_id"]==waste for u in forward["usage"])
    print("A25 两方向均查到同一来源、运输单、两张验收单和两个原料批次；由来源查得制作及损耗去向")

    tracked=trace("ingredient_batch",batches[0])
    assert all(e["occurred_at"] and e["recorded_at"] and e["actor_name_snapshot"] and e["responsible_name_snapshot"] for e in tracked["events"])
    roles={e["event_type"]:(e["actor_user_id"],e["responsible_user_id"]) for e in tracked["events"]}
    for event,operator,responsible in [
            ("来源确认","buyer","buyer"),("运输节点","logistics","logistics"),("到货验收","inspector","inspector"),
            ("验收入账","keeper","keeper"),("制作领用","maker","maker"),("制作完成","maker","maker"),
            ("损耗确认","admin","clerk")]:
        assert roles[event]==(actors[operator],actors[responsible]), (event,roles)
    assert any(n["external_handler"]=="林师傅" and n["occurred_at"] and n["recorded_at"] for n in tracked["nodes"])
    for bid,balance in zip(batches,values):
        ids={l["id"] for l in data["stock_document_line"] if l["batch_id"]==bid}
        assert sum(Decimal(m["quantity_delta"]) for m in data["stock_movement"] if m["line_id"] in ids)==balance
    print("A26、A28 七项责任事件、经办人和负责人快照及时间均可查，两批流水差额各 0 g")
    print("现录批号",prefix)


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("base")
    run(parser.parse_args().base)
