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
