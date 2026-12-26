"""
QIMS - QuickGen Inventory Management System
Web interface for the quickgen_inventory MySQL database.

Run:  python app.py      then open  http://localhost:5000
"""
import csv
import io
import re
import time
from collections import Counter
from datetime import date, datetime
from decimal import Decimal
from functools import wraps

import pymysql
import pymysql.cursors
from flask import Flask, Response, g, jsonify, request, send_from_directory, session
from flask.json.provider import DefaultJSONProvider

import config


class Provider(DefaultJSONProvider):
    def default(self, o):
        if isinstance(o, Decimal):
            return float(o)
        if isinstance(o, datetime):
            return o.strftime("%Y-%m-%d %H:%M:%S")
        if isinstance(o, date):
            return o.isoformat()
        return super().default(o)


app = Flask(__name__, static_folder="static", static_url_path="/static")
app.json = Provider(app)
app.json.sort_keys = False
app.secret_key = config.SECRET_KEY
app.config.update(SESSION_COOKIE_SAMESITE="Lax", SESSION_COOKIE_HTTPONLY=True)

# ----------------------------------------------------------------------
# Roles. These mirror the GRANT statements in 01_quickgen_inventory.sql.
# ----------------------------------------------------------------------
ALL_CAPS = {"operate", "master", "receive", "allocate", "project_edit", "sell", "dispose",
            "stock_edit", "reports", "reports_basic", "users", "audit", "console", "rules"}
CAPS = {
    "Administrator": ALL_CAPS,
    "Inventory Manager": {"operate", "master", "receive", "allocate", "project_edit", "sell",
                          "dispose", "stock_edit", "reports", "reports_basic"},
    "Store Officer": {"operate", "reports_basic"},
    "Project Manager": {"reports", "reports_basic"},
}

REPORTS = {
    "asset_overview":   ("v_asset_overview", "Asset overview", "Where every asset is, its state and who has it", "ORDER BY Asset_Tag", True),
    "overdue":          ("v_overdue_assignments", "Overdue items", "Issued items not returned by their due date", "ORDER BY Days_Overdue DESC", True),
    "stock":            ("v_stock_available", "Bulk stock available", "Quantity left on each bulk receipt line", "ORDER BY Item_Name", True),
    "inventory_summary": ("v_inventory_summary", "Inventory summary", "Asset count by category and status", "ORDER BY Category_Name, Status", False),
    "warranty":         ("v_warranty_expiring", "Warranties ending soon", "Warranties that end in the next 90 days", "ORDER BY Days_Left", False),
    "maintenance_cost": ("v_maintenance_cost", "Maintenance cost", "Repairs and total cost per asset", "ORDER BY Total_Cost DESC", False),
    "sales_profit":     ("v_sales_profit", "Sales profit", "Revenue, cost and profit on every sale line", "ORDER BY Sale_Date DESC, Sale_ID", False),
    "borrowed":         ("v_borrowed_due_back", "Borrowed and client items", "Items that must go back to their owner", "ORDER BY Days_Left", False),
    "employee_history": ("v_employee_history", "Employee issue history", "Everything each employee has been issued", "ORDER BY Issue_Date DESC", False),
}

FINAL = ("Sold", "Returned to Owner", "Retired")


# ----------------------------------------------------------------------
# Database helpers
# ----------------------------------------------------------------------
class ApiError(Exception):
    def __init__(self, message, status=400):
        super().__init__(message)
        self.message, self.status = message, status


def connect():
    return pymysql.connect(
        host=config.DB_HOST, port=config.DB_PORT, user=config.DB_USER,
        password=config.DB_PASSWORD, database=config.DB_NAME, charset="utf8mb4",
        cursorclass=pymysql.cursors.DictCursor, autocommit=False, connect_timeout=5)


def db():
    if "db" not in g:
        g.db = connect()
        g.trace = []
    return g.db


@app.teardown_appcontext
def close_db(_):
    conn = g.pop("db", None)
    if conn is not None:
        try:
            conn.close()
        except Exception:
            pass


def q(sql, args=()):
    """Read rows."""
    cur = db().cursor()
    cur.execute(sql, args)
    rows = list(cur.fetchall()) if cur.description else []
    cur.close()
    return rows


def one(sql, args=()):
    rows = q(sql, args)
    return rows[0] if rows else None


def ex(sql, args=()):
    """Run a write (INSERT / UPDATE / CALL) and remember it so the screen can show the SQL."""
    cur = db().cursor()
    cur.execute(sql, args)
    last = cur.lastrowid
    shown = getattr(cur, "_executed", sql)
    g.trace.append(re.sub(r"\s+", " ", shown).strip())
    # drain extra result sets from CALL
    try:
        while cur.nextset():
            pass
    except Exception:
        pass
    cur.close()
    return last


def today():
    return date.today().isoformat()


def need(d, *keys):
    missing = [k for k in keys if d.get(k) in (None, "")]
    if missing:
        raise ApiError("Please fill in: " + ", ".join(m.replace("_", " ") for m in missing) + ".")


def val(d, key, default=None):
    v = d.get(key)
    return default if v in (None, "") else v


def to_int(v, name="value"):
    try:
        return int(v)
    except (TypeError, ValueError):
        raise ApiError(f"{name} must be a whole number.")


def to_pos_int(v, name="Quantity"):
    n = to_int(v, name)
    if n <= 0:
        raise ApiError(f"{name} must be greater than zero.")
    return n


# Friendly wording for database errors. The raw MySQL message is always sent too.
CHECK_TEXT = {
    "chk_tr_locations": "The new location must be different from the current one.",
    "chk_asg_due": "The due date cannot be before the issue date.",
    "chk_asg_return": "The return date cannot be before the issue date.",
    "chk_line_qty": "Quantity must be greater than zero.",
    "chk_line_cost": "Cost cannot be negative.",
    "chk_pa_dates": "The removal date cannot be before the allocation date.",
    "chk_project_expected_end": "The expected end date cannot be before the start date.",
    "chk_project_actual_end": "The actual end date cannot be before the start date.",
    "chk_mt_cost": "Cost cannot be negative.",
    "chk_sal_price": "Price cannot be negative.",
    "chk_ssl_qty": "Quantity must be greater than zero.",
    "chk_ssl_price": "Price cannot be negative.",
    "chk_sm_qty": "Quantity must be greater than zero.",
    "chk_sm_project": "Allocating or releasing stock must name the project allocation.",
    "chk_disp_recipient": "Choose who the item is returned to.",
}
UNIQUE_TEXT = {
    "uk_asset_tag": "That asset tag is already used by another asset.",
    "uk_asset_serial": "That serial number is already used by another asset.",
    "uk_employee_email": "That email address already belongs to an employee.",
    "uk_user_username": "That username is taken.",
    "uk_user_employee": "This employee already has a user account.",
    "uk_category_name": "A category with that name already exists.",
    "uk_location_building_room": "That room already exists in that building.",
    "uk_sal_asset": "This asset has already been sold.",
    "uk_disp_pa": "This asset already has a disposition.",
}


def friendly(code, msg):
    if code == 1644:  # SIGNAL from our triggers and procedures
        return msg
    if code in (4025, 3819):
        m = re.search(r"[`']([a-z_0-9]+)[`']", msg)
        return CHECK_TEXT.get(m.group(1), "A value breaks a rule of the database.") if m else msg
    if code == 1062:
        m = re.search(r"for key '(?:[^']*\.)?([a-z_0-9]+)'", msg)
        return UNIQUE_TEXT.get(m.group(1), "That value already exists.") if m else "That value already exists."
    if code == 1451:
        return "This record is used elsewhere, so it cannot be deleted or changed this way."
    if code == 1452:
        return "One of the chosen records does not exist."
    if code in (1048, 1364):
        return "A required field is missing."
    if code in (1292, 1411, 1525):
        return "One of the dates or numbers is not valid."
    if code == 1406:
        return "A value is too long for its field."
    return msg


def allowed(role, cap):
    return cap is None or cap in CAPS.get(role, set())


def api(cap=None, public=False):
    def deco(fn):
        @wraps(fn)
        def wrapper(*a, **kw):
            user = session.get("user")
            if not public:
                if not user:
                    return jsonify(error="Please log in."), 401
                if not allowed(user["role"], cap):
                    return jsonify(error=f"The {user['role']} role is not allowed to do this."), 403
            try:
                res = fn(*a, **kw)
                if isinstance(res, Response) or (isinstance(res, tuple) and len(res) == 2 and not isinstance(res[0], (list, dict))):
                    return res
                if request.method != "GET" and "db" in g:
                    g.db.commit()
                    body = res if isinstance(res, dict) else {"data": res}
                    body.setdefault("ok", True)
                    body["sql"] = g.trace[-14:]
                    return jsonify(body)
                return jsonify(res)
            except ApiError as e:
                if "db" in g:
                    g.db.rollback()
                return jsonify(error=e.message), e.status
            except pymysql.MySQLError as e:
                if "db" in g:
                    try:
                        g.db.rollback()
                    except Exception:
                        pass
                code = e.args[0] if e.args else 0
                msg = e.args[1] if len(e.args) > 1 else str(e)
                if code in (2002, 2003, 2013, 1044, 1045, 1049, 1698):
                    return jsonify(error="Cannot reach the database. Check config.py (host, user, password, database name).",
                                   db_code=code, db_message=str(msg)), 503
                return jsonify(error=friendly(code, str(msg)), db_code=code, db_message=str(msg)), 400
        return wrapper
    return deco


# ----------------------------------------------------------------------
# Pages and session
# ----------------------------------------------------------------------
@app.get("/")
def index():
    return send_from_directory(app.static_folder, "index.html")


FAILS = {}  # username -> (count, locked_until)


@app.get("/api/health")
@api(public=True)
def health():
    row = one("SELECT VERSION() AS version, DATABASE() AS db")
    return {"ok": True, "version": row["version"], "database": row["db"]}


@app.post("/api/login")
@api(public=True)
def login():
    d = request.get_json(force=True, silent=True) or {}
    need(d, "username", "password")
    uname = d["username"].strip().lower()
    count, until = FAILS.get(uname, (0, 0))
    if until > time.time():
        raise ApiError(f"Too many wrong attempts. Try again in {int((until - time.time()) // 60) + 1} minute(s).", 429)
    u = one("""SELECT ua.User_ID, ua.Username, ua.Is_Active, r.Role_Name, e.Employee_Name, e.Department
               FROM USER_ACCOUNT ua JOIN ROLE r ON r.Role_ID = ua.Role_ID
               JOIN EMPLOYEE e ON e.Employee_ID = ua.Employee_ID
               WHERE LOWER(ua.Username) = %s AND ua.Password_Hash = SHA2(%s, 256)""",
            (uname, d["password"]))
    if not u:
        count += 1
        FAILS[uname] = (count, time.time() + 300 if count >= 5 else 0)
        raise ApiError("Wrong username or password.", 401)
    if not u["Is_Active"]:
        raise ApiError("This account is switched off. Ask an administrator.", 403)
    FAILS.pop(uname, None)
    session["user"] = {"id": u["User_ID"], "username": u["Username"], "role": u["Role_Name"],
                       "name": u["Employee_Name"], "department": u["Department"]}
    return me_payload()


def me_payload():
    u = session["user"]
    return {"user": u, "caps": sorted(CAPS.get(u["role"], []))}


@app.get("/api/me")
@api()
def me():
    return me_payload()


@app.post("/api/logout")
def logout():
    session.clear()
    return jsonify(ok=True)


# ----------------------------------------------------------------------
# Lookups (dropdown data) and dashboard
# ----------------------------------------------------------------------
@app.get("/api/lookups")
@api()
def lookups():
    return {
        "categories": q("SELECT Category_ID, Category_Name FROM CATEGORY ORDER BY Category_Name"),
        "item_types": q("""SELECT it.Item_Type_ID, it.Item_Name, it.Manufacturer, it.Tracking_Method, it.Category_ID, c.Category_Name
                           FROM ITEM_TYPE it JOIN CATEGORY c ON c.Category_ID = it.Category_ID ORDER BY it.Item_Name"""),
        "locations": q("SELECT Location_ID, Building, Room_Name, CONCAT(Building, ' - ', Room_Name) AS Label FROM LOCATION ORDER BY Building, Room_Name"),
        "parties": q("""SELECT p.Party_ID, p.Party_Name, GROUP_CONCAT(r.Role_Type ORDER BY r.Role_Type SEPARATOR ',') AS Roles
                        FROM PARTY p LEFT JOIN PARTY_ROLE r ON r.Party_ID = p.Party_ID
                        GROUP BY p.Party_ID, p.Party_Name ORDER BY p.Party_Name"""),
        "employees": q("SELECT Employee_ID, Employee_Name, Department FROM EMPLOYEE ORDER BY Employee_Name"),
        "projects": q("""SELECT p.Project_ID, p.Project_Name, p.Status, p.Client_ID FROM PROJECT p ORDER BY p.Project_Name"""),
        "roles": q("SELECT Role_ID, Role_Name FROM ROLE ORDER BY Role_ID"),
        "assets": q("""SELECT a.Asset_ID, a.Asset_Tag, a.Status, a.Location_ID, it.Item_Name, rl.Resale_Allowed,
                              (SELECT pa.Project_ID FROM PROJECT_ASSET pa WHERE pa.Asset_ID = a.Asset_ID AND pa.Removal_Date IS NULL LIMIT 1) AS Project_ID
                       FROM ASSET a JOIN RECEIPT_LINE rl ON rl.Receipt_Line_ID = a.Receipt_Line_ID
                       JOIN ITEM_TYPE it ON it.Item_Type_ID = rl.Item_Type_ID ORDER BY a.Asset_Tag"""),
        "bulk_lines": q("""SELECT rl.Receipt_Line_ID, it.Item_Name, ir.Source_Type, rl.Resale_Allowed,
                                  rl.Quantity_Received, fn_available_qty(rl.Receipt_Line_ID) AS Available
                           FROM RECEIPT_LINE rl JOIN ITEM_TYPE it ON it.Item_Type_ID = rl.Item_Type_ID
                           JOIN ITEM_RECEIPT ir ON ir.Receipt_ID = rl.Receipt_ID
                           WHERE it.Tracking_Method = 'Bulk' ORDER BY it.Item_Name, rl.Receipt_Line_ID"""),
    }


@app.get("/api/dashboard")
@api()
def dashboard():
    k = one("""SELECT (SELECT COUNT(*) FROM ASSET) AS total_assets,
                      (SELECT COUNT(*) FROM v_overdue_assignments) AS overdue,
                      (SELECT COUNT(*) FROM v_warranty_expiring) AS warranty,
                      (SELECT COUNT(*) FROM v_borrowed_due_back WHERE Days_Left <= 30) AS borrowed_soon,
                      (SELECT COUNT(*) FROM MAINTENANCE WHERE Status = 'Open') AS open_repairs,
                      (SELECT COUNT(*) FROM PROJECT WHERE Status = 'Ongoing') AS ongoing_projects""")
    return {
        "kpis": k,
        "status": q("SELECT Status, COUNT(*) AS n FROM ASSET GROUP BY Status"),
        "categories": q("""SELECT Category_Name, SUM(Asset_Count) AS n FROM v_inventory_summary
                           WHERE Status NOT IN ('Sold','Returned to Owner','Retired')
                           GROUP BY Category_Name ORDER BY n DESC LIMIT 8"""),
        "overdue": q("SELECT * FROM v_overdue_assignments ORDER BY Days_Overdue DESC LIMIT 6"),
        "borrowed": q("SELECT * FROM v_borrowed_due_back WHERE Days_Left <= 60 ORDER BY Days_Left LIMIT 6"),
        "warranty": q("SELECT * FROM v_warranty_expiring ORDER BY Days_Left LIMIT 6"),
        "low_stock": q("""SELECT Item_Name, Source_Type, Quantity_Received, Quantity_Available FROM v_stock_available
                          WHERE Quantity_Available < 0.3 * Quantity_Received ORDER BY Quantity_Available LIMIT 6"""),
        "activity": [] if not allowed(session["user"]["role"], "operate") else q("""SELECT * FROM (
                           SELECT asg.Issue_Date AS Day, 'Issued' AS What, CONCAT(a.Asset_Tag, ' to ', e.Employee_Name) AS Details, asg.Assignment_ID AS Ref
                             FROM ASSIGNMENT asg JOIN PROJECT_ASSET pa ON pa.Project_Asset_ID = asg.Project_Asset_ID
                             JOIN ASSET a ON a.Asset_ID = pa.Asset_ID JOIN EMPLOYEE e ON e.Employee_ID = asg.Employee_ID
                           UNION ALL
                           SELECT asg.Return_Date, 'Returned', CONCAT(a.Asset_Tag, ' by ', e.Employee_Name, ' (', asg.Return_Condition, ')'), asg.Assignment_ID
                             FROM ASSIGNMENT asg JOIN PROJECT_ASSET pa ON pa.Project_Asset_ID = asg.Project_Asset_ID
                             JOIN ASSET a ON a.Asset_ID = pa.Asset_ID JOIN EMPLOYEE e ON e.Employee_ID = asg.Employee_ID
                             WHERE asg.Return_Date IS NOT NULL
                           UNION ALL
                           SELECT t.Transfer_Date, 'Moved', CONCAT(a.Asset_Tag, ' to ', l.Building, ' - ', l.Room_Name), t.Transfer_ID
                             FROM TRANSFER t JOIN ASSET a ON a.Asset_ID = t.Asset_ID JOIN LOCATION l ON l.Location_ID = t.To_Location_ID
                           UNION ALL
                           SELECT i.Incident_Date, CONCAT('Incident: ', i.Incident_Type), a.Asset_Tag, i.Incident_ID
                             FROM INCIDENT i JOIN ASSET a ON a.Asset_ID = i.Asset_ID
                         ) x ORDER BY Day DESC, Ref DESC LIMIT 8"""),
    }


# ----------------------------------------------------------------------
# Assets
# ----------------------------------------------------------------------
def asset_row(tag):
    a = one("SELECT Asset_ID, Asset_Tag, Status, Location_ID FROM ASSET WHERE Asset_Tag = %s", (tag,))
    if not a:
        raise ApiError("No asset has that tag.", 404)
    return a


@app.get("/api/assets")
@api()
def assets_list():
    where, args = [], []
    s = request.args.get("q", "").strip()
    if s:
        like = f"%{s}%"
        where.append("(Asset_Tag LIKE %s OR Serial_No LIKE %s OR Item_Name LIKE %s OR Current_Holder LIKE %s OR Current_Project LIKE %s)")
        args += [like] * 5
    for param, col in (("status", "Status"), ("category", "Category_Name"), ("location", "Current_Location")):
        v = request.args.get(param, "").strip()
        if v:
            where.append(f"{col} = %s")
            args.append(v)
    w = ("WHERE " + " AND ".join(where)) if where else ""
    page = max(1, int(request.args.get("page", 1) or 1))
    size = 25
    total = one(f"SELECT COUNT(*) AS n FROM v_asset_overview {w}", args)["n"]
    rows = q(f"SELECT * FROM v_asset_overview {w} ORDER BY Asset_Tag LIMIT %s OFFSET %s", args + [size, (page - 1) * size])
    return {"rows": rows, "total": total, "page": page, "size": size}


@app.get("/api/assets/<tag>")
@api()
def asset_detail(tag):
    a = one("""SELECT a.Asset_ID, a.Asset_Tag, a.Serial_No, a.Status, a.Asset_Condition, a.Warranty_Date, a.Location_ID,
                      it.Item_Name, it.Manufacturer, c.Category_Name, rl.Receipt_Line_ID, rl.Unit_Acquisition_Cost,
                      rl.Resale_Allowed, rl.Expected_Return_Date, ir.Receipt_ID, ir.Source_Type, ir.Receipt_Date,
                      prov.Party_Name AS Provider, own.Party_Name AS Owner,
                      CONCAT(l.Building, ' - ', l.Room_Name) AS Location,
                      pa.Project_Asset_ID, pa.Project_ID, p.Project_Name,
                      asg.Assignment_ID, asg.Employee_ID AS Holder_ID, e.Employee_Name AS Holder, asg.Issue_Date, asg.Due_Date
               FROM ASSET a
               JOIN RECEIPT_LINE rl ON rl.Receipt_Line_ID = a.Receipt_Line_ID
               JOIN ITEM_RECEIPT ir ON ir.Receipt_ID = rl.Receipt_ID
               JOIN PARTY prov ON prov.Party_ID = ir.Provider_Party_ID
               LEFT JOIN PARTY own ON own.Party_ID = rl.Owner_Party_ID
               JOIN ITEM_TYPE it ON it.Item_Type_ID = rl.Item_Type_ID
               JOIN CATEGORY c ON c.Category_ID = it.Category_ID
               JOIN LOCATION l ON l.Location_ID = a.Location_ID
               LEFT JOIN PROJECT_ASSET pa ON pa.Asset_ID = a.Asset_ID AND pa.Removal_Date IS NULL
               LEFT JOIN PROJECT p ON p.Project_ID = pa.Project_ID
               LEFT JOIN ASSIGNMENT asg ON asg.Project_Asset_ID = pa.Project_Asset_ID AND asg.Return_Date IS NULL
               LEFT JOIN EMPLOYEE e ON e.Employee_ID = asg.Employee_ID
               WHERE a.Asset_Tag = %s""", (tag,))
    if not a:
        raise ApiError("No asset has that tag.", 404)
    aid = a["Asset_ID"]
    timeline = q("""
        SELECT 1 AS Ord, 'Received' AS Event, ir.Receipt_Date AS Event_Date, CONCAT(ir.Source_Type, ' from ', prov.Party_Name) AS Details
          FROM ASSET a JOIN RECEIPT_LINE rl ON rl.Receipt_Line_ID = a.Receipt_Line_ID
          JOIN ITEM_RECEIPT ir ON ir.Receipt_ID = rl.Receipt_ID JOIN PARTY prov ON prov.Party_ID = ir.Provider_Party_ID
          WHERE a.Asset_ID = %s
        UNION ALL
        SELECT 2, 'Allocated to project', pa.Assignment_Date, p.Project_Name
          FROM PROJECT_ASSET pa JOIN PROJECT p ON p.Project_ID = pa.Project_ID WHERE pa.Asset_ID = %s
        UNION ALL
        SELECT 3, 'Issued', asg.Issue_Date, CONCAT(e.Employee_Name, ', due ', asg.Due_Date)
          FROM ASSIGNMENT asg JOIN PROJECT_ASSET pa ON pa.Project_Asset_ID = asg.Project_Asset_ID
          JOIN EMPLOYEE e ON e.Employee_ID = asg.Employee_ID WHERE pa.Asset_ID = %s
        UNION ALL
        SELECT 4, CONCAT('Returned (', asg.Return_Condition, ')'), asg.Return_Date,
               CONCAT(e.Employee_Name, IFNULL(CONCAT(' - ', asg.Return_Notes), ''))
          FROM ASSIGNMENT asg JOIN PROJECT_ASSET pa ON pa.Project_Asset_ID = asg.Project_Asset_ID
          JOIN EMPLOYEE e ON e.Employee_ID = asg.Employee_ID WHERE pa.Asset_ID = %s AND asg.Return_Date IS NOT NULL
        UNION ALL
        SELECT 5, 'Moved', t.Transfer_Date, CONCAT(lf.Building, ' - ', lf.Room_Name, ' to ', lt.Building, ' - ', lt.Room_Name)
          FROM TRANSFER t JOIN LOCATION lf ON lf.Location_ID = t.From_Location_ID JOIN LOCATION lt ON lt.Location_ID = t.To_Location_ID
          WHERE t.Asset_ID = %s
        UNION ALL
        SELECT 6, CONCAT('Repair (', m.Status, ')'), m.Repair_Date, CONCAT(IFNULL(m.Notes, ''), ' - Rs ', m.Cost)
          FROM MAINTENANCE m WHERE m.Asset_ID = %s
        UNION ALL
        SELECT 7, CONCAT('Incident: ', i.Incident_Type), i.Incident_Date, i.Description
          FROM INCIDENT i WHERE i.Asset_ID = %s
        UNION ALL
        SELECT 8, 'Removed from project', pa.Removal_Date, p.Project_Name
          FROM PROJECT_ASSET pa JOIN PROJECT p ON p.Project_ID = pa.Project_ID
          WHERE pa.Asset_ID = %s AND pa.Removal_Date IS NOT NULL
        UNION ALL
        SELECT 9, 'Sold', s.Sale_Date, CONCAT(b.Party_Name, ' for Rs ', sal.Sale_Price)
          FROM SALE_ASSET_LINE sal JOIN SALE s ON s.Sale_ID = sal.Sale_ID JOIN PARTY b ON b.Party_ID = s.Buyer_Party_ID
          WHERE sal.Asset_ID = %s
        UNION ALL
        SELECT 9, d.Disposition_Type, d.Disposition_Date, IFNULL(rp.Party_Name, 'Kept by QuickGen')
          FROM ASSET_DISPOSITION d JOIN PROJECT_ASSET pa ON pa.Project_Asset_ID = d.Project_Asset_ID
          LEFT JOIN PARTY rp ON rp.Party_ID = d.Recipient_Party_ID WHERE pa.Asset_ID = %s
        ORDER BY Event_Date, Ord""", (aid,) * 10)
    return {"asset": a, "timeline": timeline}


@app.post("/api/assets/<tag>/issue")
@api("operate")
def asset_issue(tag):
    d = request.get_json(force=True)
    need(d, "employee_id", "due_date")
    ex("CALL sp_issue_asset(%s, %s, %s, %s, %s)",
       (tag, to_int(d["employee_id"], "Employee"), session["user"]["id"], val(d, "issue_date", today()), d["due_date"]))
    return {"message": f"{tag} issued."}


@app.post("/api/assets/<tag>/return")
@api("operate")
def asset_return(tag):
    d = request.get_json(force=True)
    need(d, "condition")
    ex("CALL sp_return_asset(%s, %s, %s, %s)", (tag, val(d, "return_date", today()), d["condition"], val(d, "notes")))
    after = one("SELECT Status FROM ASSET WHERE Asset_Tag = %s", (tag,))
    return {"message": f"{tag} returned. Status is now {after['Status']}."}


@app.post("/api/assets/<tag>/transfer")
@api("operate")
def asset_transfer(tag):
    d = request.get_json(force=True)
    need(d, "to_location_id")
    ex("CALL sp_transfer_asset(%s, %s, %s, %s)",
       (tag, to_int(d["to_location_id"], "Location"), session["user"]["id"], val(d, "date", today())))
    return {"message": f"{tag} moved."}


@app.post("/api/assets/<tag>/incident")
@api("operate")
def asset_incident(tag):
    d = request.get_json(force=True)
    need(d, "type", "description")
    a = asset_row(tag)
    when = val(d, "date", today())
    iid = ex("""INSERT INTO INCIDENT (Asset_ID, Reported_By_User_ID, Last_Holder_Employee_ID, Incident_Type, Incident_Date, Description)
                VALUES (%s, %s, %s, %s, %s, %s)""",
             (a["Asset_ID"], session["user"]["id"], val(d, "last_holder_id"), d["type"], when, d["description"]))
    msg = "Incident recorded."
    if d["type"] in ("Lost", "Stolen") and d.get("retire"):
        # Same steps as the sample data: close the issue, close the project allocation, retire the asset.
        ex("""UPDATE ASSIGNMENT asg JOIN PROJECT_ASSET pa ON pa.Project_Asset_ID = asg.Project_Asset_ID
              SET asg.Return_Date = %s, asg.Return_Condition = %s, asg.Return_Notes = %s
              WHERE pa.Asset_ID = %s AND asg.Return_Date IS NULL""",
           (when, d["type"], f"Closed after incident {iid}", a["Asset_ID"]))
        ex("UPDATE PROJECT_ASSET SET Removal_Date = %s WHERE Asset_ID = %s AND Removal_Date IS NULL", (when, a["Asset_ID"]))
        ex("UPDATE ASSET SET Status = 'Retired' WHERE Asset_ID = %s", (a["Asset_ID"],))
        msg = f"Incident recorded. {tag} is now Retired."
    return {"message": msg, "incident_id": iid}


@app.post("/api/assets/<tag>/maintenance")
@api("operate")
def asset_maintenance(tag):
    d = request.get_json(force=True)
    need(d, "cost", "status")
    a = asset_row(tag)
    ex("""INSERT INTO MAINTENANCE (Asset_ID, Recorded_By_User_ID, Repair_Date, Cost, Notes, Status)
          VALUES (%s, %s, %s, %s, %s, %s)""",
       (a["Asset_ID"], session["user"]["id"], val(d, "date", today()), d["cost"], val(d, "notes"), d["status"]))
    return {"message": "Repair recorded."}


@app.post("/api/assets/<tag>/allocate")
@api("allocate")
def asset_allocate(tag):
    d = request.get_json(force=True)
    need(d, "project_id")
    a = asset_row(tag)
    ex("INSERT INTO PROJECT_ASSET (Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES (%s, %s, %s, %s)",
       (to_int(d["project_id"], "Project"), a["Asset_ID"], val(d, "date", today()), val(d, "purpose")))
    return {"message": f"{tag} allocated to the project."}


@app.post("/api/assets/<tag>/remove")
@api("allocate")
def asset_remove(tag):
    d = request.get_json(force=True) or {}
    a = asset_row(tag)
    pa = one("SELECT Project_Asset_ID FROM PROJECT_ASSET WHERE Asset_ID = %s AND Removal_Date IS NULL", (a["Asset_ID"],))
    if not pa:
        raise ApiError("This asset is not on a project.")
    if a["Status"] == "Checked Out":
        raise ApiError("Take the asset back from the employee before removing it from the project.")
    ex("UPDATE PROJECT_ASSET SET Removal_Date = %s WHERE Project_Asset_ID = %s", (val(d, "date", today()), pa["Project_Asset_ID"]))
    return {"message": f"{tag} removed from the project."}


@app.post("/api/assets/<tag>/update")
@api("master")
def asset_update(tag):
    d = request.get_json(force=True)
    a = asset_row(tag)
    ex("UPDATE ASSET SET Serial_No = %s, Warranty_Date = %s WHERE Asset_ID = %s",
       (val(d, "serial_no"), val(d, "warranty_date"), a["Asset_ID"]))
    return {"message": "Asset details saved."}


# ----------------------------------------------------------------------
# Issue / return board, incidents, maintenance
# ----------------------------------------------------------------------
@app.get("/api/assignments")
@api("operate")
def assignments():
    state = request.args.get("state", "open")
    cond = "asg.Return_Date IS NULL" if state == "open" else "asg.Return_Date IS NOT NULL"
    return q(f"""SELECT asg.Assignment_ID, a.Asset_Tag, it.Item_Name, e.Employee_Name, e.Department, p.Project_Name,
                        asg.Issue_Date, asg.Due_Date, asg.Return_Date, asg.Return_Condition, asg.Return_Notes,
                        iu.Username AS Issued_By,
                        CASE WHEN asg.Return_Date IS NULL THEN DATEDIFF(CURDATE(), asg.Due_Date) END AS Days_Overdue
                 FROM ASSIGNMENT asg
                 JOIN PROJECT_ASSET pa ON pa.Project_Asset_ID = asg.Project_Asset_ID
                 JOIN ASSET a ON a.Asset_ID = pa.Asset_ID
                 JOIN RECEIPT_LINE rl ON rl.Receipt_Line_ID = a.Receipt_Line_ID
                 JOIN ITEM_TYPE it ON it.Item_Type_ID = rl.Item_Type_ID
                 JOIN EMPLOYEE e ON e.Employee_ID = asg.Employee_ID
                 JOIN PROJECT p ON p.Project_ID = pa.Project_ID
                 JOIN USER_ACCOUNT iu ON iu.User_ID = asg.Issued_By_User_ID
                 WHERE {cond} ORDER BY {'asg.Due_Date' if state == 'open' else 'asg.Return_Date DESC'}, asg.Assignment_ID DESC LIMIT 300""")


@app.get("/api/incidents")
@api("operate")
def incidents():
    return q("""SELECT i.Incident_ID, a.Asset_Tag, it.Item_Name, i.Incident_Type, i.Incident_Date, i.Description,
                       e.Employee_Name AS Last_Holder, ru.Username AS Reported_By
                FROM INCIDENT i JOIN ASSET a ON a.Asset_ID = i.Asset_ID
                JOIN RECEIPT_LINE rl ON rl.Receipt_Line_ID = a.Receipt_Line_ID
                JOIN ITEM_TYPE it ON it.Item_Type_ID = rl.Item_Type_ID
                LEFT JOIN EMPLOYEE e ON e.Employee_ID = i.Last_Holder_Employee_ID
                JOIN USER_ACCOUNT ru ON ru.User_ID = i.Reported_By_User_ID
                ORDER BY i.Incident_Date DESC, i.Incident_ID DESC LIMIT 300""")


@app.get("/api/maintenance")
@api("operate")
def maintenance_list():
    return q("""SELECT m.Maintenance_ID, a.Asset_Tag, it.Item_Name, m.Repair_Date, m.Cost, m.Notes, m.Status, a.Status AS Asset_Status
                FROM MAINTENANCE m JOIN ASSET a ON a.Asset_ID = m.Asset_ID
                JOIN RECEIPT_LINE rl ON rl.Receipt_Line_ID = a.Receipt_Line_ID
                JOIN ITEM_TYPE it ON it.Item_Type_ID = rl.Item_Type_ID
                ORDER BY (m.Status = 'Open') DESC, m.Repair_Date DESC, m.Maintenance_ID DESC LIMIT 300""")


@app.post("/api/maintenance/<int:mid>/complete")
@api("operate")
def maintenance_complete(mid):
    ex("UPDATE MAINTENANCE SET Status = 'Completed' WHERE Maintenance_ID = %s AND Status <> 'Completed'", (mid,))
    return {"message": "Repair marked as completed."}


@app.get("/api/transfers")
@api("operate")
def transfers():
    return q("""SELECT t.Transfer_ID, a.Asset_Tag, it.Item_Name, CONCAT(lf.Building, ' - ', lf.Room_Name) AS From_Location,
                       CONCAT(lt.Building, ' - ', lt.Room_Name) AS To_Location, t.Transfer_Date, u.Username AS Moved_By
                FROM TRANSFER t JOIN ASSET a ON a.Asset_ID = t.Asset_ID
                JOIN RECEIPT_LINE rl ON rl.Receipt_Line_ID = a.Receipt_Line_ID
                JOIN ITEM_TYPE it ON it.Item_Type_ID = rl.Item_Type_ID
                JOIN LOCATION lf ON lf.Location_ID = t.From_Location_ID JOIN LOCATION lt ON lt.Location_ID = t.To_Location_ID
                JOIN USER_ACCOUNT u ON u.User_ID = t.Transferred_By_User_ID
                ORDER BY t.Transfer_Date DESC, t.Transfer_ID DESC LIMIT 300""")


# ----------------------------------------------------------------------
# Receiving
# ----------------------------------------------------------------------
@app.get("/api/next-tags")
@api("receive")
def next_tags():
    item_type_id = to_int(request.args.get("item_type_id"), "Item type")
    n = to_pos_int(request.args.get("n", 1), "Count")
    offset = int(request.args.get("offset", 0) or 0)
    cat = one("SELECT c.Category_ID, c.Category_Name FROM ITEM_TYPE it JOIN CATEGORY c ON c.Category_ID = it.Category_ID WHERE it.Item_Type_ID = %s", (item_type_id,))
    if not cat:
        raise ApiError("Unknown item type.", 404)
    rows = q("""SELECT a.Asset_Tag FROM ASSET a JOIN RECEIPT_LINE rl ON rl.Receipt_Line_ID = a.Receipt_Line_ID
                JOIN ITEM_TYPE it ON it.Item_Type_ID = rl.Item_Type_ID WHERE it.Category_ID = %s""", (cat["Category_ID"],))
    prefixes, top = Counter(), 0
    width = 3
    for r in rows:
        m = re.match(r"^(.*?)(\d+)$", r["Asset_Tag"])
        if m:
            prefixes[m.group(1)] += 1
            top = max(top, int(m.group(2)))
            width = max(width, len(m.group(2)))
    if prefixes:
        prefix = prefixes.most_common(1)[0][0]
    else:
        letters = re.sub(r"[^A-Za-z]", "", cat["Category_Name"]).upper()[:2] or "XX"
        prefix = f"QG-{letters}-"
    existing = {r["Asset_Tag"] for r in q("SELECT Asset_Tag FROM ASSET WHERE Asset_Tag LIKE %s", (prefix + "%",))}
    tags, num = [], top + 1 + offset
    while len(tags) < n:
        tag = f"{prefix}{str(num).zfill(width)}"
        if tag not in existing:
            tags.append(tag)
        num += 1
    return {"tags": tags}


@app.get("/api/receipts")
@api("receive")
def receipts():
    return q("""SELECT ir.Receipt_ID, ir.Receipt_Date, ir.Source_Type, prov.Party_Name AS Provider, ir.Remarks,
                       COUNT(rl.Receipt_Line_ID) AS Line_Count, COALESCE(SUM(rl.Quantity_Received), 0) AS Units,
                       COALESCE(SUM(rl.Quantity_Received * rl.Unit_Acquisition_Cost), 0) AS Total_Cost
                FROM ITEM_RECEIPT ir JOIN PARTY prov ON prov.Party_ID = ir.Provider_Party_ID
                LEFT JOIN RECEIPT_LINE rl ON rl.Receipt_ID = ir.Receipt_ID
                GROUP BY ir.Receipt_ID, ir.Receipt_Date, ir.Source_Type, prov.Party_Name, ir.Remarks
                ORDER BY ir.Receipt_Date DESC, ir.Receipt_ID DESC LIMIT 300""")


@app.get("/api/receipts/<int:rid>")
@api("receive")
def receipt_detail(rid):
    head = one("""SELECT ir.Receipt_ID, ir.Receipt_Date, ir.Source_Type, prov.Party_Name AS Provider, ir.Remarks
                  FROM ITEM_RECEIPT ir JOIN PARTY prov ON prov.Party_ID = ir.Provider_Party_ID WHERE ir.Receipt_ID = %s""", (rid,))
    if not head:
        raise ApiError("Receipt not found.", 404)
    lines = q("""SELECT rl.Receipt_Line_ID, rl.Item_Type_ID, it.Item_Name, it.Tracking_Method, rl.Quantity_Received, rl.Unit_Acquisition_Cost,
                        rl.Resale_Allowed, rl.Expected_Return_Date, own.Party_Name AS Owner, p.Project_Name AS Intended_Project,
                        (SELECT COUNT(*) FROM ASSET a WHERE a.Receipt_Line_ID = rl.Receipt_Line_ID) AS Assets_Registered
                 FROM RECEIPT_LINE rl JOIN ITEM_TYPE it ON it.Item_Type_ID = rl.Item_Type_ID
                 LEFT JOIN PARTY own ON own.Party_ID = rl.Owner_Party_ID
                 LEFT JOIN PROJECT p ON p.Project_ID = rl.Intended_Project_ID
                 WHERE rl.Receipt_ID = %s ORDER BY rl.Receipt_Line_ID""", (rid,))
    for ln in lines:
        ln["assets"] = q("SELECT Asset_Tag, Serial_No, Status FROM ASSET WHERE Receipt_Line_ID = %s ORDER BY Asset_Tag", (ln["Receipt_Line_ID"],))
    return {"receipt": head, "lines": lines}


def insert_assets(line_id, location_default, assets):
    for a in assets:
        need(a, "tag")
        ex("""INSERT INTO ASSET (Asset_Tag, Serial_No, Receipt_Line_ID, Location_ID, Warranty_Date, Asset_Condition)
              VALUES (%s, %s, %s, %s, %s, %s)""",
           (a["tag"].strip(), val(a, "serial"), line_id, val(a, "location_id", location_default),
            val(a, "warranty_date"), val(a, "condition", "New")))


@app.post("/api/receipts")
@api("receive")
def receipt_create():
    d = request.get_json(force=True)
    need(d, "provider_id", "source_type", "date")
    lines = d.get("lines") or []
    if not lines:
        raise ApiError("Add at least one item line.")
    rid = ex("INSERT INTO ITEM_RECEIPT (Provider_Party_ID, Source_Type, Receipt_Date, Remarks) VALUES (%s, %s, %s, %s)",
             (to_int(d["provider_id"], "Provider"), d["source_type"], d["date"], val(d, "remarks")))
    made = 0
    for ln in lines:
        need(ln, "item_type_id", "qty")
        qty = to_pos_int(ln["qty"])
        it = one("SELECT Tracking_Method FROM ITEM_TYPE WHERE Item_Type_ID = %s", (ln["item_type_id"],))
        if not it:
            raise ApiError("Unknown item type.")
        lid = ex("""INSERT INTO RECEIPT_LINE (Receipt_ID, Item_Type_ID, Intended_Project_ID, Quantity_Received,
                                              Unit_Acquisition_Cost, Owner_Party_ID, Expected_Return_Date, Resale_Allowed)
                    VALUES (%s, %s, %s, %s, %s, %s, %s, %s)""",
                 (rid, ln["item_type_id"], val(ln, "intended_project_id"), qty, val(ln, "unit_cost", 0),
                  val(ln, "owner_party_id"), val(ln, "expected_return"), 1 if ln.get("resale") else 0))
        if it["Tracking_Method"] == "Individual":
            insert_assets(lid, val(d, "location_id"), ln.get("assets") or [])
            made += len(ln.get("assets") or [])
    return {"message": f"Receipt {rid} saved with {len(lines)} line(s) and {made} asset(s).", "receipt_id": rid}


@app.post("/api/receipt-lines/<int:lid>/assets")
@api("receive")
def line_assets(lid):
    d = request.get_json(force=True)
    insert_assets(lid, val(d, "location_id"), d.get("assets") or [])
    return {"message": "Assets registered."}


# ----------------------------------------------------------------------
# Bulk stock
# ----------------------------------------------------------------------
@app.get("/api/stock")
@api()
def stock():
    return q("""SELECT rl.Receipt_Line_ID, it.Item_Name, c.Category_Name, ir.Source_Type, ir.Receipt_Date, rl.Quantity_Received,
                       fn_available_qty(rl.Receipt_Line_ID) AS Quantity_Available, rl.Resale_Allowed,
                       own.Party_Name AS Owner, rl.Expected_Return_Date
                FROM RECEIPT_LINE rl JOIN ITEM_TYPE it ON it.Item_Type_ID = rl.Item_Type_ID
                JOIN CATEGORY c ON c.Category_ID = it.Category_ID JOIN ITEM_RECEIPT ir ON ir.Receipt_ID = rl.Receipt_ID
                LEFT JOIN PARTY own ON own.Party_ID = rl.Owner_Party_ID
                WHERE it.Tracking_Method = 'Bulk' ORDER BY it.Item_Name, rl.Receipt_Line_ID""")


@app.get("/api/stock/<int:lid>/movements")
@api("stock_edit")
def stock_movements(lid):
    return q("""SELECT sm.Movement_ID, sm.Movement_Date, sm.Movement_Type, sm.Quantity, p.Project_Name, sm.Notes
                FROM STOCK_MOVEMENT sm LEFT JOIN PROJECT_STOCK ps ON ps.Project_Stock_ID = sm.Project_Stock_ID
                LEFT JOIN PROJECT p ON p.Project_ID = ps.Project_ID
                WHERE sm.Receipt_Line_ID = %s ORDER BY sm.Movement_Date DESC, sm.Movement_ID DESC""", (lid,))


@app.post("/api/stock/<int:lid>/adjust")
@api("stock_edit")
def stock_adjust(lid):
    d = request.get_json(force=True)
    need(d, "type", "qty")
    if d["type"] not in ("Adjustment In", "Adjustment Out", "Returned to Owner"):
        raise ApiError("Unknown movement type.")
    ex("""INSERT INTO STOCK_MOVEMENT (Receipt_Line_ID, Movement_Type, Quantity, Movement_Date, Notes)
          VALUES (%s, %s, %s, %s, %s)""", (lid, d["type"], to_pos_int(d["qty"]), val(d, "date", today()), val(d, "notes")))
    return {"message": "Stock updated."}


# ----------------------------------------------------------------------
# Projects
# ----------------------------------------------------------------------
@app.get("/api/projects")
@api()
def projects():
    return q("""SELECT p.Project_ID, p.Project_Name, cl.Party_Name AS Client, p.Start_Date, p.Expected_End_Date, p.Actual_End_Date, p.Status,
                       (SELECT COUNT(*) FROM PROJECT_ASSET pa WHERE pa.Project_ID = p.Project_ID AND pa.Removal_Date IS NULL) AS Assets_Now,
                       (SELECT COUNT(*) FROM PROJECT_STOCK ps WHERE ps.Project_ID = p.Project_ID) AS Stock_Lines
                FROM PROJECT p JOIN PARTY cl ON cl.Party_ID = p.Client_ID ORDER BY p.Start_Date DESC, p.Project_ID DESC""")


@app.get("/api/projects/<int:pid>")
@api()
def project_detail(pid):
    p = one("""SELECT p.*, cl.Party_Name AS Client FROM PROJECT p JOIN PARTY cl ON cl.Party_ID = p.Client_ID WHERE p.Project_ID = %s""", (pid,))
    if not p:
        raise ApiError("Project not found.", 404)
    assets = q("""SELECT pa.Project_Asset_ID, a.Asset_Tag, it.Item_Name, a.Status, pa.Assignment_Date, pa.Removal_Date, pa.Usage_Purpose,
                         e.Employee_Name AS Holder
                  FROM PROJECT_ASSET pa JOIN ASSET a ON a.Asset_ID = pa.Asset_ID
                  JOIN RECEIPT_LINE rl ON rl.Receipt_Line_ID = a.Receipt_Line_ID
                  JOIN ITEM_TYPE it ON it.Item_Type_ID = rl.Item_Type_ID
                  LEFT JOIN ASSIGNMENT asg ON asg.Project_Asset_ID = pa.Project_Asset_ID AND asg.Return_Date IS NULL
                  LEFT JOIN EMPLOYEE e ON e.Employee_ID = asg.Employee_ID
                  WHERE pa.Project_ID = %s ORDER BY (pa.Removal_Date IS NOT NULL), pa.Assignment_Date DESC, a.Asset_Tag""", (pid,))
    stock_rows = q("""SELECT ps.Project_Stock_ID, ps.Receipt_Line_ID, it.Item_Name, ps.Allocation_Date, ps.Purpose,
                             COALESCE(SUM(CASE sm.Movement_Type WHEN 'Allocated' THEN sm.Quantity WHEN 'Released' THEN -sm.Quantity ELSE 0 END), 0) AS Quantity_Held
                      FROM PROJECT_STOCK ps JOIN RECEIPT_LINE rl ON rl.Receipt_Line_ID = ps.Receipt_Line_ID
                      JOIN ITEM_TYPE it ON it.Item_Type_ID = rl.Item_Type_ID
                      LEFT JOIN STOCK_MOVEMENT sm ON sm.Project_Stock_ID = ps.Project_Stock_ID
                      WHERE ps.Project_ID = %s GROUP BY ps.Project_Stock_ID, ps.Receipt_Line_ID, it.Item_Name, ps.Allocation_Date, ps.Purpose
                      ORDER BY ps.Allocation_Date DESC""", (pid,))
    return {"project": p, "assets": assets, "stock": stock_rows}


@app.post("/api/projects")
@api("project_edit")
def project_create():
    d = request.get_json(force=True)
    need(d, "name", "client_id", "start", "expected_end")
    pid = ex("INSERT INTO PROJECT (Project_Name, Client_ID, Start_Date, Expected_End_Date, Status) VALUES (%s, %s, %s, %s, %s)",
             (d["name"].strip(), to_int(d["client_id"], "Client"), d["start"], d["expected_end"], val(d, "status", "Planned")))
    return {"message": "Project created.", "project_id": pid}


@app.post("/api/projects/<int:pid>/update")
@api("project_edit")
def project_update(pid):
    d = request.get_json(force=True)
    need(d, "status")
    ex("UPDATE PROJECT SET Status = %s, Expected_End_Date = COALESCE(%s, Expected_End_Date), Actual_End_Date = %s WHERE Project_ID = %s",
       (d["status"], val(d, "expected_end"), val(d, "actual_end"), pid))
    return {"message": "Project saved."}


@app.post("/api/projects/<int:pid>/allocate-stock")
@api("allocate")
def project_allocate_stock(pid):
    d = request.get_json(force=True)
    need(d, "receipt_line_id", "qty")
    when = val(d, "date", today())
    psid = ex("INSERT INTO PROJECT_STOCK (Project_ID, Receipt_Line_ID, Allocation_Date, Purpose) VALUES (%s, %s, %s, %s)",
              (pid, to_int(d["receipt_line_id"], "Stock line"), when, val(d, "purpose")))
    ex("""INSERT INTO STOCK_MOVEMENT (Receipt_Line_ID, Project_Stock_ID, Movement_Type, Quantity, Movement_Date)
          VALUES (%s, %s, 'Allocated', %s, %s)""", (d["receipt_line_id"], psid, to_pos_int(d["qty"]), when))
    return {"message": "Stock allocated to the project."}


@app.post("/api/project-stock/<int:psid>/release")
@api("allocate")
def project_release_stock(psid):
    d = request.get_json(force=True)
    need(d, "qty")
    ps = one("SELECT Receipt_Line_ID FROM PROJECT_STOCK WHERE Project_Stock_ID = %s", (psid,))
    if not ps:
        raise ApiError("Allocation not found.", 404)
    ex("""INSERT INTO STOCK_MOVEMENT (Receipt_Line_ID, Project_Stock_ID, Movement_Type, Quantity, Movement_Date, Notes)
          VALUES (%s, %s, 'Released', %s, %s, %s)""",
       (ps["Receipt_Line_ID"], psid, to_pos_int(d["qty"]), val(d, "date", today()), val(d, "notes")))
    return {"message": "Stock released back to the store."}


# ----------------------------------------------------------------------
# Sales and dispositions
# ----------------------------------------------------------------------
@app.get("/api/sales")
@api("sell")
def sales():
    return q("""SELECT s.Sale_ID, s.Sale_Date, b.Party_Name AS Buyer, p.Project_Name, s.Remarks,
                       COALESCE(SUM(v.Revenue), 0) AS Revenue, COALESCE(SUM(v.Cost), 0) AS Cost, COALESCE(SUM(v.Profit), 0) AS Profit,
                       COUNT(v.Item) AS Line_Count
                FROM SALE s JOIN PARTY b ON b.Party_ID = s.Buyer_Party_ID LEFT JOIN PROJECT p ON p.Project_ID = s.Project_ID
                LEFT JOIN v_sales_profit v ON v.Sale_ID = s.Sale_ID
                GROUP BY s.Sale_ID, s.Sale_Date, b.Party_Name, p.Project_Name, s.Remarks
                ORDER BY s.Sale_Date DESC, s.Sale_ID DESC""")


@app.get("/api/sales/<int:sid>")
@api("sell")
def sale_detail(sid):
    return q("SELECT Line_Type, Item, Quantity, Revenue, Cost, Profit FROM v_sales_profit WHERE Sale_ID = %s", (sid,))


@app.post("/api/sales")
@api("sell")
def sale_create():
    d = request.get_json(force=True)
    need(d, "buyer_id", "date")
    al, sl = d.get("asset_lines") or [], d.get("stock_lines") or []
    if not al and not sl:
        raise ApiError("Add at least one item to sell.")
    sid = ex("INSERT INTO SALE (Buyer_Party_ID, Project_ID, Sale_Date, Remarks) VALUES (%s, %s, %s, %s)",
             (to_int(d["buyer_id"], "Buyer"), val(d, "project_id"), d["date"], val(d, "remarks")))
    for ln in al:
        need(ln, "asset_tag", "price")
        a = asset_row(ln["asset_tag"])
        ex("INSERT INTO SALE_ASSET_LINE (Sale_ID, Asset_ID, Sale_Price) VALUES (%s, %s, %s)", (sid, a["Asset_ID"], ln["price"]))
    for ln in sl:
        need(ln, "receipt_line_id", "qty", "unit_price")
        ex("INSERT INTO SALE_STOCK_LINE (Sale_ID, Receipt_Line_ID, Quantity_Sold, Unit_Sale_Price) VALUES (%s, %s, %s, %s)",
           (sid, ln["receipt_line_id"], to_pos_int(ln["qty"]), ln["unit_price"]))
    return {"message": f"Sale {sid} recorded.", "sale_id": sid}


@app.get("/api/dispositions")
@api("dispose")
def dispositions():
    return q("""SELECT d.Disposition_ID, a.Asset_Tag, it.Item_Name, d.Disposition_Type, d.Disposition_Date,
                       rp.Party_Name AS Recipient, d.Remarks, p.Project_Name
                FROM ASSET_DISPOSITION d JOIN PROJECT_ASSET pa ON pa.Project_Asset_ID = d.Project_Asset_ID
                JOIN ASSET a ON a.Asset_ID = pa.Asset_ID JOIN PROJECT p ON p.Project_ID = pa.Project_ID
                JOIN RECEIPT_LINE rl ON rl.Receipt_Line_ID = a.Receipt_Line_ID
                JOIN ITEM_TYPE it ON it.Item_Type_ID = rl.Item_Type_ID
                LEFT JOIN PARTY rp ON rp.Party_ID = d.Recipient_Party_ID
                ORDER BY d.Disposition_Date DESC, d.Disposition_ID DESC""")


@app.get("/api/disposable")
@api("dispose")
def disposable():
    """Assets on an open project that have no disposition yet."""
    return q("""SELECT pa.Project_Asset_ID, a.Asset_Tag, it.Item_Name, a.Status, p.Project_Name, ir.Source_Type, own.Party_Name AS Owner, own.Party_ID AS Owner_ID
                FROM PROJECT_ASSET pa JOIN ASSET a ON a.Asset_ID = pa.Asset_ID JOIN PROJECT p ON p.Project_ID = pa.Project_ID
                JOIN RECEIPT_LINE rl ON rl.Receipt_Line_ID = a.Receipt_Line_ID JOIN ITEM_RECEIPT ir ON ir.Receipt_ID = rl.Receipt_ID
                JOIN ITEM_TYPE it ON it.Item_Type_ID = rl.Item_Type_ID LEFT JOIN PARTY own ON own.Party_ID = rl.Owner_Party_ID
                WHERE pa.Removal_Date IS NULL AND a.Status IN ('Assigned', 'Available', 'Under Maintenance')
                  AND NOT EXISTS (SELECT 1 FROM ASSET_DISPOSITION d WHERE d.Project_Asset_ID = pa.Project_Asset_ID)
                ORDER BY a.Asset_Tag""")


@app.post("/api/dispositions")
@api("dispose")
def disposition_create():
    d = request.get_json(force=True)
    need(d, "project_asset_id", "type", "date")
    ex("""INSERT INTO ASSET_DISPOSITION (Project_Asset_ID, Recipient_Party_ID, Disposition_Type, Disposition_Date, Remarks)
          VALUES (%s, %s, %s, %s, %s)""",
       (to_int(d["project_asset_id"], "Asset"), val(d, "recipient_id"), d["type"], d["date"], val(d, "remarks")))
    return {"message": "Disposition recorded."}


# ----------------------------------------------------------------------
# Master data
# ----------------------------------------------------------------------
MASTER = {
    "categories": dict(table="CATEGORY", pk="Category_ID", cols=["Category_Name", "Description"],
                       sql="""SELECT c.Category_ID, c.Category_Name, c.Description,
                                     (SELECT COUNT(*) FROM ITEM_TYPE i WHERE i.Category_ID = c.Category_ID) AS Item_Types
                              FROM CATEGORY c ORDER BY c.Category_Name"""),
    "item-types": dict(table="ITEM_TYPE", pk="Item_Type_ID", cols=["Item_Name", "Manufacturer", "Category_ID", "Tracking_Method"],
                       sql="""SELECT it.Item_Type_ID, it.Item_Name, it.Manufacturer, it.Category_ID, c.Category_Name, it.Tracking_Method
                              FROM ITEM_TYPE it JOIN CATEGORY c ON c.Category_ID = it.Category_ID ORDER BY it.Item_Name"""),
    "locations": dict(table="LOCATION", pk="Location_ID", cols=["Building", "Room_Name"],
                      sql="""SELECT l.Location_ID, l.Building, l.Room_Name,
                                    (SELECT COUNT(*) FROM ASSET a WHERE a.Location_ID = l.Location_ID) AS Assets_Here
                             FROM LOCATION l ORDER BY l.Building, l.Room_Name"""),
    "parties": dict(table="PARTY", pk="Party_ID", cols=["Party_Name", "Contact_Person", "Contact", "Address"],
                    sql="""SELECT p.Party_ID, p.Party_Name, p.Contact_Person, p.Contact, p.Address,
                                  GROUP_CONCAT(r.Role_Type ORDER BY r.Role_Type SEPARATOR ',') AS Roles
                           FROM PARTY p LEFT JOIN PARTY_ROLE r ON r.Party_ID = p.Party_ID
                           GROUP BY p.Party_ID, p.Party_Name, p.Contact_Person, p.Contact, p.Address ORDER BY p.Party_Name"""),
    "employees": dict(table="EMPLOYEE", pk="Employee_ID", cols=["Employee_Name", "Department", "Email"],
                      sql="""SELECT e.Employee_ID, e.Employee_Name, e.Department, e.Email, (u.User_ID IS NOT NULL) AS Has_Login
                             FROM EMPLOYEE e LEFT JOIN USER_ACCOUNT u ON u.Employee_ID = e.Employee_ID ORDER BY e.Employee_Name"""),
}
PARTY_ROLES = ("Client", "Supplier", "Lending Company")


def master_spec(entity):
    spec = MASTER.get(entity)
    if not spec:
        raise ApiError("Unknown list.", 404)
    return spec


def sync_roles(party_id, roles):
    wanted = [r for r in (roles or []) if r in PARTY_ROLES]
    have = {r["Role_Type"] for r in q("SELECT Role_Type FROM PARTY_ROLE WHERE Party_ID = %s", (party_id,))}
    for r in wanted:
        if r not in have:
            ex("INSERT INTO PARTY_ROLE (Party_ID, Role_Type) VALUES (%s, %s)", (party_id, r))
    for r in have - set(wanted):
        ex("DELETE FROM PARTY_ROLE WHERE Party_ID = %s AND Role_Type = %s", (party_id, r))


@app.get("/api/master/<entity>")
@api("master")
def master_list(entity):
    return q(master_spec(entity)["sql"])


@app.post("/api/master/<entity>")
@api("master")
def master_create(entity):
    s = master_spec(entity)
    d = request.get_json(force=True)
    cols = [c for c in s["cols"] if c in d]
    need(d, *[c for c in s["cols"] if c not in ("Description", "Contact_Person", "Address")])
    new_id = ex(f"INSERT INTO {s['table']} ({', '.join(cols)}) VALUES ({', '.join(['%s'] * len(cols))})",
                [val(d, c) for c in cols])
    if entity == "parties":
        sync_roles(new_id, d.get("roles"))
    return {"message": "Saved.", "id": new_id}


@app.post("/api/master/<entity>/<int:rid>")
@api("master")
def master_update(entity, rid):
    s = master_spec(entity)
    d = request.get_json(force=True)
    cols = [c for c in s["cols"] if c in d]
    if cols:
        ex(f"UPDATE {s['table']} SET {', '.join(c + ' = %s' for c in cols)} WHERE {s['pk']} = %s",
           [val(d, c) for c in cols] + [rid])
    if entity == "parties" and "roles" in d:
        sync_roles(rid, d["roles"])
    return {"message": "Saved."}


# ----------------------------------------------------------------------
# Reports
# ----------------------------------------------------------------------
def report_allowed(role, basic):
    return allowed(role, "reports") or (basic and allowed(role, "reports_basic"))


@app.get("/api/reports")
@api()
def reports_index():
    role = session["user"]["role"]
    return [dict(key=k, title=v[1], about=v[2], view=v[0]) for k, v in REPORTS.items() if report_allowed(role, v[4])]


@app.get("/api/reports/<key>")
@api()
def report_run(key):
    r = REPORTS.get(key)
    if not r:
        raise ApiError("Unknown report.", 404)
    if not report_allowed(session["user"]["role"], r[4]):
        raise ApiError(f"The {session['user']['role']} role cannot open this report.", 403)
    sql = f"SELECT * FROM {r[0]} {r[3]}"
    rows = q(sql)
    if request.args.get("format") == "csv":
        out = io.StringIO()
        if rows:
            w = csv.DictWriter(out, fieldnames=list(rows[0].keys()))
            w.writeheader()
            w.writerows(rows)
        return Response(out.getvalue(), mimetype="text/csv",
                        headers={"Content-Disposition": f"attachment; filename={key}.csv"})
    return {"title": r[1], "about": r[2], "sql": sql, "rows": rows}


# ----------------------------------------------------------------------
# Administrator: users, audit log, SQL console, rule tests
# ----------------------------------------------------------------------
@app.get("/api/users")
@api("users")
def users_list():
    return q("""SELECT u.User_ID, u.Username, u.Is_Active, u.Role_ID, r.Role_Name, u.Employee_ID, e.Employee_Name, e.Department
                FROM USER_ACCOUNT u JOIN ROLE r ON r.Role_ID = u.Role_ID JOIN EMPLOYEE e ON e.Employee_ID = u.Employee_ID
                ORDER BY u.User_ID""")


@app.post("/api/users")
@api("users")
def users_create():
    d = request.get_json(force=True)
    need(d, "employee_id", "role_id", "username", "password")
    if len(d["password"]) < 6:
        raise ApiError("The password needs at least 6 characters.")
    uid = ex("INSERT INTO USER_ACCOUNT (Role_ID, Employee_ID, Username, Password_Hash) VALUES (%s, %s, %s, SHA2(%s, 256))",
             (to_int(d["role_id"], "Role"), to_int(d["employee_id"], "Employee"), d["username"].strip(), d["password"]))
    return {"message": "User created.", "id": uid}


@app.post("/api/users/<int:uid>")
@api("users")
def users_update(uid):
    d = request.get_json(force=True)
    if uid == session["user"]["id"] and (d.get("is_active") is False or (d.get("role_id") and int(d["role_id"]) != one("SELECT Role_ID FROM USER_ACCOUNT WHERE User_ID = %s", (uid,))["Role_ID"])):
        raise ApiError("You cannot switch off or change the role of your own account.")
    if "role_id" in d:
        ex("UPDATE USER_ACCOUNT SET Role_ID = %s WHERE User_ID = %s", (to_int(d["role_id"], "Role"), uid))
    if "is_active" in d:
        ex("UPDATE USER_ACCOUNT SET Is_Active = %s WHERE User_ID = %s", (1 if d["is_active"] else 0, uid))
    if val(d, "password"):
        if len(d["password"]) < 6:
            raise ApiError("The password needs at least 6 characters.")
        ex("UPDATE USER_ACCOUNT SET Password_Hash = SHA2(%s, 256) WHERE User_ID = %s", (d["password"], uid))
    return {"message": "User saved."}


@app.get("/api/audit")
@api("audit")
def audit():
    where, args = [], []
    for param, col in (("table", "Table_Name"), ("action", "Action")):
        v = request.args.get(param, "").strip()
        if v:
            where.append(f"{col} = %s")
            args.append(v)
    w = ("WHERE " + " AND ".join(where)) if where else ""
    page = max(1, int(request.args.get("page", 1) or 1))
    size = 30
    total = one(f"SELECT COUNT(*) AS n FROM AUDIT_LOG {w}", args)["n"]
    rows = q(f"SELECT * FROM AUDIT_LOG {w} ORDER BY Log_ID DESC LIMIT %s OFFSET %s", args + [size, (page - 1) * size])
    tables = [r["Table_Name"] for r in q("SELECT DISTINCT Table_Name FROM AUDIT_LOG ORDER BY Table_Name")]
    return {"rows": rows, "total": total, "page": page, "size": size, "tables": tables}


READ_ONLY = re.compile(r"^\s*(select|show|describe|desc|explain|with)\b", re.I)
BLOCKED = re.compile(r"\b(into\s+(outfile|dumpfile)|load_file|sleep\s*\(|benchmark\s*\()", re.I)


@app.post("/api/sql")
@api("console")
def sql_console():
    text = (request.get_json(force=True).get("query") or "").strip().rstrip(";").strip()
    if not text:
        raise ApiError("Type a query first.")
    if ";" in text:
        raise ApiError("Run one statement at a time.")
    if not READ_ONLY.match(text) or BLOCKED.search(text):
        raise ApiError("The console only runs read-only queries (SELECT, SHOW, DESCRIBE, EXPLAIN).")
    conn = connect()  # separate connection so nothing here can touch the request's transaction
    try:
        cur = conn.cursor()
        cur.execute("START TRANSACTION READ ONLY")
        started = time.time()
        cur.execute(text)
        rows = list(cur.fetchmany(300)) if cur.description else []
        cols = [c[0] for c in cur.description] if cur.description else []
        conn.rollback()
        return {"columns": cols, "rows": rows, "ms": round((time.time() - started) * 1000), "capped": len(rows) == 300}
    finally:
        conn.close()


RULE_TESTS = [
    ("Move an asset to the room it is already in", "chk_tr_locations is violated",
     "INSERT INTO TRANSFER (Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES (4, 1, 1, 3, CURDATE())"),
    ("Issue a laptop that is already out", "The asset is not available to issue",
     "CALL sp_issue_asset('QG-LT-002', 5, 3, CURDATE(), CURDATE() + INTERVAL 7 DAY)"),
    ("Due date before the issue date", "chk_asg_due is violated",
     "INSERT INTO ASSIGNMENT (Project_Asset_ID, Employee_ID, Issued_By_User_ID, Issue_Date, Due_Date) VALUES (4, 5, 3, '2026-12-10', '2026-12-01')"),
    ("Sell a router that was only borrowed", "Resale is not allowed for this item",
     "INSERT INTO SALE_ASSET_LINE (Sale_ID, Asset_ID, Sale_Price) VALUES (1, 11, 5000)"),
    ("Sell more cables than are left", "Cannot sell more stock than is available",
     "INSERT INTO SALE_STOCK_LINE (Sale_ID, Receipt_Line_ID, Quantity_Sold, Unit_Sale_Price) VALUES (1, 7, 500, 400)"),
    ("Make a supplier the client of a project", "This party does not have the Client role",
     "INSERT INTO PROJECT (Project_Name, Client_ID, Start_Date, Expected_End_Date) VALUES ('Test Project', 1, '2027-01-01', '2027-02-01')"),
    ("Record a borrowed item with no owner", "Borrowed or client-provided items need an owner party",
     "INSERT INTO RECEIPT_LINE (Receipt_ID, Item_Type_ID, Quantity_Received, Unit_Acquisition_Cost) VALUES (3, 4, 1, 0)"),
    ("Give a second laptop the same tag", "Duplicate entry for uk_asset_tag",
     "UPDATE ASSET SET Asset_Tag = 'QG-LT-001' WHERE Asset_ID = 2"),
    ("Create an asset for bulk cables", "Bulk items are tracked as stock, not as assets",
     "INSERT INTO ASSET (Asset_Tag, Receipt_Line_ID, Location_ID) VALUES ('QG-CB-001', 7, 1)"),
    ("Put a retired asset on a project", "This asset cannot be allocated in its current status",
     "INSERT INTO PROJECT_ASSET (Project_ID, Asset_ID, Assignment_Date) VALUES (3, 15, CURDATE())"),
    ("Bring a sold laptop back to Available", "A sold, returned or retired asset cannot change status",
     "UPDATE ASSET SET Status = 'Available' WHERE Asset_ID = 9"),
    ("A second user account for one employee", "Duplicate entry for uk_user_employee",
     "INSERT INTO USER_ACCOUNT (Role_ID, Employee_ID, Username, Password_Hash) VALUES (3, 3, 'usman2', SHA2('x', 256))"),
    ("Receive zero items", "chk_line_qty is violated",
     "INSERT INTO RECEIPT_LINE (Receipt_ID, Item_Type_ID, Quantity_Received, Unit_Acquisition_Cost) VALUES (1, 1, 0, 1000)"),
    ("Delete a row from the audit log", "The audit log cannot be deleted",
     "DELETE FROM AUDIT_LOG WHERE Log_ID = 1"),
    ("Delete a supplier that has receipts", "a foreign key constraint fails",
     "DELETE FROM PARTY WHERE Party_ID = 1"),
]


@app.get("/api/rules")
@api("rules")
def rules_list():
    return [dict(n=i + 1, title=t, expected=e, sql=s) for i, (t, e, s) in enumerate(RULE_TESTS)]


@app.post("/api/rules/<int:n>/run")
@api("rules")
def rules_run(n):
    if not 1 <= n <= len(RULE_TESTS):
        raise ApiError("Unknown test.", 404)
    title, expected, sql = RULE_TESTS[n - 1]
    conn = connect()
    try:
        cur = conn.cursor()
        try:
            cur.execute(sql)
            conn.rollback()  # the database accepted it; undo so nothing changes
            return {"refused": False, "message": "The database accepted this statement. It was rolled back.", "code": None}
        except pymysql.MySQLError as e:
            conn.rollback()
            return {"refused": True, "code": e.args[0], "message": str(e.args[1]) if len(e.args) > 1 else str(e)}
    finally:
        conn.close()


if __name__ == "__main__":
    print(f"\n  QIMS is starting. Open http://localhost:{config.PORT} in your browser.\n")
    app.run(host="127.0.0.1", port=config.PORT, debug=False)
