-- =====================================================================
--  QuickGen Hardware Inventory Management System (QIMS)
--  Database Systems project - MySQL 8 script
--  Team: Mehrish Jalil (CMS 544751), Merab Eman (CMS 575014)
--
--  What this script builds, in order:
--    1. The 24 tables from QuickGen_ERD, with every PK, FK, UNIQUE,
--       NOT NULL, DEFAULT and CHECK constraint
--    2. Indexes for the most common searches
--    3. A helper function for available bulk stock
--    4. Triggers that enforce the business rules and fill AUDIT_LOG
--    5. Stored procedures for issue, return and transfer
--    6. Views for the reports
--    7. Sample data for testing until QuickGen shares its real data
--       (about 75 assets, 8 projects, 12 parties, 20 employees)
--    8. Database roles that follow the role permission matrix
--    9. A MySQL login for the app (qims_app), so config.py needs no editing
--
--  How to run: open in MySQL Workbench and press the lightning bolt
--  (Execute all). It drops and recreates the database each time.
-- =====================================================================

DROP DATABASE IF EXISTS quickgen_inventory;
CREATE DATABASE quickgen_inventory CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
USE quickgen_inventory;
SET SQL_SAFE_UPDATES = 0;   -- Workbench blocks some UPDATEs by default

-- =====================================================================
-- 1. TABLES
-- =====================================================================

-- ---------- Catalogue ----------

CREATE TABLE CATEGORY (
    Category_ID      INT AUTO_INCREMENT PRIMARY KEY,
    Category_Name    VARCHAR(100) NOT NULL,
    Description      TEXT NULL,
    CONSTRAINT uk_category_name UNIQUE (Category_Name)
) ENGINE = InnoDB;

CREATE TABLE ITEM_TYPE (
    Item_Type_ID     INT AUTO_INCREMENT PRIMARY KEY,
    Item_Name        VARCHAR(100) NOT NULL,
    Manufacturer     VARCHAR(100) NOT NULL,
    Category_ID      INT NOT NULL,
    Tracking_Method  VARCHAR(30)  NOT NULL,
    CONSTRAINT fk_itemtype_category FOREIGN KEY (Category_ID) REFERENCES CATEGORY (Category_ID),
    CONSTRAINT chk_itemtype_tracking CHECK (Tracking_Method IN ('Individual', 'Bulk'))
) ENGINE = InnoDB;

CREATE TABLE LOCATION (
    Location_ID      INT AUTO_INCREMENT PRIMARY KEY,
    Building         VARCHAR(100) NOT NULL,
    Room_Name        VARCHAR(100) NOT NULL,
    CONSTRAINT uk_location_building_room UNIQUE (Building, Room_Name)
) ENGINE = InnoDB;

-- ---------- People ----------

CREATE TABLE PARTY (
    Party_ID         INT AUTO_INCREMENT PRIMARY KEY,
    Party_Name       VARCHAR(100) NOT NULL,
    Contact_Person   VARCHAR(100) NULL,
    Contact          VARCHAR(30)  NOT NULL,
    Address          VARCHAR(255) NULL
) ENGINE = InnoDB;

CREATE TABLE PARTY_ROLE (
    Party_ID         INT NOT NULL,
    Role_Type        VARCHAR(30) NOT NULL,
    PRIMARY KEY (Party_ID, Role_Type),
    CONSTRAINT fk_partyrole_party FOREIGN KEY (Party_ID) REFERENCES PARTY (Party_ID),
    CONSTRAINT chk_partyrole_type CHECK (Role_Type IN ('Client', 'Supplier', 'Lending Company'))
) ENGINE = InnoDB;

CREATE TABLE EMPLOYEE (
    Employee_ID      INT AUTO_INCREMENT PRIMARY KEY,
    Employee_Name    VARCHAR(100) NOT NULL,
    Department       VARCHAR(100) NOT NULL,
    Email            VARCHAR(100) NOT NULL,
    CONSTRAINT uk_employee_email UNIQUE (Email)
) ENGINE = InnoDB;

CREATE TABLE ROLE (
    Role_ID          INT AUTO_INCREMENT PRIMARY KEY,
    Role_Name        VARCHAR(100) NOT NULL,
    Description      TEXT NULL,
    CONSTRAINT uk_role_name UNIQUE (Role_Name)
) ENGINE = InnoDB;

CREATE TABLE USER_ACCOUNT (
    User_ID          INT AUTO_INCREMENT PRIMARY KEY,
    Role_ID          INT NOT NULL,
    Employee_ID      INT NOT NULL,
    Username         VARCHAR(100) NOT NULL,
    -- The two columns below are not in the ERD yet: passwords are stored
    -- only as hashes, and a user account can be switched off.
    Password_Hash    CHAR(64) NOT NULL,
    Is_Active        BOOLEAN NOT NULL DEFAULT TRUE,
    CONSTRAINT uk_user_employee UNIQUE (Employee_ID),
    CONSTRAINT uk_user_username UNIQUE (Username),
    CONSTRAINT fk_user_role     FOREIGN KEY (Role_ID)     REFERENCES ROLE (Role_ID),
    CONSTRAINT fk_user_employee FOREIGN KEY (Employee_ID) REFERENCES EMPLOYEE (Employee_ID)
) ENGINE = InnoDB;

-- ---------- Projects ----------

CREATE TABLE PROJECT (
    Project_ID         INT AUTO_INCREMENT PRIMARY KEY,
    Project_Name       VARCHAR(100) NOT NULL,
    Client_ID          INT NOT NULL,
    Start_Date         DATE NOT NULL,
    Expected_End_Date  DATE NOT NULL,
    Actual_End_Date    DATE NULL,
    Status             VARCHAR(30) NOT NULL DEFAULT 'Planned',
    CONSTRAINT fk_project_client FOREIGN KEY (Client_ID) REFERENCES PARTY (Party_ID),
    CONSTRAINT chk_project_status CHECK (Status IN ('Planned', 'Ongoing', 'Completed', 'On Hold', 'Cancelled')),
    CONSTRAINT chk_project_expected_end CHECK (Expected_End_Date >= Start_Date),
    CONSTRAINT chk_project_actual_end CHECK (Actual_End_Date IS NULL OR Actual_End_Date >= Start_Date)
) ENGINE = InnoDB;

-- ---------- Receiving ----------

CREATE TABLE ITEM_RECEIPT (
    Receipt_ID         INT AUTO_INCREMENT PRIMARY KEY,
    Provider_Party_ID  INT NOT NULL,
    Source_Type        VARCHAR(30) NOT NULL,
    Receipt_Date       DATE NOT NULL,
    Remarks            TEXT NULL,
    CONSTRAINT fk_receipt_provider FOREIGN KEY (Provider_Party_ID) REFERENCES PARTY (Party_ID),
    CONSTRAINT chk_receipt_source CHECK (Source_Type IN ('Purchased', 'Borrowed', 'Client Provided'))
) ENGINE = InnoDB;

CREATE TABLE RECEIPT_LINE (
    Receipt_Line_ID        INT AUTO_INCREMENT PRIMARY KEY,
    Receipt_ID             INT NOT NULL,
    Item_Type_ID           INT NOT NULL,
    Intended_Project_ID    INT NULL,
    Quantity_Received      INT NOT NULL,
    Unit_Acquisition_Cost  DECIMAL(12,2) NOT NULL,
    Owner_Party_ID         INT NULL,
    Expected_Return_Date   DATE NULL,
    Resale_Allowed         BOOLEAN NOT NULL DEFAULT FALSE,
    CONSTRAINT fk_line_receipt  FOREIGN KEY (Receipt_ID)          REFERENCES ITEM_RECEIPT (Receipt_ID),
    CONSTRAINT fk_line_itemtype FOREIGN KEY (Item_Type_ID)        REFERENCES ITEM_TYPE (Item_Type_ID),
    CONSTRAINT fk_line_project  FOREIGN KEY (Intended_Project_ID) REFERENCES PROJECT (Project_ID),
    CONSTRAINT fk_line_owner    FOREIGN KEY (Owner_Party_ID)      REFERENCES PARTY (Party_ID),
    CONSTRAINT chk_line_qty  CHECK (Quantity_Received > 0),
    CONSTRAINT chk_line_cost CHECK (Unit_Acquisition_Cost >= 0)
) ENGINE = InnoDB;

CREATE TABLE ASSET (
    Asset_ID         INT AUTO_INCREMENT PRIMARY KEY,
    Asset_Tag        VARCHAR(100) NOT NULL,
    Serial_No        VARCHAR(100) NULL,           -- unique when provided
    Receipt_Line_ID  INT NOT NULL,
    Location_ID      INT NOT NULL,
    Warranty_Date    DATE NULL,
    Asset_Condition  VARCHAR(30) NOT NULL DEFAULT 'New',
    Status           VARCHAR(30) NOT NULL DEFAULT 'Available',
    CONSTRAINT uk_asset_tag    UNIQUE (Asset_Tag),
    CONSTRAINT uk_asset_serial UNIQUE (Serial_No),
    CONSTRAINT fk_asset_line     FOREIGN KEY (Receipt_Line_ID) REFERENCES RECEIPT_LINE (Receipt_Line_ID),
    CONSTRAINT fk_asset_location FOREIGN KEY (Location_ID)     REFERENCES LOCATION (Location_ID),
    CONSTRAINT chk_asset_status CHECK (Status IN ('Available', 'Assigned', 'Checked Out',
                                                  'Under Maintenance', 'Sold', 'Returned to Owner', 'Retired'))
) ENGINE = InnoDB;

-- ---------- Project use ----------

CREATE TABLE PROJECT_ASSET (
    Project_Asset_ID  INT AUTO_INCREMENT PRIMARY KEY,
    Project_ID        INT NOT NULL,
    Asset_ID          INT NOT NULL,
    Assignment_Date   DATE NOT NULL,
    Removal_Date      DATE NULL,
    Usage_Purpose     TEXT NULL,
    CONSTRAINT fk_pa_project FOREIGN KEY (Project_ID) REFERENCES PROJECT (Project_ID),
    CONSTRAINT fk_pa_asset   FOREIGN KEY (Asset_ID)   REFERENCES ASSET (Asset_ID),
    CONSTRAINT chk_pa_dates CHECK (Removal_Date IS NULL OR Removal_Date >= Assignment_Date)
) ENGINE = InnoDB;

CREATE TABLE PROJECT_STOCK (
    Project_Stock_ID  INT AUTO_INCREMENT PRIMARY KEY,
    Project_ID        INT NOT NULL,
    Receipt_Line_ID   INT NOT NULL,
    Allocation_Date   DATE NOT NULL,
    Purpose           TEXT NULL,
    CONSTRAINT fk_ps_project FOREIGN KEY (Project_ID)      REFERENCES PROJECT (Project_ID),
    CONSTRAINT fk_ps_line    FOREIGN KEY (Receipt_Line_ID) REFERENCES RECEIPT_LINE (Receipt_Line_ID)
) ENGINE = InnoDB;

CREATE TABLE STOCK_MOVEMENT (
    Movement_ID       INT AUTO_INCREMENT PRIMARY KEY,
    Receipt_Line_ID   INT NOT NULL,
    Project_Stock_ID  INT NULL,
    Movement_Type     VARCHAR(30) NOT NULL,
    Quantity          INT NOT NULL,
    Movement_Date     DATE NOT NULL,
    Notes             TEXT NULL,
    CONSTRAINT fk_sm_line  FOREIGN KEY (Receipt_Line_ID)  REFERENCES RECEIPT_LINE (Receipt_Line_ID),
    CONSTRAINT fk_sm_stock FOREIGN KEY (Project_Stock_ID) REFERENCES PROJECT_STOCK (Project_Stock_ID),
    CONSTRAINT chk_sm_type CHECK (Movement_Type IN ('Allocated', 'Released', 'Returned to Owner',
                                                   'Adjustment In', 'Adjustment Out')),
    CONSTRAINT chk_sm_qty CHECK (Quantity > 0),
    -- allocating to or releasing from a project must say which project allocation
    CONSTRAINT chk_sm_project CHECK (Movement_Type NOT IN ('Allocated', 'Released') OR Project_Stock_ID IS NOT NULL)
) ENGINE = InnoDB;

CREATE TABLE ASSIGNMENT (
    Assignment_ID      INT AUTO_INCREMENT PRIMARY KEY,
    Project_Asset_ID   INT NOT NULL,
    Employee_ID        INT NOT NULL,
    Issued_By_User_ID  INT NOT NULL,
    Issue_Date         DATE NOT NULL,
    Due_Date           DATE NOT NULL,
    Return_Date        DATE NULL,
    Return_Condition   VARCHAR(30) NULL,
    Return_Notes       TEXT NULL,
    CONSTRAINT fk_asg_pa       FOREIGN KEY (Project_Asset_ID)  REFERENCES PROJECT_ASSET (Project_Asset_ID),
    CONSTRAINT fk_asg_employee FOREIGN KEY (Employee_ID)       REFERENCES EMPLOYEE (Employee_ID),
    CONSTRAINT fk_asg_user     FOREIGN KEY (Issued_By_User_ID) REFERENCES USER_ACCOUNT (User_ID),
    CONSTRAINT chk_asg_due     CHECK (Due_Date >= Issue_Date),
    CONSTRAINT chk_asg_return  CHECK (Return_Date IS NULL OR Return_Date >= Issue_Date)
) ENGINE = InnoDB;

-- ---------- Asset history ----------

CREATE TABLE TRANSFER (
    Transfer_ID             INT AUTO_INCREMENT PRIMARY KEY,
    Asset_ID                INT NOT NULL,
    From_Location_ID        INT NOT NULL,
    To_Location_ID          INT NOT NULL,
    Transferred_By_User_ID  INT NOT NULL,
    Transfer_Date           DATE NOT NULL,
    CONSTRAINT fk_tr_asset FOREIGN KEY (Asset_ID)               REFERENCES ASSET (Asset_ID),
    CONSTRAINT fk_tr_from  FOREIGN KEY (From_Location_ID)       REFERENCES LOCATION (Location_ID),
    CONSTRAINT fk_tr_to    FOREIGN KEY (To_Location_ID)         REFERENCES LOCATION (Location_ID),
    CONSTRAINT fk_tr_user  FOREIGN KEY (Transferred_By_User_ID) REFERENCES USER_ACCOUNT (User_ID),
    CONSTRAINT chk_tr_locations CHECK (To_Location_ID <> From_Location_ID)
) ENGINE = InnoDB;

CREATE TABLE MAINTENANCE (
    Maintenance_ID       INT AUTO_INCREMENT PRIMARY KEY,
    Asset_ID             INT NOT NULL,
    Recorded_By_User_ID  INT NOT NULL,
    Repair_Date          DATE NOT NULL,
    Cost                 DECIMAL(12,2) NOT NULL,
    Notes                TEXT NULL,
    Status               VARCHAR(30) NOT NULL,   -- values to confirm with QuickGen; we use Open / Completed
    CONSTRAINT fk_mt_asset FOREIGN KEY (Asset_ID)            REFERENCES ASSET (Asset_ID),
    CONSTRAINT fk_mt_user  FOREIGN KEY (Recorded_By_User_ID) REFERENCES USER_ACCOUNT (User_ID),
    CONSTRAINT chk_mt_cost CHECK (Cost >= 0)
) ENGINE = InnoDB;

CREATE TABLE INCIDENT (
    Incident_ID              INT AUTO_INCREMENT PRIMARY KEY,
    Asset_ID                 INT NOT NULL,
    Reported_By_User_ID      INT NOT NULL,
    Last_Holder_Employee_ID  INT NULL,
    Incident_Type            VARCHAR(30) NOT NULL,
    Incident_Date            DATE NOT NULL,
    Description              TEXT NOT NULL,
    CONSTRAINT fk_inc_asset  FOREIGN KEY (Asset_ID)                REFERENCES ASSET (Asset_ID),
    CONSTRAINT fk_inc_user   FOREIGN KEY (Reported_By_User_ID)     REFERENCES USER_ACCOUNT (User_ID),
    CONSTRAINT fk_inc_holder FOREIGN KEY (Last_Holder_Employee_ID) REFERENCES EMPLOYEE (Employee_ID)
) ENGINE = InnoDB;

-- ---------- Closing out ----------

CREATE TABLE SALE (
    Sale_ID          INT AUTO_INCREMENT PRIMARY KEY,
    Buyer_Party_ID   INT NOT NULL,
    Project_ID       INT NULL,
    Sale_Date        DATE NOT NULL,
    Remarks          TEXT NULL,
    CONSTRAINT fk_sale_buyer   FOREIGN KEY (Buyer_Party_ID) REFERENCES PARTY (Party_ID),
    CONSTRAINT fk_sale_project FOREIGN KEY (Project_ID)     REFERENCES PROJECT (Project_ID)
) ENGINE = InnoDB;

CREATE TABLE SALE_ASSET_LINE (
    Sale_Asset_Line_ID  INT AUTO_INCREMENT PRIMARY KEY,
    Sale_ID             INT NOT NULL,
    Asset_ID            INT NOT NULL,
    Sale_Price          DECIMAL(12,2) NOT NULL,
    CONSTRAINT uk_sal_asset UNIQUE (Asset_ID),          -- an asset is sold at most once
    CONSTRAINT fk_sal_sale  FOREIGN KEY (Sale_ID)  REFERENCES SALE (Sale_ID),
    CONSTRAINT fk_sal_asset FOREIGN KEY (Asset_ID) REFERENCES ASSET (Asset_ID),
    CONSTRAINT chk_sal_price CHECK (Sale_Price >= 0)
) ENGINE = InnoDB;

CREATE TABLE SALE_STOCK_LINE (
    Sale_Stock_Line_ID  INT AUTO_INCREMENT PRIMARY KEY,
    Sale_ID             INT NOT NULL,
    Receipt_Line_ID     INT NOT NULL,
    Quantity_Sold       INT NOT NULL,
    Unit_Sale_Price     DECIMAL(12,2) NOT NULL,
    CONSTRAINT fk_ssl_sale FOREIGN KEY (Sale_ID)         REFERENCES SALE (Sale_ID),
    CONSTRAINT fk_ssl_line FOREIGN KEY (Receipt_Line_ID) REFERENCES RECEIPT_LINE (Receipt_Line_ID),
    CONSTRAINT chk_ssl_qty   CHECK (Quantity_Sold > 0),
    CONSTRAINT chk_ssl_price CHECK (Unit_Sale_Price >= 0)
) ENGINE = InnoDB;

CREATE TABLE ASSET_DISPOSITION (
    Disposition_ID      INT AUTO_INCREMENT PRIMARY KEY,
    Project_Asset_ID    INT NOT NULL,
    Recipient_Party_ID  INT NULL,
    Disposition_Type    VARCHAR(30) NOT NULL,
    Disposition_Date    DATE NOT NULL,
    Remarks             TEXT NULL,
    CONSTRAINT uk_disp_pa UNIQUE (Project_Asset_ID),     -- one disposition per project asset
    CONSTRAINT fk_disp_pa    FOREIGN KEY (Project_Asset_ID)   REFERENCES PROJECT_ASSET (Project_Asset_ID),
    CONSTRAINT fk_disp_party FOREIGN KEY (Recipient_Party_ID) REFERENCES PARTY (Party_ID),
    CONSTRAINT chk_disp_type CHECK (Disposition_Type IN ('Returned to Owner', 'Retained by QuickGen')),
    -- returning an item needs someone to return it to
    CONSTRAINT chk_disp_recipient CHECK (Disposition_Type <> 'Returned to Owner' OR Recipient_Party_ID IS NOT NULL)
) ENGINE = InnoDB;

-- ---------- Audit ----------

CREATE TABLE AUDIT_LOG (
    Log_ID             INT AUTO_INCREMENT PRIMARY KEY,
    Table_Name         VARCHAR(100) NOT NULL,
    Record_ID          INT NOT NULL,
    Action             VARCHAR(30)  NOT NULL,
    Action_Time        DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    Database_Username  VARCHAR(100) NOT NULL,
    CONSTRAINT chk_audit_action CHECK (Action IN ('INSERT', 'UPDATE', 'DELETE'))
) ENGINE = InnoDB;

-- =====================================================================
-- 2. INDEXES (for common searches; PK, UNIQUE and FK columns
--    are already indexed by MySQL)
-- =====================================================================

CREATE INDEX idx_asset_status       ON ASSET (Status);
CREATE INDEX idx_asset_warranty     ON ASSET (Warranty_Date);
CREATE INDEX idx_assignment_open    ON ASSIGNMENT (Return_Date, Due_Date);
CREATE INDEX idx_itemtype_name      ON ITEM_TYPE (Item_Name);
CREATE INDEX idx_audit_table_record ON AUDIT_LOG (Table_Name, Record_ID);

-- =====================================================================
-- 3. HELPER FUNCTION
-- =====================================================================

DELIMITER $$

-- Available quantity of one bulk receipt line:
-- received + adjustments in + released from projects
-- - allocated to projects - returned to owner - adjustments out - sold
CREATE FUNCTION fn_available_qty(p_line INT)
RETURNS INT
READS SQL DATA
BEGIN
    DECLARE v_received INT DEFAULT 0;
    DECLARE v_moves INT DEFAULT 0;
    DECLARE v_sold INT DEFAULT 0;

    SELECT Quantity_Received INTO v_received
    FROM RECEIPT_LINE WHERE Receipt_Line_ID = p_line;

    SELECT COALESCE(SUM(CASE
               WHEN Movement_Type IN ('Adjustment In', 'Released') THEN Quantity
               ELSE -Quantity END), 0)
    INTO v_moves
    FROM STOCK_MOVEMENT WHERE Receipt_Line_ID = p_line;

    SELECT COALESCE(SUM(Quantity_Sold), 0) INTO v_sold
    FROM SALE_STOCK_LINE WHERE Receipt_Line_ID = p_line;

    RETURN v_received + v_moves - v_sold;
END$$

-- =====================================================================
-- 4a. BUSINESS-RULE TRIGGERS (BEFORE): reject bad data with a clear
--     message
-- =====================================================================

-- A project's client must hold the Client role
CREATE TRIGGER trg_project_bi BEFORE INSERT ON PROJECT FOR EACH ROW
BEGIN
    IF NOT EXISTS (SELECT 1 FROM PARTY_ROLE
                   WHERE Party_ID = NEW.Client_ID AND Role_Type = 'Client') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This party does not have the Client role.';
    END IF;
END$$

CREATE TRIGGER trg_project_bu BEFORE UPDATE ON PROJECT FOR EACH ROW
BEGIN
    IF NEW.Client_ID <> OLD.Client_ID AND NOT EXISTS (SELECT 1 FROM PARTY_ROLE
                   WHERE Party_ID = NEW.Client_ID AND Role_Type = 'Client') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This party does not have the Client role.';
    END IF;
END$$

-- Borrowed or client-provided items must record their owner
CREATE TRIGGER trg_receiptline_bi BEFORE INSERT ON RECEIPT_LINE FOR EACH ROW
BEGIN
    DECLARE v_source VARCHAR(30);
    SELECT Source_Type INTO v_source FROM ITEM_RECEIPT WHERE Receipt_ID = NEW.Receipt_ID;
    IF v_source IN ('Borrowed', 'Client Provided') AND NEW.Owner_Party_ID IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Borrowed or client-provided items need an owner party.';
    END IF;
END$$

-- Assets are created only for Individual item types,
-- and never more assets than the quantity received
CREATE TRIGGER trg_asset_bi BEFORE INSERT ON ASSET FOR EACH ROW
BEGIN
    DECLARE v_method VARCHAR(30);
    DECLARE v_qty INT;
    DECLARE v_made INT;

    SELECT it.Tracking_Method, rl.Quantity_Received INTO v_method, v_qty
    FROM RECEIPT_LINE rl JOIN ITEM_TYPE it ON it.Item_Type_ID = rl.Item_Type_ID
    WHERE rl.Receipt_Line_ID = NEW.Receipt_Line_ID;

    IF v_method <> 'Individual' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Bulk items are tracked as stock, not as assets.';
    END IF;

    SELECT COUNT(*) INTO v_made FROM ASSET WHERE Receipt_Line_ID = NEW.Receipt_Line_ID;
    IF v_made >= v_qty THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'All units on this receipt line already have an asset.';
    END IF;
END$$

-- Sold, Returned to Owner and Retired are final states
CREATE TRIGGER trg_asset_bu BEFORE UPDATE ON ASSET FOR EACH ROW
BEGIN
    IF OLD.Status IN ('Sold', 'Returned to Owner', 'Retired') AND NEW.Status <> OLD.Status THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A sold, returned or retired asset cannot change status.';
    END IF;
END$$

-- Transfer only from where the asset really is
CREATE TRIGGER trg_transfer_bi BEFORE INSERT ON TRANSFER FOR EACH ROW
BEGIN
    DECLARE v_loc INT;
    DECLARE v_status VARCHAR(30);
    SELECT Location_ID, Status INTO v_loc, v_status FROM ASSET WHERE Asset_ID = NEW.Asset_ID;
    IF v_loc <> NEW.From_Location_ID THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The asset is not in the From location.';
    END IF;
    IF v_status IN ('Sold', 'Returned to Owner', 'Retired') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This asset has left QuickGen and cannot be moved.';
    END IF;
END$$

-- Block unusable assets and assets already on an open project
CREATE TRIGGER trg_projectasset_bi BEFORE INSERT ON PROJECT_ASSET FOR EACH ROW
BEGIN
    DECLARE v_status VARCHAR(30);
    SELECT Status INTO v_status FROM ASSET WHERE Asset_ID = NEW.Asset_ID;
    IF v_status IN ('Sold', 'Returned to Owner', 'Retired', 'Under Maintenance') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This asset cannot be allocated in its current status.';
    END IF;
    IF EXISTS (SELECT 1 FROM PROJECT_ASSET WHERE Asset_ID = NEW.Asset_ID AND Removal_Date IS NULL) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This asset is already on an open project.';
    END IF;
END$$

-- Only bulk item types are allocated as stock
CREATE TRIGGER trg_projectstock_bi BEFORE INSERT ON PROJECT_STOCK FOR EACH ROW
BEGIN
    IF (SELECT it.Tracking_Method FROM RECEIPT_LINE rl
        JOIN ITEM_TYPE it ON it.Item_Type_ID = rl.Item_Type_ID
        WHERE rl.Receipt_Line_ID = NEW.Receipt_Line_ID) <> 'Bulk' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Only bulk items are allocated as stock.';
    END IF;
END$$

-- Stock moves never make available stock negative
CREATE TRIGGER trg_stockmove_bi BEFORE INSERT ON STOCK_MOVEMENT FOR EACH ROW
BEGIN
    DECLARE v_allocated INT;
    IF NEW.Movement_Type IN ('Allocated', 'Returned to Owner', 'Adjustment Out')
       AND NEW.Quantity > fn_available_qty(NEW.Receipt_Line_ID) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Not enough stock available on this receipt line.';
    END IF;
    IF NEW.Movement_Type = 'Released' THEN
        SELECT COALESCE(SUM(CASE WHEN Movement_Type = 'Allocated' THEN Quantity ELSE -Quantity END), 0)
        INTO v_allocated
        FROM STOCK_MOVEMENT
        WHERE Project_Stock_ID = NEW.Project_Stock_ID AND Movement_Type IN ('Allocated', 'Released');
        IF NEW.Quantity > v_allocated THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Cannot release more than was allocated to this project.';
        END IF;
    END IF;
END$$

-- Issue only an asset on an open project that is not already out
CREATE TRIGGER trg_assignment_bi BEFORE INSERT ON ASSIGNMENT FOR EACH ROW
BEGIN
    DECLARE v_status VARCHAR(30);
    DECLARE v_removed DATE;
    SELECT a.Status, pa.Removal_Date INTO v_status, v_removed
    FROM PROJECT_ASSET pa JOIN ASSET a ON a.Asset_ID = pa.Asset_ID
    WHERE pa.Project_Asset_ID = NEW.Project_Asset_ID;
    IF v_removed IS NOT NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This asset has been removed from the project.';
    END IF;
    IF v_status NOT IN ('Available', 'Assigned') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The asset is not available to issue (already out or unavailable).';
    END IF;
END$$

-- A return must record the condition
CREATE TRIGGER trg_assignment_bu BEFORE UPDATE ON ASSIGNMENT FOR EACH ROW
BEGIN
    IF NEW.Return_Date IS NOT NULL AND NEW.Return_Condition IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Record the condition when an asset is returned.';
    END IF;
    IF OLD.Return_Date IS NOT NULL AND NOT (NEW.Return_Date <=> OLD.Return_Date) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This assignment is already closed.';
    END IF;
END$$

-- Maintenance only for assets still with QuickGen
CREATE TRIGGER trg_maintenance_bi BEFORE INSERT ON MAINTENANCE FOR EACH ROW
BEGIN
    IF (SELECT Status FROM ASSET WHERE Asset_ID = NEW.Asset_ID)
       IN ('Sold', 'Returned to Owner', 'Retired', 'Checked Out') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This asset cannot go to maintenance in its current status.';
    END IF;
END$$

-- If the last holder is not given, fill it from the latest assignment
CREATE TRIGGER trg_incident_bi BEFORE INSERT ON INCIDENT FOR EACH ROW
BEGIN
    IF NEW.Last_Holder_Employee_ID IS NULL THEN
        SET NEW.Last_Holder_Employee_ID = (
            SELECT asg.Employee_ID
            FROM ASSIGNMENT asg JOIN PROJECT_ASSET pa ON pa.Project_Asset_ID = asg.Project_Asset_ID
            WHERE pa.Asset_ID = NEW.Asset_ID
            ORDER BY asg.Issue_Date DESC, asg.Assignment_ID DESC
            LIMIT 1);
    END IF;
END$$

-- Sell an asset only if resale is allowed and it is in stock
CREATE TRIGGER trg_saleasset_bi BEFORE INSERT ON SALE_ASSET_LINE FOR EACH ROW
BEGIN
    DECLARE v_resale BOOLEAN;
    DECLARE v_status VARCHAR(30);
    SELECT rl.Resale_Allowed, a.Status INTO v_resale, v_status
    FROM ASSET a JOIN RECEIPT_LINE rl ON rl.Receipt_Line_ID = a.Receipt_Line_ID
    WHERE a.Asset_ID = NEW.Asset_ID;
    IF NOT v_resale THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Resale is not allowed for this item.';
    END IF;
    IF v_status NOT IN ('Available', 'Assigned') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This asset cannot be sold in its current status.';
    END IF;
END$$

-- Sell stock only if allowed and available
CREATE TRIGGER trg_salestock_bi BEFORE INSERT ON SALE_STOCK_LINE FOR EACH ROW
BEGIN
    IF NOT (SELECT Resale_Allowed FROM RECEIPT_LINE WHERE Receipt_Line_ID = NEW.Receipt_Line_ID) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Resale is not allowed for this item.';
    END IF;
    IF NEW.Quantity_Sold > fn_available_qty(NEW.Receipt_Line_ID) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Cannot sell more stock than is available.';
    END IF;
END$$

-- An asset that is out with an employee cannot be disposed,
-- and only QuickGen-retained items may skip the recipient
CREATE TRIGGER trg_disposition_bi BEFORE INSERT ON ASSET_DISPOSITION FOR EACH ROW
BEGIN
    IF (SELECT a.Status FROM PROJECT_ASSET pa JOIN ASSET a ON a.Asset_ID = pa.Asset_ID
        WHERE pa.Project_Asset_ID = NEW.Project_Asset_ID) IN ('Checked Out', 'Sold', 'Returned to Owner') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Collect the asset back before recording its disposition.';
    END IF;
END$$

-- Nobody can edit or delete the audit log
CREATE TRIGGER trg_audit_no_update BEFORE UPDATE ON AUDIT_LOG FOR EACH ROW
BEGIN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The audit log cannot be changed.';
END$$

CREATE TRIGGER trg_audit_no_delete BEFORE DELETE ON AUDIT_LOG FOR EACH ROW
BEGIN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The audit log cannot be deleted.';
END$$

-- =====================================================================
-- 4b. AFTER TRIGGERS: status updates and the audit
--     trail. Every insert, update and delete on a
--     business table writes one row to AUDIT_LOG.
-- =====================================================================

CREATE TRIGGER trg_category_ai AFTER INSERT ON CATEGORY FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('CATEGORY', NEW.Category_ID, 'INSERT', NOW(), USER());
END$$

CREATE TRIGGER trg_category_au AFTER UPDATE ON CATEGORY FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('CATEGORY', NEW.Category_ID, 'UPDATE', NOW(), USER());
END$$

CREATE TRIGGER trg_category_ad AFTER DELETE ON CATEGORY FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('CATEGORY', OLD.Category_ID, 'DELETE', NOW(), USER());
END$$

CREATE TRIGGER trg_item_type_ai AFTER INSERT ON ITEM_TYPE FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('ITEM_TYPE', NEW.Item_Type_ID, 'INSERT', NOW(), USER());
END$$

CREATE TRIGGER trg_item_type_au AFTER UPDATE ON ITEM_TYPE FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('ITEM_TYPE', NEW.Item_Type_ID, 'UPDATE', NOW(), USER());
END$$

CREATE TRIGGER trg_item_type_ad AFTER DELETE ON ITEM_TYPE FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('ITEM_TYPE', OLD.Item_Type_ID, 'DELETE', NOW(), USER());
END$$

CREATE TRIGGER trg_location_ai AFTER INSERT ON LOCATION FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('LOCATION', NEW.Location_ID, 'INSERT', NOW(), USER());
END$$

CREATE TRIGGER trg_location_au AFTER UPDATE ON LOCATION FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('LOCATION', NEW.Location_ID, 'UPDATE', NOW(), USER());
END$$

CREATE TRIGGER trg_location_ad AFTER DELETE ON LOCATION FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('LOCATION', OLD.Location_ID, 'DELETE', NOW(), USER());
END$$

CREATE TRIGGER trg_party_ai AFTER INSERT ON PARTY FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('PARTY', NEW.Party_ID, 'INSERT', NOW(), USER());
END$$

CREATE TRIGGER trg_party_au AFTER UPDATE ON PARTY FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('PARTY', NEW.Party_ID, 'UPDATE', NOW(), USER());
END$$

CREATE TRIGGER trg_party_ad AFTER DELETE ON PARTY FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('PARTY', OLD.Party_ID, 'DELETE', NOW(), USER());
END$$

CREATE TRIGGER trg_party_role_ai AFTER INSERT ON PARTY_ROLE FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('PARTY_ROLE', NEW.Party_ID, 'INSERT', NOW(), USER());
END$$

CREATE TRIGGER trg_party_role_au AFTER UPDATE ON PARTY_ROLE FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('PARTY_ROLE', NEW.Party_ID, 'UPDATE', NOW(), USER());
END$$

CREATE TRIGGER trg_party_role_ad AFTER DELETE ON PARTY_ROLE FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('PARTY_ROLE', OLD.Party_ID, 'DELETE', NOW(), USER());
END$$

CREATE TRIGGER trg_employee_ai AFTER INSERT ON EMPLOYEE FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('EMPLOYEE', NEW.Employee_ID, 'INSERT', NOW(), USER());
END$$

CREATE TRIGGER trg_employee_au AFTER UPDATE ON EMPLOYEE FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('EMPLOYEE', NEW.Employee_ID, 'UPDATE', NOW(), USER());
END$$

CREATE TRIGGER trg_employee_ad AFTER DELETE ON EMPLOYEE FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('EMPLOYEE', OLD.Employee_ID, 'DELETE', NOW(), USER());
END$$

CREATE TRIGGER trg_role_ai AFTER INSERT ON ROLE FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('ROLE', NEW.Role_ID, 'INSERT', NOW(), USER());
END$$

CREATE TRIGGER trg_role_au AFTER UPDATE ON ROLE FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('ROLE', NEW.Role_ID, 'UPDATE', NOW(), USER());
END$$

CREATE TRIGGER trg_role_ad AFTER DELETE ON ROLE FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('ROLE', OLD.Role_ID, 'DELETE', NOW(), USER());
END$$

CREATE TRIGGER trg_user_account_ai AFTER INSERT ON USER_ACCOUNT FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('USER_ACCOUNT', NEW.User_ID, 'INSERT', NOW(), USER());
END$$

CREATE TRIGGER trg_user_account_au AFTER UPDATE ON USER_ACCOUNT FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('USER_ACCOUNT', NEW.User_ID, 'UPDATE', NOW(), USER());
END$$

CREATE TRIGGER trg_user_account_ad AFTER DELETE ON USER_ACCOUNT FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('USER_ACCOUNT', OLD.User_ID, 'DELETE', NOW(), USER());
END$$

CREATE TRIGGER trg_project_ai AFTER INSERT ON PROJECT FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('PROJECT', NEW.Project_ID, 'INSERT', NOW(), USER());
END$$

CREATE TRIGGER trg_project_au AFTER UPDATE ON PROJECT FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('PROJECT', NEW.Project_ID, 'UPDATE', NOW(), USER());
END$$

CREATE TRIGGER trg_project_ad AFTER DELETE ON PROJECT FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('PROJECT', OLD.Project_ID, 'DELETE', NOW(), USER());
END$$

CREATE TRIGGER trg_item_receipt_ai AFTER INSERT ON ITEM_RECEIPT FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('ITEM_RECEIPT', NEW.Receipt_ID, 'INSERT', NOW(), USER());
END$$

CREATE TRIGGER trg_item_receipt_au AFTER UPDATE ON ITEM_RECEIPT FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('ITEM_RECEIPT', NEW.Receipt_ID, 'UPDATE', NOW(), USER());
END$$

CREATE TRIGGER trg_item_receipt_ad AFTER DELETE ON ITEM_RECEIPT FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('ITEM_RECEIPT', OLD.Receipt_ID, 'DELETE', NOW(), USER());
END$$

CREATE TRIGGER trg_receipt_line_ai AFTER INSERT ON RECEIPT_LINE FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('RECEIPT_LINE', NEW.Receipt_Line_ID, 'INSERT', NOW(), USER());
END$$

CREATE TRIGGER trg_receipt_line_au AFTER UPDATE ON RECEIPT_LINE FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('RECEIPT_LINE', NEW.Receipt_Line_ID, 'UPDATE', NOW(), USER());
END$$

CREATE TRIGGER trg_receipt_line_ad AFTER DELETE ON RECEIPT_LINE FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('RECEIPT_LINE', OLD.Receipt_Line_ID, 'DELETE', NOW(), USER());
END$$

CREATE TRIGGER trg_asset_ai AFTER INSERT ON ASSET FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('ASSET', NEW.Asset_ID, 'INSERT', NOW(), USER());
END$$

CREATE TRIGGER trg_asset_au AFTER UPDATE ON ASSET FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('ASSET', NEW.Asset_ID, 'UPDATE', NOW(), USER());
END$$

CREATE TRIGGER trg_asset_ad AFTER DELETE ON ASSET FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('ASSET', OLD.Asset_ID, 'DELETE', NOW(), USER());
END$$

CREATE TRIGGER trg_project_asset_ai AFTER INSERT ON PROJECT_ASSET FOR EACH ROW
BEGIN
    -- Available -> Assigned when allocated to a project
    UPDATE ASSET SET Status = 'Assigned' WHERE Asset_ID = NEW.Asset_ID AND Status = 'Available';
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('PROJECT_ASSET', NEW.Project_Asset_ID, 'INSERT', NOW(), USER());
END$$

CREATE TRIGGER trg_project_asset_au AFTER UPDATE ON PROJECT_ASSET FOR EACH ROW
BEGIN
    -- Removed from the project -> Assigned back to Available
    IF OLD.Removal_Date IS NULL AND NEW.Removal_Date IS NOT NULL THEN
        UPDATE ASSET SET Status = 'Available' WHERE Asset_ID = NEW.Asset_ID AND Status = 'Assigned';
    END IF;
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('PROJECT_ASSET', NEW.Project_Asset_ID, 'UPDATE', NOW(), USER());
END$$

CREATE TRIGGER trg_project_asset_ad AFTER DELETE ON PROJECT_ASSET FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('PROJECT_ASSET', OLD.Project_Asset_ID, 'DELETE', NOW(), USER());
END$$

CREATE TRIGGER trg_project_stock_ai AFTER INSERT ON PROJECT_STOCK FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('PROJECT_STOCK', NEW.Project_Stock_ID, 'INSERT', NOW(), USER());
END$$

CREATE TRIGGER trg_project_stock_au AFTER UPDATE ON PROJECT_STOCK FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('PROJECT_STOCK', NEW.Project_Stock_ID, 'UPDATE', NOW(), USER());
END$$

CREATE TRIGGER trg_project_stock_ad AFTER DELETE ON PROJECT_STOCK FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('PROJECT_STOCK', OLD.Project_Stock_ID, 'DELETE', NOW(), USER());
END$$

CREATE TRIGGER trg_stock_movement_ai AFTER INSERT ON STOCK_MOVEMENT FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('STOCK_MOVEMENT', NEW.Movement_ID, 'INSERT', NOW(), USER());
END$$

CREATE TRIGGER trg_stock_movement_au AFTER UPDATE ON STOCK_MOVEMENT FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('STOCK_MOVEMENT', NEW.Movement_ID, 'UPDATE', NOW(), USER());
END$$

CREATE TRIGGER trg_stock_movement_ad AFTER DELETE ON STOCK_MOVEMENT FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('STOCK_MOVEMENT', OLD.Movement_ID, 'DELETE', NOW(), USER());
END$$

CREATE TRIGGER trg_assignment_ai AFTER INSERT ON ASSIGNMENT FOR EACH ROW
BEGIN
    -- Issued to an employee -> Checked Out
    UPDATE ASSET SET Status = 'Checked Out' WHERE Asset_ID = (SELECT Asset_ID FROM PROJECT_ASSET WHERE Project_Asset_ID = NEW.Project_Asset_ID);
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('ASSIGNMENT', NEW.Assignment_ID, 'INSERT', NOW(), USER());
END$$

CREATE TRIGGER trg_assignment_au AFTER UPDATE ON ASSIGNMENT FOR EACH ROW
BEGIN
    -- On return, update condition; damaged -> Under Maintenance
    IF OLD.Return_Date IS NULL AND NEW.Return_Date IS NOT NULL THEN
        UPDATE ASSET
        SET Asset_Condition = NEW.Return_Condition,
            Status = IF(NEW.Return_Condition = 'Damaged', 'Under Maintenance',
                        IF(EXISTS (SELECT 1 FROM PROJECT_ASSET WHERE Asset_ID = ASSET.Asset_ID AND Removal_Date IS NULL), 'Assigned', 'Available'))
        WHERE Asset_ID = (SELECT Asset_ID FROM PROJECT_ASSET WHERE Project_Asset_ID = NEW.Project_Asset_ID);
    END IF;
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('ASSIGNMENT', NEW.Assignment_ID, 'UPDATE', NOW(), USER());
END$$

CREATE TRIGGER trg_assignment_ad AFTER DELETE ON ASSIGNMENT FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('ASSIGNMENT', OLD.Assignment_ID, 'DELETE', NOW(), USER());
END$$

CREATE TRIGGER trg_transfer_ai AFTER INSERT ON TRANSFER FOR EACH ROW
BEGIN
    -- The asset's current location follows the transfer
    UPDATE ASSET SET Location_ID = NEW.To_Location_ID WHERE Asset_ID = NEW.Asset_ID;
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('TRANSFER', NEW.Transfer_ID, 'INSERT', NOW(), USER());
END$$

CREATE TRIGGER trg_transfer_au AFTER UPDATE ON TRANSFER FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('TRANSFER', NEW.Transfer_ID, 'UPDATE', NOW(), USER());
END$$

CREATE TRIGGER trg_transfer_ad AFTER DELETE ON TRANSFER FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('TRANSFER', OLD.Transfer_ID, 'DELETE', NOW(), USER());
END$$

CREATE TRIGGER trg_maintenance_ai AFTER INSERT ON MAINTENANCE FOR EACH ROW
BEGIN
    -- An open repair puts the asset Under Maintenance
    IF NEW.Status = 'Open' THEN
        UPDATE ASSET SET Status = 'Under Maintenance' WHERE Asset_ID = NEW.Asset_ID;
    END IF;
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('MAINTENANCE', NEW.Maintenance_ID, 'INSERT', NOW(), USER());
END$$

CREATE TRIGGER trg_maintenance_au AFTER UPDATE ON MAINTENANCE FOR EACH ROW
BEGIN
    -- A completed repair makes the asset usable again
    IF OLD.Status <> 'Completed' AND NEW.Status = 'Completed' THEN
        UPDATE ASSET SET Status = IF(EXISTS (SELECT 1 FROM PROJECT_ASSET WHERE Asset_ID = NEW.Asset_ID AND Removal_Date IS NULL), 'Assigned', 'Available'), Asset_Condition = 'Repaired'
        WHERE Asset_ID = NEW.Asset_ID AND Status = 'Under Maintenance';
    END IF;
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('MAINTENANCE', NEW.Maintenance_ID, 'UPDATE', NOW(), USER());
END$$

CREATE TRIGGER trg_maintenance_ad AFTER DELETE ON MAINTENANCE FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('MAINTENANCE', OLD.Maintenance_ID, 'DELETE', NOW(), USER());
END$$

CREATE TRIGGER trg_incident_ai AFTER INSERT ON INCIDENT FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('INCIDENT', NEW.Incident_ID, 'INSERT', NOW(), USER());
END$$

CREATE TRIGGER trg_incident_au AFTER UPDATE ON INCIDENT FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('INCIDENT', NEW.Incident_ID, 'UPDATE', NOW(), USER());
END$$

CREATE TRIGGER trg_incident_ad AFTER DELETE ON INCIDENT FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('INCIDENT', OLD.Incident_ID, 'DELETE', NOW(), USER());
END$$

CREATE TRIGGER trg_sale_ai AFTER INSERT ON SALE FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('SALE', NEW.Sale_ID, 'INSERT', NOW(), USER());
END$$

CREATE TRIGGER trg_sale_au AFTER UPDATE ON SALE FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('SALE', NEW.Sale_ID, 'UPDATE', NOW(), USER());
END$$

CREATE TRIGGER trg_sale_ad AFTER DELETE ON SALE FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('SALE', OLD.Sale_ID, 'DELETE', NOW(), USER());
END$$

CREATE TRIGGER trg_sale_asset_line_ai AFTER INSERT ON SALE_ASSET_LINE FOR EACH ROW
BEGIN
    -- Close any open project allocation, then mark the asset Sold
    UPDATE PROJECT_ASSET
    SET Removal_Date = (SELECT Sale_Date FROM SALE WHERE Sale_ID = NEW.Sale_ID)
    WHERE Asset_ID = NEW.Asset_ID AND Removal_Date IS NULL;
    UPDATE ASSET SET Status = 'Sold' WHERE Asset_ID = NEW.Asset_ID;
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('SALE_ASSET_LINE', NEW.Sale_Asset_Line_ID, 'INSERT', NOW(), USER());
END$$

CREATE TRIGGER trg_sale_asset_line_au AFTER UPDATE ON SALE_ASSET_LINE FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('SALE_ASSET_LINE', NEW.Sale_Asset_Line_ID, 'UPDATE', NOW(), USER());
END$$

CREATE TRIGGER trg_sale_asset_line_ad AFTER DELETE ON SALE_ASSET_LINE FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('SALE_ASSET_LINE', OLD.Sale_Asset_Line_ID, 'DELETE', NOW(), USER());
END$$

CREATE TRIGGER trg_sale_stock_line_ai AFTER INSERT ON SALE_STOCK_LINE FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('SALE_STOCK_LINE', NEW.Sale_Stock_Line_ID, 'INSERT', NOW(), USER());
END$$

CREATE TRIGGER trg_sale_stock_line_au AFTER UPDATE ON SALE_STOCK_LINE FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('SALE_STOCK_LINE', NEW.Sale_Stock_Line_ID, 'UPDATE', NOW(), USER());
END$$

CREATE TRIGGER trg_sale_stock_line_ad AFTER DELETE ON SALE_STOCK_LINE FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('SALE_STOCK_LINE', OLD.Sale_Stock_Line_ID, 'DELETE', NOW(), USER());
END$$

CREATE TRIGGER trg_asset_disposition_ai AFTER INSERT ON ASSET_DISPOSITION FOR EACH ROW
BEGIN
    -- Close the project allocation; returned items leave QuickGen
    UPDATE PROJECT_ASSET SET Removal_Date = NEW.Disposition_Date
    WHERE Project_Asset_ID = NEW.Project_Asset_ID AND Removal_Date IS NULL;
    IF NEW.Disposition_Type = 'Returned to Owner' THEN
        UPDATE ASSET SET Status = 'Returned to Owner' WHERE Asset_ID = (SELECT Asset_ID FROM PROJECT_ASSET WHERE Project_Asset_ID = NEW.Project_Asset_ID);
    END IF;
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('ASSET_DISPOSITION', NEW.Disposition_ID, 'INSERT', NOW(), USER());
END$$

CREATE TRIGGER trg_asset_disposition_au AFTER UPDATE ON ASSET_DISPOSITION FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('ASSET_DISPOSITION', NEW.Disposition_ID, 'UPDATE', NOW(), USER());
END$$

CREATE TRIGGER trg_asset_disposition_ad AFTER DELETE ON ASSET_DISPOSITION FOR EACH ROW
BEGIN
    INSERT INTO AUDIT_LOG (Table_Name, Record_ID, Action, Action_Time, Database_Username)
    VALUES ('ASSET_DISPOSITION', OLD.Disposition_ID, 'DELETE', NOW(), USER());
END$$

-- =====================================================================
-- 5. STORED PROCEDURES: each task runs as one transaction, so it either
--    fully happens or not at all
-- =====================================================================

-- Issue an asset (found by its tag) to an employee
CREATE PROCEDURE sp_issue_asset(
    IN p_asset_tag VARCHAR(100), IN p_employee_id INT, IN p_user_id INT,
    IN p_issue_date DATE, IN p_due_date DATE)
BEGIN
    DECLARE v_pa INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

    START TRANSACTION;
    SELECT pa.Project_Asset_ID INTO v_pa
    FROM PROJECT_ASSET pa JOIN ASSET a ON a.Asset_ID = pa.Asset_ID
    WHERE a.Asset_Tag = p_asset_tag AND pa.Removal_Date IS NULL;

    IF v_pa IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Allocate the asset to a project before issuing it.';
    END IF;

    INSERT INTO ASSIGNMENT (Project_Asset_ID, Employee_ID, Issued_By_User_ID, Issue_Date, Due_Date)
    VALUES (v_pa, p_employee_id, p_user_id, p_issue_date, p_due_date);
    COMMIT;
END$$

-- Record the return of an asset that is out
CREATE PROCEDURE sp_return_asset(
    IN p_asset_tag VARCHAR(100), IN p_return_date DATE,
    IN p_condition VARCHAR(30), IN p_notes TEXT)
BEGIN
    DECLARE v_asg INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

    START TRANSACTION;
    SELECT asg.Assignment_ID INTO v_asg
    FROM ASSIGNMENT asg
    JOIN PROJECT_ASSET pa ON pa.Project_Asset_ID = asg.Project_Asset_ID
    JOIN ASSET a ON a.Asset_ID = pa.Asset_ID
    WHERE a.Asset_Tag = p_asset_tag AND asg.Return_Date IS NULL;

    IF v_asg IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This asset is not checked out.';
    END IF;

    UPDATE ASSIGNMENT
    SET Return_Date = p_return_date, Return_Condition = p_condition, Return_Notes = p_notes
    WHERE Assignment_ID = v_asg;
    COMMIT;
END$$

-- Move an asset to another room
CREATE PROCEDURE sp_transfer_asset(
    IN p_asset_tag VARCHAR(100), IN p_to_location INT, IN p_user_id INT, IN p_date DATE)
BEGIN
    DECLARE v_asset INT;
    DECLARE v_from INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

    START TRANSACTION;
    SELECT Asset_ID, Location_ID INTO v_asset, v_from FROM ASSET WHERE Asset_Tag = p_asset_tag;
    INSERT INTO TRANSFER (Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date)
    VALUES (v_asset, v_from, p_to_location, p_user_id, p_date);
    COMMIT;
END$$

DELIMITER ;

-- =====================================================================
-- 6. VIEWS
-- =====================================================================

-- One row per asset with everything about it
CREATE VIEW v_asset_overview AS
SELECT a.Asset_Tag, a.Serial_No, it.Item_Name, c.Category_Name,
       a.Status, a.Asset_Condition,
       CONCAT(l.Building, ' - ', l.Room_Name) AS Current_Location,
       p.Project_Name AS Current_Project,
       e.Employee_Name AS Current_Holder,
       ir.Source_Type, prov.Party_Name AS Provider, own.Party_Name AS Owner,
       a.Warranty_Date
FROM ASSET a
JOIN RECEIPT_LINE rl ON rl.Receipt_Line_ID = a.Receipt_Line_ID
JOIN ITEM_RECEIPT ir ON ir.Receipt_ID = rl.Receipt_ID
JOIN PARTY prov      ON prov.Party_ID = ir.Provider_Party_ID
LEFT JOIN PARTY own  ON own.Party_ID = rl.Owner_Party_ID
JOIN ITEM_TYPE it    ON it.Item_Type_ID = rl.Item_Type_ID
JOIN CATEGORY c      ON c.Category_ID = it.Category_ID
JOIN LOCATION l      ON l.Location_ID = a.Location_ID
LEFT JOIN PROJECT_ASSET pa ON pa.Asset_ID = a.Asset_ID AND pa.Removal_Date IS NULL
LEFT JOIN PROJECT p        ON p.Project_ID = pa.Project_ID
LEFT JOIN ASSIGNMENT asg   ON asg.Project_Asset_ID = pa.Project_Asset_ID AND asg.Return_Date IS NULL
LEFT JOIN EMPLOYEE e       ON e.Employee_ID = asg.Employee_ID;

-- Items not returned by their due date
CREATE VIEW v_overdue_assignments AS
SELECT a.Asset_Tag, it.Item_Name, e.Employee_Name, e.Department,
       asg.Issue_Date, asg.Due_Date, DATEDIFF(CURDATE(), asg.Due_Date) AS Days_Overdue
FROM ASSIGNMENT asg
JOIN PROJECT_ASSET pa ON pa.Project_Asset_ID = asg.Project_Asset_ID
JOIN ASSET a          ON a.Asset_ID = pa.Asset_ID
JOIN RECEIPT_LINE rl  ON rl.Receipt_Line_ID = a.Receipt_Line_ID
JOIN ITEM_TYPE it     ON it.Item_Type_ID = rl.Item_Type_ID
JOIN EMPLOYEE e       ON e.Employee_ID = asg.Employee_ID
WHERE asg.Return_Date IS NULL AND asg.Due_Date < CURDATE();

-- Bulk stock available per receipt line
CREATE VIEW v_stock_available AS
SELECT rl.Receipt_Line_ID, it.Item_Name, ir.Source_Type, rl.Quantity_Received,
       fn_available_qty(rl.Receipt_Line_ID) AS Quantity_Available
FROM RECEIPT_LINE rl
JOIN ITEM_TYPE it    ON it.Item_Type_ID = rl.Item_Type_ID
JOIN ITEM_RECEIPT ir ON ir.Receipt_ID = rl.Receipt_ID
WHERE it.Tracking_Method = 'Bulk';

-- Inventory summary by category and status
CREATE VIEW v_inventory_summary AS
SELECT c.Category_Name, a.Status, COUNT(*) AS Asset_Count
FROM ASSET a
JOIN RECEIPT_LINE rl ON rl.Receipt_Line_ID = a.Receipt_Line_ID
JOIN ITEM_TYPE it    ON it.Item_Type_ID = rl.Item_Type_ID
JOIN CATEGORY c      ON c.Category_ID = it.Category_ID
GROUP BY c.Category_Name, a.Status;

-- Warranties ending in the next 90 days
CREATE VIEW v_warranty_expiring AS
SELECT a.Asset_Tag, it.Item_Name, a.Warranty_Date,
       DATEDIFF(a.Warranty_Date, CURDATE()) AS Days_Left
FROM ASSET a
JOIN RECEIPT_LINE rl ON rl.Receipt_Line_ID = a.Receipt_Line_ID
JOIN ITEM_TYPE it    ON it.Item_Type_ID = rl.Item_Type_ID
WHERE a.Warranty_Date BETWEEN CURDATE() AND CURDATE() + INTERVAL 90 DAY
  AND a.Status NOT IN ('Sold', 'Returned to Owner', 'Retired');

-- Total maintenance cost per asset
CREATE VIEW v_maintenance_cost AS
SELECT a.Asset_Tag, it.Item_Name, COUNT(m.Maintenance_ID) AS Repairs, SUM(m.Cost) AS Total_Cost
FROM MAINTENANCE m
JOIN ASSET a         ON a.Asset_ID = m.Asset_ID
JOIN RECEIPT_LINE rl ON rl.Receipt_Line_ID = a.Receipt_Line_ID
JOIN ITEM_TYPE it    ON it.Item_Type_ID = rl.Item_Type_ID
GROUP BY a.Asset_Tag, it.Item_Name;

-- Profit or loss on every sale line
CREATE VIEW v_sales_profit AS
SELECT s.Sale_ID, s.Sale_Date, b.Party_Name AS Buyer, 'Asset' AS Line_Type,
       a.Asset_Tag AS Item, 1 AS Quantity,
       sal.Sale_Price AS Revenue, rl.Unit_Acquisition_Cost AS Cost,
       sal.Sale_Price - rl.Unit_Acquisition_Cost AS Profit
FROM SALE s
JOIN PARTY b            ON b.Party_ID = s.Buyer_Party_ID
JOIN SALE_ASSET_LINE sal ON sal.Sale_ID = s.Sale_ID
JOIN ASSET a            ON a.Asset_ID = sal.Asset_ID
JOIN RECEIPT_LINE rl    ON rl.Receipt_Line_ID = a.Receipt_Line_ID
UNION ALL
SELECT s.Sale_ID, s.Sale_Date, b.Party_Name, 'Stock',
       it.Item_Name, stl.Quantity_Sold,
       stl.Quantity_Sold * stl.Unit_Sale_Price,
       stl.Quantity_Sold * rl.Unit_Acquisition_Cost,
       stl.Quantity_Sold * (stl.Unit_Sale_Price - rl.Unit_Acquisition_Cost)
FROM SALE s
JOIN PARTY b             ON b.Party_ID = s.Buyer_Party_ID
JOIN SALE_STOCK_LINE stl ON stl.Sale_ID = s.Sale_ID
JOIN RECEIPT_LINE rl     ON rl.Receipt_Line_ID = stl.Receipt_Line_ID
JOIN ITEM_TYPE it        ON it.Item_Type_ID = rl.Item_Type_ID;

-- Borrowed or client items still here, with their return date
CREATE VIEW v_borrowed_due_back AS
SELECT a.Asset_Tag, it.Item_Name, own.Party_Name AS Owner, ir.Source_Type,
       rl.Expected_Return_Date, DATEDIFF(rl.Expected_Return_Date, CURDATE()) AS Days_Left
FROM ASSET a
JOIN RECEIPT_LINE rl ON rl.Receipt_Line_ID = a.Receipt_Line_ID
JOIN ITEM_RECEIPT ir ON ir.Receipt_ID = rl.Receipt_ID
JOIN ITEM_TYPE it    ON it.Item_Type_ID = rl.Item_Type_ID
JOIN PARTY own       ON own.Party_ID = rl.Owner_Party_ID
WHERE ir.Source_Type IN ('Borrowed', 'Client Provided')
  AND a.Status NOT IN ('Returned to Owner', 'Sold', 'Retired');

-- Each employee's issue history
CREATE VIEW v_employee_history AS
SELECT e.Employee_Name, a.Asset_Tag, it.Item_Name, p.Project_Name,
       asg.Issue_Date, asg.Due_Date, asg.Return_Date, asg.Return_Condition
FROM ASSIGNMENT asg
JOIN EMPLOYEE e       ON e.Employee_ID = asg.Employee_ID
JOIN PROJECT_ASSET pa ON pa.Project_Asset_ID = asg.Project_Asset_ID
JOIN PROJECT p        ON p.Project_ID = pa.Project_ID
JOIN ASSET a          ON a.Asset_ID = pa.Asset_ID
JOIN RECEIPT_LINE rl  ON rl.Receipt_Line_ID = a.Receipt_Line_ID
JOIN ITEM_TYPE it     ON it.Item_Type_ID = rl.Item_Type_ID;

-- =====================================================================
-- 7. SAMPLE DATA
--    Made-up test data in the same structure as QuickGen's real data.
--    It is inserted in the order things happen, so the triggers above
--    check every row and set each asset's status by themselves.
-- =====================================================================

INSERT INTO CATEGORY (Category_ID, Category_Name, Description) VALUES
(1, 'Laptops',              'Portable computers issued to staff'),
(2, 'Monitors',             'External displays'),
(3, 'Networking',           'Routers, switches and access points'),
(4, 'Cables & Accessories', 'Cables, chargers and small accessories'),
(5, 'Test Equipment',       'Meters and measuring tools'),
(6, 'Embedded Boards',      'Single-board computers for prototypes');

INSERT INTO ITEM_TYPE (Item_Type_ID, Item_Name, Manufacturer, Category_ID, Tracking_Method) VALUES
(1,  'Latitude 5440 Laptop',     'Dell',         1, 'Individual'),
(2,  'EliteBook 840 G10 Laptop', 'HP',           1, 'Individual'),
(3,  'P2422H 24-inch Monitor',   'Dell',         2, 'Individual'),
(4,  'Archer AX55 Router',       'TP-Link',      3, 'Individual'),
(5,  'CBS250 24-port Switch',    'Cisco',        3, 'Individual'),
(6,  'Cat6 Ethernet Cable 3m',   'Generic',      4, 'Bulk'),
(7,  'HDMI Cable 2m',            'Generic',      4, 'Bulk'),
(8,  'Raspberry Pi 5 (8 GB)',    'Raspberry Pi', 6, 'Individual'),
(9,  '117 Digital Multimeter',   'Fluke',        5, 'Individual'),
(10, 'USB-C 65W Charger',        'Anker',        4, 'Bulk');

INSERT INTO LOCATION (Location_ID, Building, Room_Name) VALUES
(1, 'NSTP Block A', 'Store Room'),
(2, 'NSTP Block A', 'Lab 1'),
(3, 'NSTP Block A', 'Lab 2'),
(4, 'NSTP Block B', 'Server Room'),
(5, 'NSTP Block B', 'Meeting Room');

INSERT INTO PARTY (Party_ID, Party_Name, Contact_Person, Contact, Address) VALUES
(1, 'TechZone Traders', 'Imran Saleem',  '051-0000101', 'Blue Area, Islamabad'),
(2, 'Galaxy Computers', 'Faisal Nawaz',  '051-0000102', 'Saddar, Rawalpindi'),
(3, 'NetLink Rentals',  'Kashif Mehmood','051-0000103', 'I-9, Islamabad'),
(4, 'GreenGrid Energy', 'Nadia Hussain', '051-0000104', 'G-11, Islamabad'),
(5, 'MedSoft Pvt Ltd',  'Omar Farooq',   '051-0000105', 'F-8, Islamabad'),
(6, 'AgriSense Labs',   'Rabia Anwar',   '051-0000106', 'NUST H-12, Islamabad');

-- MedSoft is both a client and a supplier: one PARTY row, two roles
INSERT INTO PARTY_ROLE (Party_ID, Role_Type) VALUES
(1, 'Supplier'), (2, 'Supplier'), (3, 'Lending Company'),
(4, 'Client'), (5, 'Client'), (5, 'Supplier'), (6, 'Client');

INSERT INTO EMPLOYEE (Employee_ID, Employee_Name, Department, Email) VALUES
(1, 'Ayesha Khan',  'IT',          'ayesha.khan@quickgen.example'),
(2, 'Bilal Ahmed',  'Operations',  'bilal.ahmed@quickgen.example'),
(3, 'Usman Tariq',  'Store',       'usman.tariq@quickgen.example'),
(4, 'Sana Javed',   'Engineering', 'sana.javed@quickgen.example'),
(5, 'Ali Raza',     'Engineering', 'ali.raza@quickgen.example'),
(6, 'Hira Malik',   'Engineering', 'hira.malik@quickgen.example'),
(7, 'Hamza Iqbal',  'Field Ops',   'hamza.iqbal@quickgen.example'),
(8, 'Zainab Shah',  'QA',          'zainab.shah@quickgen.example');

INSERT INTO ROLE (Role_ID, Role_Name, Description) VALUES
(1, 'Administrator',     'Users, roles, master data and audit log'),
(2, 'Inventory Manager', 'Receipts, allocation, sales, disposition and reports'),
(3, 'Store Officer',     'Daily issue, return, transfer, incident and maintenance entry'),
(4, 'Project Manager',   'Read access to project assets, stock and reports');

-- Passwords are stored only as SHA-256 hashes. Test password: demo123
INSERT INTO USER_ACCOUNT (User_ID, Role_ID, Employee_ID, Username, Password_Hash) VALUES
(1, 1, 1, 'ayesha.admin', SHA2('demo123', 256)),
(2, 2, 2, 'bilal.inv',    SHA2('demo123', 256)),
(3, 3, 3, 'usman.store',  SHA2('demo123', 256)),
(4, 4, 4, 'sana.pm',      SHA2('demo123', 256));

INSERT INTO PROJECT (Project_ID, Project_Name, Client_ID, Start_Date, Expected_End_Date, Status) VALUES
(1, 'Solar Plant Monitoring',   4, '2026-09-01', '2027-03-31', 'Ongoing'),
(2, 'Hospital Network Upgrade', 5, '2026-10-01', '2027-01-31', 'Ongoing'),
(3, 'Smart Irrigation Pilot',   6, '2027-01-05', '2027-06-30', 'Planned');

-- ---------- Receiving ----------

INSERT INTO ITEM_RECEIPT (Receipt_ID, Provider_Party_ID, Source_Type, Receipt_Date, Remarks) VALUES
(1, 1, 'Purchased',       '2026-09-02', 'Laptops and monitors for the solar project'),
(2, 2, 'Purchased',       '2026-09-15', 'HP laptops, multimeter and Raspberry Pis'),
(3, 3, 'Borrowed',        '2026-10-03', 'Routers on loan for the hospital rollout'),
(4, 5, 'Client Provided', '2026-10-05', 'Switch supplied by the client'),
(5, 1, 'Purchased',       '2026-10-10', 'Bulk cables');

INSERT INTO RECEIPT_LINE (Receipt_Line_ID, Receipt_ID, Item_Type_ID, Intended_Project_ID, Quantity_Received,
                          Unit_Acquisition_Cost, Owner_Party_ID, Expected_Return_Date, Resale_Allowed) VALUES
(1, 1, 1, 1,    4,   285000.00, NULL, NULL,         TRUE),
(2, 1, 3, 1,    3,    52000.00, NULL, NULL,         TRUE),
(3, 2, 2, 2,    2,   310000.00, NULL, NULL,         TRUE),
(4, 2, 9, NULL, 1,    68000.00, NULL, NULL,         FALSE),
(5, 3, 4, 2,    2,        0.00, 3,    '2027-01-15', FALSE),
(6, 4, 5, 2,    1,        0.00, 5,    '2027-01-31', FALSE),
(7, 5, 6, NULL, 200,    350.00, NULL, NULL,         TRUE),
(8, 5, 7, NULL, 50,     900.00, NULL, NULL,         TRUE),
(9, 2, 8, 1,    3,    24000.00, NULL, NULL,         FALSE);

-- Every individual unit becomes an asset in the Store Room, status Available
INSERT INTO ASSET (Asset_ID, Asset_Tag, Serial_No, Receipt_Line_ID, Location_ID, Warranty_Date, Asset_Condition) VALUES
(1,  'QG-LT-001', 'DL5440-7H2K91', 1, 1, '2027-09-02', 'New'),
(2,  'QG-LT-002', 'DL5440-7H2K92', 1, 1, '2027-09-02', 'New'),
(3,  'QG-LT-003', 'DL5440-7H2K93', 1, 1, '2027-09-02', 'New'),
(4,  'QG-LT-004', 'DL5440-7H2K94', 1, 1, '2027-09-02', 'New'),
(5,  'QG-MN-001', 'P2422H-CN0451', 2, 1, '2027-02-15', 'New'),
(6,  'QG-MN-002', 'P2422H-CN0452', 2, 1, '2027-02-15', 'New'),
(7,  'QG-MN-003', 'P2422H-CN0453', 2, 1, '2027-09-02', 'New'),
(8,  'QG-LT-005', 'HP840-5CG3301', 3, 1, '2027-09-15', 'New'),
(9,  'QG-LT-006', 'HP840-5CG3302', 3, 1, '2027-09-15', 'New'),
(10, 'QG-TE-001', 'FL117-4471209', 4, 1, '2026-12-30', 'New'),
(11, 'QG-NW-001', 'AX55-22A10871', 5, 1, NULL,         'Good'),
(12, 'QG-NW-002', 'AX55-22A10872', 5, 1, NULL,         'Good'),
(13, 'QG-NW-003', 'CBS250-FOC771', 6, 1, NULL,         'Good'),
(14, 'QG-EB-001', NULL,            9, 1, '2027-09-15', 'New'),
(15, 'QG-EB-002', NULL,            9, 1, '2027-09-15', 'New'),
(16, 'QG-EB-003', NULL,            9, 1, '2027-09-15', 'New');

-- ---------- Projects (asset status becomes Assigned) ----------

INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(1,  1, 1,  '2026-09-05', 'Site engineer laptop'),
(2,  1, 2,  '2026-09-05', 'Data analysis laptop'),
(3,  1, 5,  '2026-09-05', 'Dashboard display'),
(4,  1, 14, '2026-09-20', 'Sensor gateway prototype'),
(5,  1, 15, '2026-09-20', 'Sensor gateway prototype'),
(6,  2, 8,  '2026-10-02', 'Network engineer laptop'),
(7,  2, 11, '2026-10-04', 'Ward A wireless'),
(8,  2, 12, '2026-10-04', 'Ward B wireless'),
(9,  2, 13, '2026-10-06', 'Core switch'),
(10, 2, 3,  '2026-10-02', 'Testing laptop');

-- ---------- Issue to employees (status becomes Checked Out) ----------

INSERT INTO ASSIGNMENT (Assignment_ID, Project_Asset_ID, Employee_ID, Issued_By_User_ID, Issue_Date, Due_Date) VALUES
(1, 1,  5, 3, '2026-09-06', '2026-11-30'),
(2, 2,  6, 3, '2026-09-06', '2026-12-20'),
(3, 6,  7, 3, '2026-10-03', '2026-11-25'),
(4, 10, 8, 3, '2026-10-03', '2026-11-15'),
(5, 5,  6, 3, '2026-09-21', '2026-10-31');

-- ---------- Moves (location updates by trigger) ----------

INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(1, 1,  1, 3, 3, '2026-09-10'),
(2, 14, 1, 2, 3, '2026-09-22'),
(3, 13, 1, 4, 3, '2026-10-07');

-- ---------- A lost Raspberry Pi: the last holder is filled in by the trigger ----------

INSERT INTO INCIDENT (Incident_ID, Asset_ID, Reported_By_User_ID, Incident_Type, Incident_Date, Description) VALUES
(1, 15, 3, 'Lost', '2026-10-28', 'Not found after the site visit to the solar plant.');
UPDATE ASSIGNMENT SET Return_Date = '2026-10-28', Return_Condition = 'Lost',
       Return_Notes = 'Closed after incident 1' WHERE Assignment_ID = 5;
UPDATE PROJECT_ASSET SET Removal_Date = '2026-10-28' WHERE Project_Asset_ID = 5;
UPDATE ASSET SET Status = 'Retired' WHERE Asset_ID = 15;

-- ---------- Returns ----------

-- Laptop QG-LT-003 comes back damaged -> Under Maintenance, then repaired
UPDATE ASSIGNMENT SET Return_Date = '2026-11-14', Return_Condition = 'Damaged',
       Return_Notes = 'Cracked screen' WHERE Assignment_ID = 4;
INSERT INTO INCIDENT (Incident_ID, Asset_ID, Reported_By_User_ID, Last_Holder_Employee_ID, Incident_Type, Incident_Date, Description) VALUES
(2, 3, 3, 8, 'Damage', '2026-11-14', 'Screen cracked during field testing.');
INSERT INTO MAINTENANCE (Maintenance_ID, Asset_ID, Recorded_By_User_ID, Repair_Date, Cost, Notes, Status) VALUES
(1, 3, 3, '2026-11-16', 6000.00, 'Screen replaced', 'Open');
UPDATE MAINTENANCE SET Status = 'Completed' WHERE Maintenance_ID = 1;

-- Laptop QG-LT-001 comes back in good condition
UPDATE ASSIGNMENT SET Return_Date = '2026-11-28', Return_Condition = 'Good' WHERE Assignment_ID = 1;

-- Multimeter calibrated (already finished, so no status change)
INSERT INTO MAINTENANCE (Maintenance_ID, Asset_ID, Recorded_By_User_ID, Repair_Date, Cost, Notes, Status) VALUES
(2, 10, 3, '2026-11-02', 2500.00, 'Annual calibration', 'Completed');

-- Monitor QG-MN-001 no longer needed on the solar project
UPDATE PROJECT_ASSET SET Removal_Date = '2026-11-30' WHERE Project_Asset_ID = 3;

-- ---------- Bulk stock ----------

INSERT INTO PROJECT_STOCK (Project_Stock_ID, Project_ID, Receipt_Line_ID, Allocation_Date, Purpose) VALUES
(1, 1, 7, '2026-10-12', 'Sensor wiring'),
(2, 2, 7, '2026-10-15', 'Ward network cabling'),
(3, 2, 8, '2026-10-15', 'Nurse station displays');

INSERT INTO STOCK_MOVEMENT (Movement_ID, Receipt_Line_ID, Project_Stock_ID, Movement_Type, Quantity, Movement_Date, Notes) VALUES
(1, 7, 1,    'Allocated',      40, '2026-10-12', NULL),
(2, 7, 2,    'Allocated',      80, '2026-10-15', NULL),
(3, 8, 3,    'Allocated',      10, '2026-10-15', NULL),
(4, 7, 2,    'Released',       10, '2026-11-20', 'Unused cables sent back to store'),
(5, 7, NULL, 'Adjustment Out',  2, '2026-11-22', 'Damaged in store');

-- ---------- Sales ----------

INSERT INTO SALE (Sale_ID, Buyer_Party_ID, Project_ID, Sale_Date, Remarks) VALUES
(1, 6, NULL, '2026-11-25', 'Surplus laptop and cables');
INSERT INTO SALE_ASSET_LINE (Sale_Asset_Line_ID, Sale_ID, Asset_ID, Sale_Price) VALUES
(1, 1, 9, 295000.00);
INSERT INTO SALE_STOCK_LINE (Sale_Stock_Line_ID, Sale_ID, Receipt_Line_ID, Quantity_Sold, Unit_Sale_Price) VALUES
(1, 1, 7, 30, 500.00);

-- ---------- Disposition: a borrowed router goes back to NetLink ----------

INSERT INTO ASSET_DISPOSITION (Disposition_ID, Project_Asset_ID, Recipient_Party_ID, Disposition_Type, Disposition_Date, Remarks) VALUES
(1, 8, 3, 'Returned to Owner', '2026-12-01', 'Ward B moved to the hospital''s own router');

-- =====================================================================
-- 7b. MORE SAMPLE DATA (about 60 more assets, 5 more projects)
--     Same rules: inserted in the order things happen, so every row is
--     checked by the triggers and written to the audit log.
-- =====================================================================
INSERT INTO CATEGORY (Category_ID, Category_Name, Description) VALUES
(7, 'Storage', 'External drives and SSDs'),
(8, 'Power', 'UPS units and power backup');
INSERT INTO ITEM_TYPE (Item_Type_ID, Item_Name, Manufacturer, Category_ID, Tracking_Method) VALUES
(11, 'ThinkPad E14 Gen 5 Laptop', 'Lenovo', 1, 'Individual'),
(12, 'U2723QE 27-inch Monitor', 'Dell', 2, 'Individual'),
(13, 'EAP670 Wi-Fi Access Point', 'TP-Link', 3, 'Individual'),
(14, 'T7 1TB Portable SSD', 'Samsung', 7, 'Individual'),
(15, 'Back-UPS 1100VA', 'APC', 8, 'Individual'),
(16, 'USB-C to HDMI Adapter', 'Ugreen', 4, 'Bulk'),
(17, 'Arduino Uno R4 Board', 'Arduino', 6, 'Individual');
INSERT INTO LOCATION (Location_ID, Building, Room_Name) VALUES
(6, 'NSTP Block B', 'Lab 3'),
(7, 'NSTP Block B', 'Store Room 2'),
(8, 'CityCare Hospital', 'IT Room');
INSERT INTO PARTY (Party_ID, Party_Name, Contact_Person, Contact, Address) VALUES
(7, 'Prime IT Solutions', 'Adeel Butt', '051-0000107', 'Blue Area, Islamabad'),
(8, 'RentTech Pakistan', 'Shahid Iqbal', '051-0000108', 'I-10, Islamabad'),
(9, 'CityCare Hospital', 'Dr. Amna Rauf', '051-0000109', 'G-8, Islamabad'),
(10, 'EduNet Schools', 'Saima Khalid', '051-0000110', 'F-10, Islamabad'),
(11, 'Metro Logistics', 'Jawad Hassan', '051-0000111', 'I-9, Islamabad'),
(12, 'Zenith Electronics', 'Naveed Anjum', '051-0000112', 'Saddar, Rawalpindi');
INSERT INTO PARTY_ROLE (Party_ID, Role_Type) VALUES
(7, 'Supplier'),
(8, 'Lending Company'),
(9, 'Client'),
(10, 'Client'),
(11, 'Client'),
(12, 'Supplier');
INSERT INTO EMPLOYEE (Employee_ID, Employee_Name, Department, Email) VALUES
(9, 'Faisal Mehmood', 'Store', 'faisal.mehmood@quickgen.example'),
(10, 'Kamran Akhtar', 'Engineering', 'kamran.akhtar@quickgen.example'),
(11, 'Rabia Saeed', 'Field Ops', 'rabia.saeed@quickgen.example'),
(12, 'Danish Ali', 'Engineering', 'danish.ali@quickgen.example'),
(13, 'Maham Tariq', 'Engineering', 'maham.tariq@quickgen.example'),
(14, 'Saad Khan', 'IT', 'saad.khan@quickgen.example'),
(15, 'Areeba Noor', 'Engineering', 'areeba.noor@quickgen.example'),
(16, 'Hassan Javed', 'Field Ops', 'hassan.javed@quickgen.example'),
(17, 'Iqra Siddiqui', 'QA', 'iqra.siddiqui@quickgen.example'),
(18, 'Owais Qureshi', 'Engineering', 'owais.qureshi@quickgen.example'),
(19, 'Laiba Aslam', 'Field Ops', 'laiba.aslam@quickgen.example'),
(20, 'Taimoor Shah', 'IT', 'taimoor.shah@quickgen.example');
-- A second store officer, and one account that has been switched off
INSERT INTO USER_ACCOUNT (User_ID, Role_ID, Employee_ID, Username, Password_Hash, Is_Active) VALUES
(5, 3, 9, 'faisal.store', SHA2('demo123', 256), TRUE),
(6, 3, 14, 'saad.old', SHA2('demo123', 256), FALSE);
INSERT INTO PROJECT (Project_ID, Project_Name, Client_ID, Start_Date, Expected_End_Date, Status) VALUES
(4, 'Clinic Wi-Fi Rollout', 9, '2026-07-01', '2026-10-31', 'Ongoing'),
(5, 'School Computer Labs', 10, '2026-08-15', '2027-02-28', 'Ongoing'),
(6, 'Fleet Tracking Pilot', 11, '2026-11-01', '2027-04-30', 'Ongoing'),
(7, 'Warehouse Network', 11, '2027-01-15', '2027-05-31', 'Planned'),
(8, 'Smart Meter Study', 4, '2026-09-15', '2027-03-31', 'On Hold');
-- ---------- Receiving ----------
INSERT INTO ITEM_RECEIPT (Receipt_ID, Provider_Party_ID, Source_Type, Receipt_Date, Remarks) VALUES
(6, 7, 'Purchased', '2026-06-20', 'Laptops and monitors for the clinic and school projects');
INSERT INTO RECEIPT_LINE (Receipt_Line_ID, Receipt_ID, Item_Type_ID, Intended_Project_ID, Quantity_Received, Unit_Acquisition_Cost, Owner_Party_ID, Expected_Return_Date, Resale_Allowed) VALUES
(10, 6, 11, 4, 8, 245000, NULL, NULL, TRUE),
(11, 6, 12, 5, 6, 95000, NULL, NULL, TRUE);
INSERT INTO ASSET (Asset_ID, Asset_Tag, Serial_No, Receipt_Line_ID, Location_ID, Warranty_Date, Asset_Condition) VALUES
(17, 'QG-LT-007', 'SN-LT007-017', 10, 1, '2027-06-20', 'New'),
(18, 'QG-LT-008', 'SN-LT008-018', 10, 1, '2027-06-20', 'New'),
(19, 'QG-LT-009', 'SN-LT009-019', 10, 1, '2027-06-20', 'New'),
(20, 'QG-LT-010', 'SN-LT010-020', 10, 1, '2027-06-20', 'New'),
(21, 'QG-LT-011', 'SN-LT011-021', 10, 1, '2027-06-20', 'New'),
(22, 'QG-LT-012', 'SN-LT012-022', 10, 1, '2027-06-20', 'New'),
(23, 'QG-LT-013', 'SN-LT013-023', 10, 1, '2027-06-20', 'New'),
(24, 'QG-LT-014', 'SN-LT014-024', 10, 1, '2027-06-20', 'New'),
(25, 'QG-MN-004', 'SN-MN004-025', 11, 1, '2027-06-20', 'New'),
(26, 'QG-MN-005', 'SN-MN005-026', 11, 1, '2027-06-20', 'New'),
(27, 'QG-MN-006', 'SN-MN006-027', 11, 1, '2027-06-20', 'New'),
(28, 'QG-MN-007', 'SN-MN007-028', 11, 1, '2027-06-20', 'New'),
(29, 'QG-MN-008', 'SN-MN008-029', 11, 1, '2027-06-20', 'New'),
(30, 'QG-MN-009', 'SN-MN009-030', 11, 1, '2027-06-20', 'New');
INSERT INTO ITEM_RECEIPT (Receipt_ID, Provider_Party_ID, Source_Type, Receipt_Date, Remarks) VALUES
(7, 8, 'Borrowed', '2026-07-02', 'Access points on loan for the clinic Wi-Fi');
INSERT INTO RECEIPT_LINE (Receipt_Line_ID, Receipt_ID, Item_Type_ID, Intended_Project_ID, Quantity_Received, Unit_Acquisition_Cost, Owner_Party_ID, Expected_Return_Date, Resale_Allowed) VALUES
(12, 7, 13, 4, 6, 0, 8, '2026-11-15', FALSE);
INSERT INTO ASSET (Asset_ID, Asset_Tag, Serial_No, Receipt_Line_ID, Location_ID, Warranty_Date, Asset_Condition) VALUES
(31, 'QG-NW-004', 'SN-NW004-031', 12, 1, NULL, 'Good'),
(32, 'QG-NW-005', 'SN-NW005-032', 12, 1, NULL, 'Good'),
(33, 'QG-NW-006', 'SN-NW006-033', 12, 1, NULL, 'Good'),
(34, 'QG-NW-007', 'SN-NW007-034', 12, 1, NULL, 'Good'),
(35, 'QG-NW-008', 'SN-NW008-035', 12, 1, NULL, 'Good'),
(36, 'QG-NW-009', 'SN-NW009-036', 12, 1, NULL, 'Good');
INSERT INTO ITEM_RECEIPT (Receipt_ID, Provider_Party_ID, Source_Type, Receipt_Date, Remarks) VALUES
(8, 9, 'Client Provided', '2026-07-05', 'Switches supplied by CityCare');
INSERT INTO RECEIPT_LINE (Receipt_Line_ID, Receipt_ID, Item_Type_ID, Intended_Project_ID, Quantity_Received, Unit_Acquisition_Cost, Owner_Party_ID, Expected_Return_Date, Resale_Allowed) VALUES
(13, 8, 5, 4, 2, 0, 9, '2026-11-30', FALSE);
INSERT INTO ASSET (Asset_ID, Asset_Tag, Serial_No, Receipt_Line_ID, Location_ID, Warranty_Date, Asset_Condition) VALUES
(37, 'QG-NW-010', 'SN-NW010-037', 13, 1, NULL, 'Good'),
(38, 'QG-NW-011', 'SN-NW011-038', 13, 1, NULL, 'Good');
INSERT INTO ITEM_RECEIPT (Receipt_ID, Provider_Party_ID, Source_Type, Receipt_Date, Remarks) VALUES
(9, 12, 'Purchased', '2026-08-10', 'UPS units, adapters and Arduino boards');
INSERT INTO RECEIPT_LINE (Receipt_Line_ID, Receipt_ID, Item_Type_ID, Intended_Project_ID, Quantity_Received, Unit_Acquisition_Cost, Owner_Party_ID, Expected_Return_Date, Resale_Allowed) VALUES
(14, 9, 15, 5, 4, 38000, NULL, NULL, FALSE),
(15, 9, 16, NULL, 60, 1200, NULL, NULL, TRUE),
(16, 9, 17, 6, 10, 6500, NULL, NULL, FALSE);
INSERT INTO ASSET (Asset_ID, Asset_Tag, Serial_No, Receipt_Line_ID, Location_ID, Warranty_Date, Asset_Condition) VALUES
(39, 'QG-PW-001', 'SN-PW001-039', 14, 1, '2027-02-10', 'New'),
(40, 'QG-PW-002', 'SN-PW002-040', 14, 1, '2027-02-10', 'New'),
(41, 'QG-PW-003', 'SN-PW003-041', 14, 1, '2027-02-10', 'New'),
(42, 'QG-PW-004', 'SN-PW004-042', 14, 1, '2027-02-10', 'New'),
(43, 'QG-EB-004', 'SN-EB004-043', 16, 1, '2027-08-10', 'New'),
(44, 'QG-EB-005', 'SN-EB005-044', 16, 1, '2027-08-10', 'New'),
(45, 'QG-EB-006', 'SN-EB006-045', 16, 1, '2027-08-10', 'New'),
(46, 'QG-EB-007', 'SN-EB007-046', 16, 1, '2027-08-10', 'New'),
(47, 'QG-EB-008', 'SN-EB008-047', 16, 1, '2027-08-10', 'New'),
(48, 'QG-EB-009', 'SN-EB009-048', 16, 1, '2027-08-10', 'New'),
(49, 'QG-EB-010', 'SN-EB010-049', 16, 1, '2027-08-10', 'New'),
(50, 'QG-EB-011', 'SN-EB011-050', 16, 1, '2027-08-10', 'New'),
(51, 'QG-EB-012', 'SN-EB012-051', 16, 1, '2027-08-10', 'New'),
(52, 'QG-EB-013', 'SN-EB013-052', 16, 1, '2027-08-10', 'New');
INSERT INTO ITEM_RECEIPT (Receipt_ID, Provider_Party_ID, Source_Type, Receipt_Date, Remarks) VALUES
(10, 1, 'Purchased', '2026-08-12', 'Laptops for the school computer labs');
INSERT INTO RECEIPT_LINE (Receipt_Line_ID, Receipt_ID, Item_Type_ID, Intended_Project_ID, Quantity_Received, Unit_Acquisition_Cost, Owner_Party_ID, Expected_Return_Date, Resale_Allowed) VALUES
(17, 10, 1, 5, 10, 290000, NULL, NULL, TRUE);
INSERT INTO ASSET (Asset_ID, Asset_Tag, Serial_No, Receipt_Line_ID, Location_ID, Warranty_Date, Asset_Condition) VALUES
(53, 'QG-LT-015', 'SN-LT015-053', 17, 1, '2027-08-12', 'New'),
(54, 'QG-LT-016', 'SN-LT016-054', 17, 1, '2027-08-12', 'New'),
(55, 'QG-LT-017', 'SN-LT017-055', 17, 1, '2027-08-12', 'New'),
(56, 'QG-LT-018', 'SN-LT018-056', 17, 1, '2027-08-12', 'New'),
(57, 'QG-LT-019', 'SN-LT019-057', 17, 1, '2027-08-12', 'New'),
(58, 'QG-LT-020', 'SN-LT020-058', 17, 1, '2027-08-12', 'New'),
(59, 'QG-LT-021', 'SN-LT021-059', 17, 1, '2027-08-12', 'New'),
(60, 'QG-LT-022', 'SN-LT022-060', 17, 1, '2027-08-12', 'New'),
(61, 'QG-LT-023', 'SN-LT023-061', 17, 1, '2027-08-12', 'New'),
(62, 'QG-LT-024', 'SN-LT024-062', 17, 1, '2027-08-12', 'New');
INSERT INTO ITEM_RECEIPT (Receipt_ID, Provider_Party_ID, Source_Type, Receipt_Date, Remarks) VALUES
(11, 10, 'Client Provided', '2026-08-20', 'Monitors supplied by EduNet for its labs');
INSERT INTO RECEIPT_LINE (Receipt_Line_ID, Receipt_ID, Item_Type_ID, Intended_Project_ID, Quantity_Received, Unit_Acquisition_Cost, Owner_Party_ID, Expected_Return_Date, Resale_Allowed) VALUES
(18, 11, 3, 5, 4, 0, 10, '2027-03-15', FALSE);
INSERT INTO ASSET (Asset_ID, Asset_Tag, Serial_No, Receipt_Line_ID, Location_ID, Warranty_Date, Asset_Condition) VALUES
(63, 'QG-MN-010', 'SN-MN010-063', 18, 1, NULL, 'Good'),
(64, 'QG-MN-011', 'SN-MN011-064', 18, 1, NULL, 'Good'),
(65, 'QG-MN-012', 'SN-MN012-065', 18, 1, NULL, 'Good'),
(66, 'QG-MN-013', 'SN-MN013-066', 18, 1, NULL, 'Good');
INSERT INTO ITEM_RECEIPT (Receipt_ID, Provider_Party_ID, Source_Type, Receipt_Date, Remarks) VALUES
(12, 2, 'Purchased', '2026-10-20', 'Portable SSDs and a second batch of cables');
INSERT INTO RECEIPT_LINE (Receipt_Line_ID, Receipt_ID, Item_Type_ID, Intended_Project_ID, Quantity_Received, Unit_Acquisition_Cost, Owner_Party_ID, Expected_Return_Date, Resale_Allowed) VALUES
(19, 12, 14, NULL, 6, 18000, NULL, NULL, TRUE),
(20, 12, 6, NULL, 150, 340, NULL, NULL, TRUE);
INSERT INTO ASSET (Asset_ID, Asset_Tag, Serial_No, Receipt_Line_ID, Location_ID, Warranty_Date, Asset_Condition) VALUES
(67, 'QG-SD-001', 'SN-SD001-067', 19, 1, '2027-10-20', 'New'),
(68, 'QG-SD-002', 'SN-SD002-068', 19, 1, '2027-10-20', 'New'),
(69, 'QG-SD-003', 'SN-SD003-069', 19, 1, '2027-10-20', 'New'),
(70, 'QG-SD-004', 'SN-SD004-070', 19, 1, '2027-10-20', 'New'),
(71, 'QG-SD-005', 'SN-SD005-071', 19, 1, '2027-10-20', 'New'),
(72, 'QG-SD-006', 'SN-SD006-072', 19, 1, '2027-10-20', 'New');
INSERT INTO ITEM_RECEIPT (Receipt_ID, Provider_Party_ID, Source_Type, Receipt_Date, Remarks) VALUES
(13, 8, 'Borrowed', '2026-11-05', 'Routers on loan for the fleet tracking pilot');
INSERT INTO RECEIPT_LINE (Receipt_Line_ID, Receipt_ID, Item_Type_ID, Intended_Project_ID, Quantity_Received, Unit_Acquisition_Cost, Owner_Party_ID, Expected_Return_Date, Resale_Allowed) VALUES
(21, 13, 4, 6, 3, 0, 8, '2027-02-05', FALSE);
INSERT INTO ASSET (Asset_ID, Asset_Tag, Serial_No, Receipt_Line_ID, Location_ID, Warranty_Date, Asset_Condition) VALUES
(73, 'QG-NW-012', 'SN-NW012-073', 21, 1, NULL, 'Good'),
(74, 'QG-NW-013', 'SN-NW013-074', 21, 1, NULL, 'Good'),
(75, 'QG-NW-014', 'SN-NW014-075', 21, 1, NULL, 'Good');
-- Monitor QG-MN-009 has a short warranty, so it shows in the warranty report
UPDATE ASSET SET Warranty_Date = '2027-01-20' WHERE Asset_Tag = 'QG-MN-009';
-- ---------- Clinic Wi-Fi Rollout (CityCare), July to October: now completed ----------
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(11, 4, 17, '2026-07-03', 'Site engineer laptop');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(12, 4, 18, '2026-07-03', 'Site engineer laptop');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(13, 4, 31, '2026-07-03', 'Ward access point');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(14, 4, 32, '2026-07-03', 'Ward access point');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(15, 4, 33, '2026-07-03', 'Ward access point');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(16, 4, 34, '2026-07-03', 'Ward access point');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(17, 4, 35, '2026-07-03', 'Ward access point');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(18, 4, 36, '2026-07-03', 'Ward access point');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(19, 4, 37, '2026-07-06', 'Core switch');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(20, 4, 38, '2026-07-06', 'Core switch');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(4, 31, 1, 8, 3, '2026-07-08');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(5, 32, 1, 8, 3, '2026-07-08');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(6, 33, 1, 8, 3, '2026-07-08');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(7, 34, 1, 8, 3, '2026-07-08');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(8, 35, 1, 8, 3, '2026-07-08');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(9, 37, 1, 8, 3, '2026-07-08');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(10, 38, 1, 8, 3, '2026-07-08');
INSERT INTO ASSIGNMENT (Assignment_ID, Project_Asset_ID, Employee_ID, Issued_By_User_ID, Issue_Date, Due_Date) VALUES
(6, 11, 10, 3, '2026-07-04', '2026-10-25');
INSERT INTO ASSIGNMENT (Assignment_ID, Project_Asset_ID, Employee_ID, Issued_By_User_ID, Issue_Date, Due_Date) VALUES
(7, 12, 11, 3, '2026-07-04', '2026-10-25');
INSERT INTO ASSIGNMENT (Assignment_ID, Project_Asset_ID, Employee_ID, Issued_By_User_ID, Issue_Date, Due_Date) VALUES
(8, 18, 11, 3, '2026-07-05', '2026-07-31');
INSERT INTO INCIDENT (Incident_ID, Asset_ID, Reported_By_User_ID, Incident_Type, Incident_Date, Description) VALUES
(3, 36, 3, 'Lost', '2026-07-28', 'Access point missing after the ward B install.');
UPDATE ASSIGNMENT SET Return_Date = '2026-07-28', Return_Condition = 'Lost', Return_Notes = 'Closed after incident 3' WHERE Assignment_ID = 8;
UPDATE PROJECT_ASSET SET Removal_Date = '2026-07-28' WHERE Project_Asset_ID = 18;
UPDATE ASSET SET Status = 'Retired' WHERE Asset_ID = 36;
INSERT INTO MAINTENANCE (Maintenance_ID, Asset_ID, Recorded_By_User_ID, Repair_Date, Cost, Notes, Status) VALUES
(3, 31, 3, '2026-08-30', 0, 'Firmware update', 'Completed');
UPDATE ASSIGNMENT SET Return_Date = '2026-10-20', Return_Condition = 'Good', Return_Notes = NULL WHERE Assignment_ID = 6;
UPDATE ASSIGNMENT SET Return_Date = '2026-10-22', Return_Condition = 'Fair', Return_Notes = 'Battery weak' WHERE Assignment_ID = 7;
UPDATE PROJECT_ASSET SET Removal_Date = '2026-10-25' WHERE Project_Asset_ID = 11;
UPDATE PROJECT_ASSET SET Removal_Date = '2026-10-25' WHERE Project_Asset_ID = 12;
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(11, 31, 8, 1, 3, '2026-10-26');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(12, 32, 8, 1, 3, '2026-10-26');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(13, 33, 8, 1, 3, '2026-10-26');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(14, 34, 8, 1, 3, '2026-10-26');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(15, 35, 8, 1, 3, '2026-10-26');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(16, 37, 8, 1, 3, '2026-10-26');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(17, 38, 8, 1, 3, '2026-10-26');
INSERT INTO ASSET_DISPOSITION (Disposition_ID, Project_Asset_ID, Recipient_Party_ID, Disposition_Type, Disposition_Date, Remarks) VALUES
(2, 13, 8, 'Returned to Owner', '2026-10-28', 'Loan ended with the project');
INSERT INTO ASSET_DISPOSITION (Disposition_ID, Project_Asset_ID, Recipient_Party_ID, Disposition_Type, Disposition_Date, Remarks) VALUES
(3, 14, 8, 'Returned to Owner', '2026-10-28', 'Loan ended with the project');
INSERT INTO ASSET_DISPOSITION (Disposition_ID, Project_Asset_ID, Recipient_Party_ID, Disposition_Type, Disposition_Date, Remarks) VALUES
(4, 15, 8, 'Returned to Owner', '2026-10-28', 'Loan ended with the project');
INSERT INTO ASSET_DISPOSITION (Disposition_ID, Project_Asset_ID, Recipient_Party_ID, Disposition_Type, Disposition_Date, Remarks) VALUES
(5, 16, 8, 'Returned to Owner', '2026-10-28', 'Loan ended with the project');
INSERT INTO ASSET_DISPOSITION (Disposition_ID, Project_Asset_ID, Recipient_Party_ID, Disposition_Type, Disposition_Date, Remarks) VALUES
(6, 17, 8, 'Returned to Owner', '2026-10-28', 'Loan ended with the project');
INSERT INTO ASSET_DISPOSITION (Disposition_ID, Project_Asset_ID, Recipient_Party_ID, Disposition_Type, Disposition_Date, Remarks) VALUES
(7, 19, 9, 'Returned to Owner', '2026-10-28', 'Given back to the client');
INSERT INTO ASSET_DISPOSITION (Disposition_ID, Project_Asset_ID, Recipient_Party_ID, Disposition_Type, Disposition_Date, Remarks) VALUES
(8, 20, 9, 'Returned to Owner', '2026-10-28', 'Given back to the client');
UPDATE PROJECT SET Status = 'Completed', Actual_End_Date = '2026-10-25' WHERE Project_ID = 4;
-- ---------- School Computer Labs (EduNet), from August ----------
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(21, 5, 19, '2026-08-25', 'Student lab laptop');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(22, 5, 20, '2026-08-25', 'Student lab laptop');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(23, 5, 21, '2026-08-25', 'Student lab laptop');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(24, 5, 53, '2026-08-25', 'Student lab laptop');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(25, 5, 54, '2026-08-25', 'Student lab laptop');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(26, 5, 55, '2026-08-25', 'Student lab laptop');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(27, 5, 56, '2026-08-25', 'Student lab laptop');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(28, 5, 57, '2026-08-25', 'Student lab laptop');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(29, 5, 58, '2026-08-25', 'Student lab laptop');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(30, 5, 25, '2026-08-25', 'Student lab display');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(31, 5, 26, '2026-08-25', 'Student lab display');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(32, 5, 27, '2026-08-25', 'Student lab display');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(33, 5, 63, '2026-08-25', 'Student lab display');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(34, 5, 64, '2026-08-25', 'Student lab display');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(35, 5, 65, '2026-08-25', 'Student lab display');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(36, 5, 66, '2026-08-25', 'Student lab display');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(37, 5, 39, '2026-08-25', 'Lab power backup');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(38, 5, 40, '2026-08-25', 'Lab power backup');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(18, 19, 1, 6, 5, '2026-08-26');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(19, 20, 1, 6, 5, '2026-08-26');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(20, 21, 1, 6, 5, '2026-08-26');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(21, 53, 1, 6, 5, '2026-08-26');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(22, 54, 1, 6, 5, '2026-08-26');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(23, 55, 1, 6, 5, '2026-08-26');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(24, 56, 1, 6, 5, '2026-08-26');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(25, 57, 1, 6, 5, '2026-08-26');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(26, 58, 1, 6, 5, '2026-08-26');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(27, 25, 1, 6, 5, '2026-08-26');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(28, 26, 1, 6, 5, '2026-08-26');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(29, 27, 1, 6, 5, '2026-08-26');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(30, 63, 1, 6, 5, '2026-08-26');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(31, 64, 1, 6, 5, '2026-08-26');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(32, 65, 1, 6, 5, '2026-08-26');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(33, 66, 1, 6, 5, '2026-08-26');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(34, 39, 1, 6, 5, '2026-08-26');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(35, 40, 1, 6, 5, '2026-08-26');
INSERT INTO ASSIGNMENT (Assignment_ID, Project_Asset_ID, Employee_ID, Issued_By_User_ID, Issue_Date, Due_Date) VALUES
(9, 21, 13, 5, '2026-08-27', '2026-11-30');
INSERT INTO ASSIGNMENT (Assignment_ID, Project_Asset_ID, Employee_ID, Issued_By_User_ID, Issue_Date, Due_Date) VALUES
(10, 22, 14, 5, '2026-08-27', '2026-12-31');
INSERT INTO ASSIGNMENT (Assignment_ID, Project_Asset_ID, Employee_ID, Issued_By_User_ID, Issue_Date, Due_Date) VALUES
(11, 24, 12, 5, '2026-08-28', '2026-12-15');
INSERT INTO ASSIGNMENT (Assignment_ID, Project_Asset_ID, Employee_ID, Issued_By_User_ID, Issue_Date, Due_Date) VALUES
(12, 25, 17, 5, '2026-08-28', '2026-11-15');
INSERT INTO ASSIGNMENT (Assignment_ID, Project_Asset_ID, Employee_ID, Issued_By_User_ID, Issue_Date, Due_Date) VALUES
(13, 26, 18, 5, '2026-08-28', '2026-12-20');
INSERT INTO ASSIGNMENT (Assignment_ID, Project_Asset_ID, Employee_ID, Issued_By_User_ID, Issue_Date, Due_Date) VALUES
(14, 27, 19, 5, '2026-09-01', '2026-09-30');
INSERT INTO INCIDENT (Incident_ID, Asset_ID, Reported_By_User_ID, Incident_Type, Incident_Date, Description) VALUES
(4, 56, 3, 'Stolen', '2026-09-28', 'Taken from a car during a school visit. Police report filed.');
UPDATE ASSIGNMENT SET Return_Date = '2026-09-28', Return_Condition = 'Stolen', Return_Notes = 'Closed after incident 4' WHERE Assignment_ID = 14;
UPDATE PROJECT_ASSET SET Removal_Date = '2026-09-28' WHERE Project_Asset_ID = 27;
UPDATE ASSET SET Status = 'Retired' WHERE Asset_ID = 56;
INSERT INTO INCIDENT (Incident_ID, Asset_ID, Reported_By_User_ID, Last_Holder_Employee_ID, Incident_Type, Incident_Date, Description) VALUES
(5, 28, 3, NULL, 'Damage', '2026-09-10', 'Screen scratched while moving it in the store.');
INSERT INTO MAINTENANCE (Maintenance_ID, Asset_ID, Recorded_By_User_ID, Repair_Date, Cost, Notes, Status) VALUES
(4, 28, 3, '2026-09-12', 4500, 'Screen panel replaced', 'Completed');
UPDATE ASSIGNMENT SET Return_Date = '2026-11-10', Return_Condition = 'Good', Return_Notes = NULL WHERE Assignment_ID = 12;
INSERT INTO MAINTENANCE (Maintenance_ID, Asset_ID, Recorded_By_User_ID, Repair_Date, Cost, Notes, Status) VALUES
(5, 39, 5, '2026-11-15', 3000, 'Battery replaced', 'Completed');
-- ---------- Fleet Tracking Pilot (Metro Logistics), from November ----------
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(39, 6, 43, '2026-11-03', 'Vehicle tracker prototype');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(40, 6, 44, '2026-11-03', 'Vehicle tracker prototype');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(41, 6, 45, '2026-11-03', 'Vehicle tracker prototype');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(42, 6, 46, '2026-11-03', 'Vehicle tracker prototype');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(43, 6, 47, '2026-11-03', 'Vehicle tracker prototype');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(44, 6, 48, '2026-11-03', 'Vehicle tracker prototype');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(45, 6, 41, '2026-11-03', 'Test bench power backup');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(46, 6, 73, '2026-11-06', 'Depot router');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(47, 6, 74, '2026-11-06', 'Depot router');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(48, 6, 75, '2026-11-06', 'Depot router');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(49, 6, 67, '2026-11-04', 'GPS data backup');
INSERT INTO PROJECT_ASSET (Project_Asset_ID, Project_ID, Asset_ID, Assignment_Date, Usage_Purpose) VALUES
(50, 6, 17, '2026-11-04', 'Data analysis laptop');
INSERT INTO ASSIGNMENT (Assignment_ID, Project_Asset_ID, Employee_ID, Issued_By_User_ID, Issue_Date, Due_Date) VALUES
(15, 39, 15, 3, '2026-11-04', '2026-12-20');
INSERT INTO ASSIGNMENT (Assignment_ID, Project_Asset_ID, Employee_ID, Issued_By_User_ID, Issue_Date, Due_Date) VALUES
(16, 40, 16, 3, '2026-11-04', '2026-12-20');
INSERT INTO ASSIGNMENT (Assignment_ID, Project_Asset_ID, Employee_ID, Issued_By_User_ID, Issue_Date, Due_Date) VALUES
(17, 41, 15, 3, '2026-11-04', '2026-11-20');
INSERT INTO ASSIGNMENT (Assignment_ID, Project_Asset_ID, Employee_ID, Issued_By_User_ID, Issue_Date, Due_Date) VALUES
(18, 49, 20, 3, '2026-11-05', '2026-12-05');
INSERT INTO ASSIGNMENT (Assignment_ID, Project_Asset_ID, Employee_ID, Issued_By_User_ID, Issue_Date, Due_Date) VALUES
(19, 50, 12, 3, '2026-11-05', '2027-01-15');
INSERT INTO ASSIGNMENT (Assignment_ID, Project_Asset_ID, Employee_ID, Issued_By_User_ID, Issue_Date, Due_Date) VALUES
(20, 46, 16, 3, '2026-11-07', '2027-01-31');
UPDATE ASSIGNMENT SET Return_Date = '2026-11-19', Return_Condition = 'Damaged', Return_Notes = 'Board burnt out in a vehicle test' WHERE Assignment_ID = 17;
INSERT INTO INCIDENT (Incident_ID, Asset_ID, Reported_By_User_ID, Incident_Type, Incident_Date, Description) VALUES
(6, 45, 3, 'Damage', '2026-11-19', 'Board burnt out during a vehicle test.');
INSERT INTO MAINTENANCE (Maintenance_ID, Asset_ID, Recorded_By_User_ID, Repair_Date, Cost, Notes, Status) VALUES
(6, 45, 3, '2026-11-21', 1500, 'Voltage regulator being replaced', 'Open');
-- ---------- Store room work ----------
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(36, 42, 1, 4, 3, '2026-08-15');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(37, 24, 1, 7, 5, '2026-10-30');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(38, 69, 1, 7, 5, '2026-10-22');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(39, 70, 1, 7, 5, '2026-10-22');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(40, 71, 1, 7, 5, '2026-10-22');
INSERT INTO TRANSFER (Transfer_ID, Asset_ID, From_Location_ID, To_Location_ID, Transferred_By_User_ID, Transfer_Date) VALUES
(41, 72, 1, 7, 5, '2026-10-22');
INSERT INTO MAINTENANCE (Maintenance_ID, Asset_ID, Recorded_By_User_ID, Repair_Date, Cost, Notes, Status) VALUES
(7, 23, 5, '2026-12-08', 2500, 'Keyboard being replaced', 'Open');
-- ---------- Bulk stock ----------
INSERT INTO PROJECT_STOCK (Project_Stock_ID, Project_ID, Receipt_Line_ID, Allocation_Date, Purpose) VALUES
(4, 5, 15, '2026-08-25', 'Lab display adapters');
INSERT INTO STOCK_MOVEMENT (Movement_ID, Receipt_Line_ID, Project_Stock_ID, Movement_Type, Quantity, Movement_Date, Notes) VALUES
(6, 15, 4, 'Allocated', 20, '2026-08-25', NULL);
INSERT INTO PROJECT_STOCK (Project_Stock_ID, Project_ID, Receipt_Line_ID, Allocation_Date, Purpose) VALUES
(5, 5, 20, '2026-10-22', 'Lab network cabling');
INSERT INTO STOCK_MOVEMENT (Movement_ID, Receipt_Line_ID, Project_Stock_ID, Movement_Type, Quantity, Movement_Date, Notes) VALUES
(7, 20, 5, 'Allocated', 60, '2026-10-22', NULL);
INSERT INTO PROJECT_STOCK (Project_Stock_ID, Project_ID, Receipt_Line_ID, Allocation_Date, Purpose) VALUES
(6, 6, 15, '2026-11-03', 'Test bench adapters');
INSERT INTO STOCK_MOVEMENT (Movement_ID, Receipt_Line_ID, Project_Stock_ID, Movement_Type, Quantity, Movement_Date, Notes) VALUES
(8, 15, 6, 'Allocated', 10, '2026-11-03', NULL);
INSERT INTO PROJECT_STOCK (Project_Stock_ID, Project_ID, Receipt_Line_ID, Allocation_Date, Purpose) VALUES
(7, 6, 20, '2026-11-03', 'Depot cabling');
INSERT INTO STOCK_MOVEMENT (Movement_ID, Receipt_Line_ID, Project_Stock_ID, Movement_Type, Quantity, Movement_Date, Notes) VALUES
(9, 20, 7, 'Allocated', 30, '2026-11-03', NULL);
INSERT INTO STOCK_MOVEMENT (Movement_ID, Receipt_Line_ID, Project_Stock_ID, Movement_Type, Quantity, Movement_Date, Notes) VALUES
(10, 20, 5, 'Released', 10, '2026-11-30', 'Unused cables sent back to store');
INSERT INTO STOCK_MOVEMENT (Movement_ID, Receipt_Line_ID, Project_Stock_ID, Movement_Type, Quantity, Movement_Date, Notes) VALUES
(11, 15, NULL, 'Adjustment Out', 2, '2026-12-01', 'Two adapters found broken');
-- ---------- Sales ----------
INSERT INTO SALE (Sale_ID, Buyer_Party_ID, Project_ID, Sale_Date, Remarks) VALUES
(2, 11, NULL, '2026-11-28', 'Spare laptop sold to a client'),
(3, 10, 5, '2026-12-02', 'SSD and adapters for the school');
INSERT INTO SALE_ASSET_LINE (Sale_Asset_Line_ID, Sale_ID, Asset_ID, Sale_Price) VALUES
(2, 2, 22, 210000),
(3, 3, 68, 15000);
INSERT INTO SALE_STOCK_LINE (Sale_Stock_Line_ID, Sale_ID, Receipt_Line_ID, Quantity_Sold, Unit_Sale_Price) VALUES
(2, 3, 15, 8, 1800);

-- =====================================================================
-- 8. DATABASE ROLES
--    Needs an account that can create roles, such as root in Workbench.
-- =====================================================================

DROP ROLE IF EXISTS qg_administrator, qg_inventory_manager, qg_store_officer, qg_project_manager;
CREATE ROLE qg_administrator, qg_inventory_manager, qg_store_officer, qg_project_manager;

-- Administrator: everything, including the audit log
GRANT ALL PRIVILEGES ON quickgen_inventory.* TO qg_administrator;

-- Inventory Manager: full on inventory data, no users, roles or audit log
GRANT SELECT, INSERT, UPDATE ON quickgen_inventory.CATEGORY TO qg_inventory_manager;
GRANT SELECT, INSERT, UPDATE ON quickgen_inventory.ITEM_TYPE TO qg_inventory_manager;
GRANT SELECT, INSERT, UPDATE ON quickgen_inventory.LOCATION TO qg_inventory_manager;
GRANT SELECT, INSERT, UPDATE ON quickgen_inventory.PARTY TO qg_inventory_manager;
GRANT SELECT, INSERT, UPDATE ON quickgen_inventory.PARTY_ROLE TO qg_inventory_manager;
GRANT SELECT, INSERT, UPDATE ON quickgen_inventory.EMPLOYEE TO qg_inventory_manager;
GRANT SELECT, INSERT, UPDATE ON quickgen_inventory.PROJECT TO qg_inventory_manager;
GRANT SELECT, INSERT, UPDATE ON quickgen_inventory.ITEM_RECEIPT TO qg_inventory_manager;
GRANT SELECT, INSERT, UPDATE ON quickgen_inventory.RECEIPT_LINE TO qg_inventory_manager;
GRANT SELECT, INSERT, UPDATE ON quickgen_inventory.ASSET TO qg_inventory_manager;
GRANT SELECT, INSERT, UPDATE ON quickgen_inventory.PROJECT_ASSET TO qg_inventory_manager;
GRANT SELECT, INSERT, UPDATE ON quickgen_inventory.PROJECT_STOCK TO qg_inventory_manager;
GRANT SELECT, INSERT, UPDATE ON quickgen_inventory.STOCK_MOVEMENT TO qg_inventory_manager;
GRANT SELECT, INSERT, UPDATE ON quickgen_inventory.ASSIGNMENT TO qg_inventory_manager;
GRANT SELECT, INSERT, UPDATE ON quickgen_inventory.TRANSFER TO qg_inventory_manager;
GRANT SELECT, INSERT, UPDATE ON quickgen_inventory.MAINTENANCE TO qg_inventory_manager;
GRANT SELECT, INSERT, UPDATE ON quickgen_inventory.INCIDENT TO qg_inventory_manager;
GRANT SELECT, INSERT, UPDATE ON quickgen_inventory.SALE TO qg_inventory_manager;
GRANT SELECT, INSERT, UPDATE ON quickgen_inventory.SALE_ASSET_LINE TO qg_inventory_manager;
GRANT SELECT, INSERT, UPDATE ON quickgen_inventory.SALE_STOCK_LINE TO qg_inventory_manager;
GRANT SELECT, INSERT, UPDATE ON quickgen_inventory.ASSET_DISPOSITION TO qg_inventory_manager;
GRANT SELECT ON quickgen_inventory.v_asset_overview TO qg_inventory_manager;
GRANT SELECT ON quickgen_inventory.v_overdue_assignments TO qg_inventory_manager;
GRANT SELECT ON quickgen_inventory.v_stock_available TO qg_inventory_manager;
GRANT SELECT ON quickgen_inventory.v_inventory_summary TO qg_inventory_manager;
GRANT SELECT ON quickgen_inventory.v_warranty_expiring TO qg_inventory_manager;
GRANT SELECT ON quickgen_inventory.v_maintenance_cost TO qg_inventory_manager;
GRANT SELECT ON quickgen_inventory.v_sales_profit TO qg_inventory_manager;
GRANT SELECT ON quickgen_inventory.v_borrowed_due_back TO qg_inventory_manager;
GRANT SELECT ON quickgen_inventory.v_employee_history TO qg_inventory_manager;
GRANT EXECUTE ON PROCEDURE quickgen_inventory.sp_issue_asset TO qg_inventory_manager;
GRANT EXECUTE ON PROCEDURE quickgen_inventory.sp_return_asset TO qg_inventory_manager;
GRANT EXECUTE ON PROCEDURE quickgen_inventory.sp_transfer_asset TO qg_inventory_manager;

-- Store Officer: reads master data, records daily events
GRANT SELECT ON quickgen_inventory.CATEGORY TO qg_store_officer;
GRANT SELECT ON quickgen_inventory.ITEM_TYPE TO qg_store_officer;
GRANT SELECT ON quickgen_inventory.LOCATION TO qg_store_officer;
GRANT SELECT ON quickgen_inventory.EMPLOYEE TO qg_store_officer;
GRANT SELECT ON quickgen_inventory.PROJECT TO qg_store_officer;
GRANT SELECT ON quickgen_inventory.RECEIPT_LINE TO qg_store_officer;
GRANT SELECT ON quickgen_inventory.ASSET TO qg_store_officer;
GRANT SELECT ON quickgen_inventory.PROJECT_ASSET TO qg_store_officer;
GRANT SELECT ON quickgen_inventory.ITEM_RECEIPT TO qg_store_officer;
GRANT SELECT ON quickgen_inventory.PARTY TO qg_store_officer;
GRANT SELECT, INSERT ON quickgen_inventory.TRANSFER TO qg_store_officer;
GRANT SELECT, INSERT ON quickgen_inventory.ASSIGNMENT TO qg_store_officer;
GRANT SELECT, INSERT ON quickgen_inventory.INCIDENT TO qg_store_officer;
GRANT SELECT, INSERT ON quickgen_inventory.MAINTENANCE TO qg_store_officer;
GRANT UPDATE ON quickgen_inventory.ASSIGNMENT TO qg_store_officer;
GRANT UPDATE ON quickgen_inventory.MAINTENANCE TO qg_store_officer;
GRANT SELECT ON quickgen_inventory.v_asset_overview TO qg_store_officer;
GRANT SELECT ON quickgen_inventory.v_overdue_assignments TO qg_store_officer;
GRANT SELECT ON quickgen_inventory.v_stock_available TO qg_store_officer;
GRANT EXECUTE ON PROCEDURE quickgen_inventory.sp_issue_asset TO qg_store_officer;
GRANT EXECUTE ON PROCEDURE quickgen_inventory.sp_return_asset TO qg_store_officer;
GRANT EXECUTE ON PROCEDURE quickgen_inventory.sp_transfer_asset TO qg_store_officer;

-- Project Manager: read-only reports
GRANT SELECT ON quickgen_inventory.PROJECT TO qg_project_manager;
GRANT SELECT ON quickgen_inventory.PROJECT_ASSET TO qg_project_manager;
GRANT SELECT ON quickgen_inventory.PROJECT_STOCK TO qg_project_manager;
GRANT SELECT ON quickgen_inventory.v_asset_overview TO qg_project_manager;
GRANT SELECT ON quickgen_inventory.v_overdue_assignments TO qg_project_manager;
GRANT SELECT ON quickgen_inventory.v_stock_available TO qg_project_manager;
GRANT SELECT ON quickgen_inventory.v_inventory_summary TO qg_project_manager;
GRANT SELECT ON quickgen_inventory.v_warranty_expiring TO qg_project_manager;
GRANT SELECT ON quickgen_inventory.v_maintenance_cost TO qg_project_manager;
GRANT SELECT ON quickgen_inventory.v_sales_profit TO qg_project_manager;
GRANT SELECT ON quickgen_inventory.v_borrowed_due_back TO qg_project_manager;
GRANT SELECT ON quickgen_inventory.v_employee_history TO qg_project_manager;

-- Example: a login for the store officer (change the password first)
-- CREATE USER 'usman_store'@'localhost' IDENTIFIED BY 'ChangeMe#2026';
-- GRANT qg_store_officer TO 'usman_store'@'localhost';
-- SET DEFAULT ROLE qg_store_officer TO 'usman_store'@'localhost';

-- =====================================================================
-- 9. LOGIN FOR THE APP
--    The app connects as this user, so nobody has to put their own MySQL
--    root password into config.py. Run this script once on each laptop.
-- =====================================================================
CREATE USER IF NOT EXISTS 'qims_app'@'localhost' IDENTIFIED BY 'qims123';
CREATE USER IF NOT EXISTS 'qims_app'@'127.0.0.1' IDENTIFIED BY 'qims123';
GRANT ALL PRIVILEGES ON quickgen_inventory.* TO 'qims_app'@'localhost';
GRANT ALL PRIVILEGES ON quickgen_inventory.* TO 'qims_app'@'127.0.0.1';
FLUSH PRIVILEGES;
