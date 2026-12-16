import argparse
import csv
import json
import urllib.request
import psycopg


def val(v, cast=str):
    if v is None or v.strip() == "":
        return None
    return cast(v.strip())


def http_get(url, token):
    headers = {"Authorization": f"Bearer {token}"} if token else {}
    req = urllib.request.Request(url, headers=headers)
    with urllib.request.urlopen(req, timeout=15) as r:
        return json.loads(r.read())


def load_plans(conn, path):
    with open(path, encoding="utf-8-sig", newline="") as f:
        rows = [
            (
                val(r["plan_id"]), val(r["owner_company_name"]), val(r["owner_office_number"]),
                val(r["plan_type_name"]), val(r["period"]), val(r["transport_type_name"]),
                val(r["number_of_buses"], int), val(r["allocated_haj"], int),
                val(r["timing_start_at"]), val(r["timing_start_at_hijri"]),
                val(r["timing_end_at"]), val(r["timing_end_at_hijri"]),
                val(r["get_parking_name"]), val(r["get_parking_geom"]),
                val(r["set_parking_name"]), val(r["set_parking_geom"]),
                val(r["start_point_name"]), val(r["start_point_geom"]),
                val(r["entrance_name"]), val(r["entrance_point_geom"]),
                val(r["entrance_polygon"]), val(r["end_point_name"]),
                val(r["end_geom"]), val(r["path_geom"]),
                val(r["internal_path"]), val(r["updated_at"]),
            )
            for r in csv.DictReader(f)
        ]
    with conn.cursor() as cur:
        cur.executemany(
            "INSERT INTO ref.plan VALUES (" + ",".join(["%s"] * 26) + ") ON CONFLICT (plan_id) DO NOTHING",
            rows,
        )
    print(f"ref.plan: {len(rows)} rows")


def load_buses(conn, path):
    with open(path, encoding="utf-8-sig", newline="") as f:
        rows = [
            (
                val(r["bus_id"]), val(r["service_company"]), val(r["carrier_code"]),
                val(r["carrier_name_en"]), val(r["plate"]), val(r["category"]),
                val(r["seats"], int),
            )
            for r in csv.DictReader(f)
        ]
    with conn.cursor() as cur:
        cur.executemany(
            "INSERT INTO ref.bus VALUES (%s,%s,%s,%s,%s,%s,%s) ON CONFLICT (bus_id) DO NOTHING",
            rows,
        )
    print(f"ref.bus: {len(rows)} rows")

# ==============================================================================
# دالة load_bridge: جسر الربط والترجمة بين البث المباشر والبيانات المرجعية
# ------------------------------------------------------------------------------
# المشكلة التي تحلها:
# 1. حزم الـ GPS المباشرة (WebSocket) ترسل فقط رقم جهاز التتبع الرقمي (b_id)،
#    ولا تحتوي على رقم الحافلة الحقيقي (bus_id) ولا رقم الخطة التشغيلية (plan_id).
# 2. ملفات البيانات الثابتة (buses.csv و plans.csv) تحتوي على تفاصيل الحافلات
#    والخطط، لكنها لا تعرف رقم التتبع (b_id) الذي ولّده المحاكي وقت التشغيل.
#
# آلية العمل:
# - تتصل الدالة بنقطة النهاية (GET /buses) في المحاكي بنظام تقسيم الصفحات (Pagination)
#   بواقع 500 سجل في كل دفعة حتى تسحب كامل الأسطول (2,090 حافلة).
# - تبني قاموس ترجمة في جدول (ref.bus_bridge) يجمع الثلاثة معاً:
#   (b_id رقم التتبع الحي <-> bus_id رقم الحافلة الفعلي <-> plan_id رقم الخطة).
#   تمت إعادة تشغيل المحاكي وتغيّرت توزيعات الخطط دون تكرار الصفوف.
# ==============================================================================
def load_bridge(conn, api_url, token):
    items, offset, limit = [], 0, 500
    while True:
        d = http_get(f"{api_url.rstrip('/')}/buses?offset={offset}&limit={limit}", token)
        batch = d.get("items", [])
        items.extend(batch)
        if len(items) >= d.get("total", 0) or not batch:
            break
        offset += limit

    rows = [
        (
            b.get("bId"), b.get("busId"), b.get("planId"), b.get("plate"),
            b.get("seats"), b.get("category"), b.get("carrier"), b.get("company"),
            b.get("ownerOfficeNumber"), b.get("planType"), b.get("phase"),
            b.get("transportType"), b.get("trips"), b.get("synthetic"),
        )
        for b in items
    ]
    with conn.cursor() as cur:
        cur.executemany(
            "INSERT INTO ref.bus_bridge VALUES (" + ",".join(["%s"] * 14) + ",now()) "
            "ON CONFLICT (b_id) DO UPDATE SET bus_id=EXCLUDED.bus_id, plan_id=EXCLUDED.plan_id, loaded_at=now()",
            rows,
        )
    print(f"ref.bus_bridge: {len(rows)} rows")


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--api-url", default="http://localhost:8080")
    p.add_argument("--dsn", default="postgresql://student:student@127.0.0.1:5432/transit?connect_timeout=5")
    p.add_argument("--token")
    a = p.parse_args()

    with psycopg.connect(a.dsn) as conn:
        load_plans(conn, "data/plans.csv")
        load_buses(conn, "data/buses.csv")
        load_bridge(conn, a.api_url, a.token)
        conn.commit()


if __name__ == "__main__":
    main()