"""
QIMS interface settings.

You do not need to edit this file. 01_quickgen_inventory.sql creates the
MySQL login below (qims_app / qims123), so the app works on any laptop
where that script has been run.

Only change something here if your MySQL uses a different port than 3306.
"""
import os

DB_HOST     = os.getenv("QIMS_DB_HOST", "127.0.0.1")
DB_PORT     = int(os.getenv("QIMS_DB_PORT", "3306"))
DB_USER     = os.getenv("QIMS_DB_USER", "qims_app")
DB_PASSWORD = os.getenv("QIMS_DB_PASSWORD", "qims123")
DB_NAME     = os.getenv("QIMS_DB_NAME", "quickgen_inventory")

SECRET_KEY  = os.getenv("QIMS_SECRET_KEY", "qims-change-this-secret")
PORT        = int(os.getenv("QIMS_PORT", "5000"))
