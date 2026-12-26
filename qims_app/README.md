# QIMS interface

**Team:** Mehrish Jalil (CMS 544751), Merab Eman (CMS 575014)

A web interface for the QuickGen Inventory Management System database (`quickgen_inventory`).
It is a thin layer: every rule (status changes, stock limits, "no selling borrowed items", the audit log)
is still enforced by the database triggers, procedures and views from `01_quickgen_inventory.sql`.

## Run it (4 steps, the same on every laptop)

1. In MySQL Workbench, open `01_quickgen_inventory.sql` and press the lightning bolt (Execute all).
   This builds the database, the sample data, and a MySQL login for the app (`qims_app`).
2. Install Python 3.10 or newer from python.org.
3. Double-click `run.bat`. The first time, it installs Flask and PyMySQL. Keep the black window open.
4. Open http://localhost:5000

No passwords to edit: `config.py` already uses the `qims_app` login that the SQL script creates.
Only if your MySQL runs on a port other than 3306, change `DB_PORT` in `config.py`.

If `run.bat` closes straight away, open a Command Prompt in this folder and run
`py -m pip install -r requirements.txt` and then `py app.py` to see the error.

## Demo logins (password for all: `demo123`)

| Username | Role | Can do |
|---|---|---|
| ayesha.admin | Administrator | everything, plus users, audit log, SQL console, rule tests |
| bilal.inv | Inventory Manager | receiving, allocation, sales, returns to owner, master data, all reports |
| usman.store | Store Officer | issue, return, move, incidents, repairs, basic reports |
| sana.pm | Project Manager | read-only: assets, stock, projects, reports |

The role checks in the app mirror the `GRANT` statements in the SQL script. Before a real deployment,
delete the demo-account buttons from `static/index.html` and change the demo passwords.

## Screens and the use cases they cover

| Screen | Use case |
|---|---|
| Log in | UC-1 (lock-out after 5 wrong attempts is done in the app) |
| Master data | UC-2 categories, item types, locations, parties and roles, employees |
| Receiving | UC-3 receipts, lines, automatic asset tags |
| Room moves | UC-4 `sp_transfer_asset` |
| Asset drawer, Projects | UC-5 allocate assets and bulk stock |
| Issue and return | UC-6 / UC-7 `sp_issue_asset`, `sp_return_asset` |
| Incidents and repairs | UC-8 / UC-9 |
| Sales | UC-10 |
| Returns to owner | UC-11 |
| Reports | UC-12 the 9 views, with CSV download |
| Audit log | UC-13 |

Extras for the viva: every save shows the exact SQL that ran ("SQL that ran" under the message),
the **Rule tests** screen runs all 15 rule-breaking statements live (nothing is saved), and the
**SQL console** runs read-only queries.

## Notes

* Audit rows record the database user (`qims_app`), because the triggers use `USER()`.
  The app does not yet pass the logged-in person to the database.
* Records are never deleted from the interface (archive, never delete). Foreign keys also block it.
* Tested on MySQL 8.0. `cryptography` in requirements.txt is needed for MySQL 8 logins.
