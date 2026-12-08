"""Exercise catalog, logistics and stock rules in a disposable seeded lab database.

Run on the day the seed was loaded so its four expiry fixtures match the business date:
    python workflow_acceptance.py http://127.0.0.1:8080
This prints a QA tag and retains its test records in the disposable database.
To check posting at 23:59 and 00:00, pass the tag to business-day-boundary.sql
using the gsql command in that file, then run:
    python workflow_acceptance.py http://127.0.0.1:8080 --check-boundary QA-xxxxxxxx
"""

import argparse
from datetime import date, timedelta
from decimal import Decimal
from http.cookiejar import CookieJar
import json
from urllib.error import HTTPError
from urllib.parse import urlencode
from urllib.request import build_opener, HTTPCookieProcessor, Request
from uuid import uuid4


def expiry_boundaries(data):
    today = date.fromisoformat(data["business_date"])
    actual = {b["batch_code"]:(date.fromisoformat(b["expires_on"])-today,b["expiry_status"]) for b in data["inventory"]}
    expected = {"CREAM-H":(-1,"EXPIRED"), "CREAM-D":(0,"NEAR"), "STRAW-A":(3,"NEAR"), "CREAM-N":(4,"NORMAL")}
    for code,(days,status) in expected.items():
        assert actual[code] == (timedelta(days=days),status), (code,actual[code],days,status)
    print("A21 D-1 过期、D 和 D+3 临期、D+4 正常通过（初次装载当天）")


def check_boundary(base, tag):
    admin=Client(base)
    admin.call("login", {"username":"admin","password":"Dessert123!"})
    data=admin.call("data")
    expiry_boundaries(data)
    today=date.fromisoformat(data["business_date"])
    source=next(s for s in data["source_lot"] if s["lot_no"] == tag+"-新来源")
    for day,expected,code,clock in [(today-timedelta(days=1),12,"A","23:59"),(today,10,"B","00:00")]:
        receipt=next(r for r in data["receipt"] if r["receipt_no"]==tag+"-"+code)
        assert receipt["posted_at"][:16] == day.isoformat()+"T"+clock, receipt
        criteria=dict(ingredient_id=source["ingredient_id"],supplier_id=source["supplier_id"],origin_id=source["origin_id"],
                      season_label=source["season_label"],start=day.isoformat(),end=day.isoformat())
        row=admin.call("stats?"+urlencode(criteria))["rows"][0]
        assert Decimal(row["received"]) == expected and Decimal(row["accepted"]) == expected, row
        print("A29",receipt["receipt_no"],receipt["posted_at"],"当日实收与合格各",row["accepted"],"g")


class Client:
    def __init__(self, base):
        self.base = base.rstrip("/") + "/api/"
        self.open = build_opener(HTTPCookieProcessor(CookieJar())).open

    def call(self, route, body=None, expected=200):
        headers = {"Content-Type": "application/json"}
        data = json.dumps(body).encode() if body is not None else None
        try:
            with self.open(Request(self.base + route, data=data, headers=headers), timeout=20) as res:
                status, payload = res.status, json.load(res)
        except HTTPError as err:
            status, payload = err.code, json.load(err)
        assert status == expected, (route, expected, status, payload)
        return payload

    def action(self, action, expected=200, **body):
        return self.call("action/" + action, body, expected)

    def save(self, table, **values):
        return self.action("save", table=table, **values)["id"]


def main(base):
    admin, clerk = Client(base), Client(base)
    admin.call("me", expected=401)
    admin.call("login", {"username": "admin", "password": "Dessert123!"})
    clerk.call("login", {"username": "clerk", "password": "Dessert123!"})
    clerk.action("save", expected=403, table="ingredient_category", name="QA 资料")
    print("A01 店长、店员与会话权限通过")

    tag = "QA-" + uuid4().hex[:8]
    data = admin.call("data")
    today = date.fromisoformat(data["business_date"])
    expiry_boundaries(data)
    category = admin.save("ingredient_category", name=tag)
    admin.save("ingredient_category", id=category, name=tag + " 改")
    assert next(r for r in admin.call("data")["ingredient_category"] if r["id"] == category)["name"].endswith("改")
    admin.action("delete", table="ingredient_category", id=category)
    assert all(r["id"] != category for r in admin.call("data")["ingredient_category"])
    # Use unreferenced fixtures so deletion remains an ordinary catalog operation.
    for table, values, field in [
            ("ingredient", dict(name=tag, code=tag+"D", category_id=1, base_unit="g"), "name"),
            ("supplier", dict(name=tag, code=tag+"D", purchase_owner_id=1), "name"),
            ("origin_site", dict(site_name=tag, code=tag+"D"), "site_name"),
            ("ingredient_season", dict(label=tag, ingredient_id=3, origin_id=3, start_month=1,
                                       end_month=1, valid_from="1900-01-01", valid_to="1900-01-31"), "label")]:
        key = admin.save(table, **values)
        admin.save(table, id=key, **{field:tag+" 改"})
        assert next(r[field] for r in admin.call("data")[table] if r["id"] == key) == tag+" 改"
        admin.action("delete", table=table, id=key)
        assert all(r["id"] != key for r in admin.call("data")[table])
    print("A02 分类、食材、供应商、产地、季节增删改查通过")

    ingredient = admin.save("ingredient", name=tag, code=tag, category_id=1, base_unit="g")
    supplier = admin.save("supplier", name=tag + " 供应商", code=tag, purchase_owner_id=1)
    site = admin.save("origin_site", code=tag, site_name=tag + " 产地")
    season_key = dict(ingredient_id=ingredient, origin_id=site, valid_from="2020-01-01", valid_to="2099-12-31")
    winter_rule=admin.save("ingredient_season", **season_key, label="冬春", start_month=11, end_month=4)
    admin.action("save", expected=400, table="ingredient_season", **season_key, label="冲突", start_month=4, end_month=6)
    season_lots = []
    for month in (11, 1, 4, 7):
        day = date(today.year - 1, month, 1)
        values = dict(lot_no=tag + "-" + str(month), ingredient_id=ingredient, supplier_id=supplier, origin_id=site,
                      harvested_on=day.isoformat(), expires_on=(today + timedelta(days=14)).isoformat(), purchase_owner_id=1)
        lot = admin.save("source_lot", **values)
        admin.action("confirm_source", id=lot)
        record = next(r for r in admin.call("data")["source_lot"] if r["id"] == lot)
        assert record["season_label"] == ("待补充" if month == 7 else "冬春"), record
        admin.action("save", expected=409, table="source_lot", **values)
        season_lots.append(lot)
    print("A04、A05 联合唯一、跨年三个月份、非供应月和重叠拦截通过")

    admin.save("supplier", id=supplier, name=tag + " 新名称", is_active=False)
    admin.save("origin_site", id=site, site_name=tag+" 新产地")
    admin.save("ingredient_season", id=winter_rule, label="冬春新标记")
    lots = admin.call("data")["source_lot"]
    saved = json.loads(next(r["source_snapshot"] for r in lots if r["id"] == season_lots[0]))
    assert (saved["supplier_name"], saved["site_name"], saved["season_label"]) == (tag+" 供应商", tag+" 产地","冬春")
    admin.action("save", expected=400, table="source_lot", **{**values, "lot_no": tag + "-停用"})
    admin.save("supplier", id=supplier, is_active=True)
    new_lot = admin.save("source_lot", **{**values, "lot_no":tag+"-新来源"})
    admin.action("confirm_source", id=new_lot)
    new_snapshot = next(r["source_snapshot"] for r in admin.call("data")["source_lot"] if r["id"] == new_lot)
    assert json.loads(new_snapshot)["supplier_name"] == tag+" 新名称"
    fresh=admin.save("source_lot", **{**values,"lot_no":tag+"-新季节","harvested_on":date(today.year-1,1,1).isoformat()})
    admin.action("confirm_source",id=fresh)
    fresh_record=next(s for s in admin.call("data")["source_lot"] if s["id"]==fresh)
    fresh_snapshot=json.loads(fresh_record["source_snapshot"])
    assert (fresh_snapshot["site_name"],fresh_record["season_label"])==(tag+" 新产地","冬春新标记")
    print("A03、A06 停用后禁止新业务并保留确认快照通过")

    shipment = admin.save("shipment", shipment_no=tag, supplier_id=supplier, carrier_name="教学配送", tracking_no=tag,
                          logistics_owner_id=1, lines=[{"source_lot_id": season_lots[0], "shipped_quantity": "25"}])
    admin.action("dispatch", id=shipment)
    event = admin.action("append_node", shipment_id=shipment, event_type="TRANSIT", location="中转区",
                         occurred_at=today.isoformat() + "T01:00", note="转运", responsible_user_id=2)["id"]
    admin.action("append_node", shipment_id=shipment, event_type="CORRECTION", location="中转冷藏区", occurred_at=today.isoformat() + "T01:00",
                 supersedes_id=event, note="补充库区", responsible_user_id=2)
    admin.action("handover", table="shipment", id=shipment, responsible_user_id=2, note="换班交接")
    clerk.action("arrive", id=shipment)
    trace = admin.call("trace?" + urlencode(dict(kind="source_lot", id=season_lots[0])))
    nodes = trace["nodes"]
    assert any(n["supersedes_id"] == event for n in nodes)
    assert any(n["id"] == event and n["occurred_at"] and n["recorded_at"] for n in nodes)
    assert any(r["event_type"] == "责任交接" and r["responsible_user_id"] == 2 for r in trace["events"])
    print("A07、A08 运输节点发生与登记时间、更正与责任交接通过")

    line_id = next(r["id"] for r in admin.call("data")["shipment_line"] if r["shipment_id"] == shipment)
    line = dict(shipment_line_id=line_id, delivered_quantity="20", accepted_quantity="0", rejected_quantity="19", reject_reason="包装破损")
    receipt = admin.save("receipt", receipt_no=tag, shipment_id=shipment, received_by=1, warehouse_owner_id=1, lines=[line])
    msg=admin.action("inspect", expected=400, id=receipt)
    assert "相差" in msg["error"]
    line["rejected_quantity"] = "20"
    admin.save("receipt", id=receipt, lines=[line])
    admin.action("inspect", id=receipt)
    admin.action("post_receipt", id=receipt)
    admin.action("post_receipt", id=receipt)
    admin.action("close_shipment", expected=400, id=shipment)
    clerk.action("close_shipment", id=shipment, shortage_reason="短装 5 g")
    trace = admin.call("trace?" + urlencode(dict(kind="source_lot", id=season_lots[0])))
    assert len(trace["receipts"]) == 1 and not trace["batches"]
    stats = admin.call("stats?" + urlencode(dict(ingredient_id=ingredient, supplier_id=supplier, origin_id=site,
                                               season_label="冬春", start=today.isoformat(), end=today.isoformat())))["rows"]
    assert len(stats)==1 and [Decimal(stats[0][k]) for k in ("received","accepted","rejected","shortage","stock")] == [20,0,20,5,0]
    tomorrow = (today+timedelta(days=1)).isoformat()
    next_day = admin.call("stats?" + urlencode(dict(ingredient_id=ingredient,start=tomorrow,end=tomorrow)))["rows"]
    assert Decimal(next_day[0]["received"]) == 0 and Decimal(next_day[0]["shortage"]) == 0
    print("A10、A11、A14、A27 实收校验、短缺原因、全部拒收、维度和日期筛选通过")

    second_ship = admin.save("shipment", shipment_no=tag+"-2", supplier_id=supplier, carrier_name="教学配送", tracking_no=tag+"-2",
                             logistics_owner_id=1, lines=[{"source_lot_id":new_lot, "shipped_quantity":"22"}])
    admin.action("dispatch", id=second_ship)
    admin.action("arrive", id=second_ship)
    sl = next(r["id"] for r in admin.call("data")["shipment_line"] if r["shipment_id"] == second_ship)
    batch_ids=[]
    for suffix, amount in (("A","12"),("B","10")):
        code = tag+"-"+suffix
        rec = admin.save("receipt", receipt_no=code, shipment_id=second_ship, received_by=1, warehouse_owner_id=1,
                         lines=[dict(shipment_line_id=sl, delivered_quantity=amount, accepted_quantity=amount,
                                     rejected_quantity="0", inspection_note="外观正常", batch_code=code)])
        admin.action("inspect", id=rec)
        admin.action("post_receipt", id=rec)
        batch_ids.append(next(row["id"] for row in admin.call("data")["inventory"] if row["batch_code"] == code))
    second_run = admin.save("production_run", production_no=tag+"-2", product_name="双批次回滚", maker_id=1)
    failing = admin.save("stock_document", document_no=tag+"-差额", type="ISSUE", handled_by=1, production_run_id=second_run,
                         lines=[dict(batch_id=batch_ids[0],quantity="3"),dict(batch_id=batch_ids[1],quantity="30")])
    admin.action("post_stock", expected=400, id=failing)
    after = admin.call("data")
    qty = {b["id"]:Decimal(b["quantity_on_hand"]) for b in after["inventory"]}
    assert [qty[b] for b in batch_ids] == [12,10]
    no_movements = {l["id"] for l in after["stock_document_line"] if l["document_id"] == failing}
    assert all(m["line_id"] not in no_movements for m in after["stock_movement"])
    assert next(row["status"] for row in after["stock_document"] if row["id"] == failing) == "DRAFT"
    print("A17、A18 双批次领用次行不足，余额、流水和草稿整单回滚通过")

    waste = clerk.save("stock_document",document_no=tag+"-损耗",type="WASTE",handled_by=2,waste_reason="修整",
                       disposal_note="分类处置",lines=[dict(batch_id=batch_ids[0],quantity="1")])
    clerk.action("post_stock",expected=403,id=waste)
    admin.action("post_stock",id=waste)
    after = admin.call("data")
    assert Decimal(next(b["quantity_on_hand"] for b in after["inventory"] if b["id"] == batch_ids[0])) == 11
    assert next(d["posted_by"] for d in after["stock_document"] if d["id"] == waste) == 1
    print("A16、A23 店员登记损耗、店长确认并扣账通过")

    expired = next(b["id"] for b in data["inventory"] if b["expiry_status"] == "EXPIRED")
    run = admin.save("production_run", production_no=tag, product_name="验收样品", maker_id=1)
    issue = dict(table="stock_document", type="ISSUE", handled_by=1, production_run_id=run, document_no=tag)
    for quantity in ("0", "-1", "0.0001"):
        admin.action("save", expected=400, **issue, lines=[dict(batch_id=expired,quantity=quantity)])
    doc = admin.action("save", **issue, lines=[dict(batch_id=expired,quantity="1")])["id"]
    admin.action("post_stock", expected=400, id=doc)
    admin.action("delete", table="stock_document", id=doc)
    admin.action("delete", table="production_run", id=run)
    future = admin.save("source_lot", **{**values, "lot_no":tag+"-未来", "harvested_on":tomorrow})
    admin.action("confirm_source", expected=400, id=future)
    egg = next(r["id"] for r in data["ingredient"] if r["base_unit"] == "piece")
    eggs = admin.save("source_lot", **{**values, "lot_no":tag+"-鸡蛋", "ingredient_id":egg,
                                      "harvested_on":today.isoformat(),"expires_on":today.isoformat()})
    admin.action("confirm_source", id=eggs)
    admin.action("save", expected=400, table="shipment", shipment_no=tag+"-蛋", carrier_name="教学配送", tracking_no=tag,
                 supplier_id=supplier, lines=[dict(source_lot_id=eggs,shipped_quantity="1.5")])
    print("A22 零、负、四位小数、非整数个、未来来源及过期批次拦截通过")
    day_ship=admin.save("shipment",shipment_no=tag+"-蛋",carrier_name="教学配送",tracking_no=tag,supplier_id=supplier,
                        lines=[dict(source_lot_id=eggs,shipped_quantity="1")])
    admin.action("dispatch",id=day_ship)
    admin.action("arrive",id=day_ship)
    line_id=next(s["id"] for s in admin.call("data")["shipment_line"] if s["shipment_id"]==day_ship)
    day_receipt=admin.save("receipt",receipt_no=tag+"-蛋",shipment_id=day_ship,lines=[
        dict(shipment_line_id=line_id,delivered_quantity="1",accepted_quantity="1",rejected_quantity="0",batch_code=tag+"-蛋")])
    admin.action("inspect",id=day_receipt)
    admin.action("post_receipt",id=day_receipt)
    day_batch=next(b["id"] for b in admin.call("data")["inventory"] if b["batch_code"]==tag+"-蛋")
    day_run=admin.save("production_run",production_no=tag+"-蛋",product_name="有效期边界样品")
    use=admin.save("stock_document",document_no=tag+"-蛋",type="ISSUE",production_run_id=day_run,lines=[dict(batch_id=day_batch,quantity="1")])
    admin.action("post_stock",id=use)
    day_batch_data=next(b for b in admin.call("data")["inventory"] if b["id"]==day_batch)
    assert day_batch_data["expiry_status"]=="NEAR" and Decimal(day_batch_data["quantity_on_hand"])==0
    print("A21 到期日当天验收 1 个、入账领用 1 个，余额 0 个")
    print("验证批号", tag)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("base", help="试验副本的应用地址")
    parser.add_argument("--check-boundary", metavar="QA_TAG",
                        help="用同一 QA_TAG 执行 business-day-boundary.sql 后，核对两日的 API 汇总")
    options=parser.parse_args()
    if options.check_boundary:
        check_boundary(options.base, options.check_boundary)
    else:
        main(options.base)

