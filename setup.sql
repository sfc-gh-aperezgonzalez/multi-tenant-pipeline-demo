-- ============================================================================
-- MULTI-TENANT PIPELINE DEMO - SETUP SCRIPT
-- ============================================================================
-- This script creates all necessary objects for the multi-tenant dynamic
-- schema evolution demo. Run this ONCE to set up the demo environment.
--
-- Objects created (all prefixed with DEMO for easy identification):
--   - Warehouses: DEMO_ANVA_TRANSFORM_WH, DEMO_ANVA_ANALYTICS_WH
--   - Databases: DEMO_ANVA_CONTROL, DEMO_ANVA_TENANT_DB, DEMO_ANVA_ANALYTICS
--   - Tables, Procedures, Streams, Dynamic Tables, Views, Semantic Views
-- ============================================================================

-- Use ACCOUNTADMIN or a role with CREATE DATABASE/WAREHOUSE privileges
USE ROLE ACCOUNTADMIN;

-- ############################################################################
-- SECTION 1: CREATE WAREHOUSES
-- ############################################################################

CREATE OR REPLACE WAREHOUSE DEMO_ANVA_TRANSFORM_WH
    WAREHOUSE_SIZE = 'X-SMALL'
    AUTO_SUSPEND = 60
    AUTO_RESUME = TRUE
    COMMENT = 'Warehouse for multi-tenant demo transformations and Dynamic Tables';

CREATE OR REPLACE WAREHOUSE DEMO_ANVA_ANALYTICS_WH
    WAREHOUSE_SIZE = 'X-SMALL'
    AUTO_SUSPEND = 60
    AUTO_RESUME = TRUE
    COMMENT = 'Warehouse for multi-tenant demo analytics and Cortex queries';

USE WAREHOUSE DEMO_ANVA_TRANSFORM_WH;


-- ############################################################################
-- SECTION 2: CREATE CONTROL PLANE DATABASE
-- ############################################################################

CREATE OR REPLACE DATABASE DEMO_ANVA_CONTROL
    COMMENT = 'Control Plane - procedures for dynamic schema regeneration';

CREATE SCHEMA IF NOT EXISTS DEMO_ANVA_CONTROL.PROCEDURES
    COMMENT = 'View generators and cross-tenant sync procedures';


-- ############################################################################
-- SECTION 3: CREATE TENANT DATABASE WITH MEDALLION ARCHITECTURE
-- ############################################################################

CREATE OR REPLACE DATABASE DEMO_ANVA_TENANT_DB
    COMMENT = 'Demo Tenant - Bronze/Silver/Gold/Semantic layers';

CREATE SCHEMA IF NOT EXISTS DEMO_ANVA_TENANT_DB.SILVER
    COMMENT = 'Relational model with SCD and mapping table';

CREATE SCHEMA IF NOT EXISTS DEMO_ANVA_TENANT_DB.GOLD
    COMMENT = 'Domain-oriented data marts';

CREATE SCHEMA IF NOT EXISTS DEMO_ANVA_TENANT_DB.SEMANTIC
    COMMENT = 'Business-friendly views for Cortex Analyst';


-- ############################################################################
-- SECTION 4: CREATE ANALYTICS DATABASE (CROSS-TENANT)
-- ############################################################################

CREATE OR REPLACE DATABASE DEMO_ANVA_ANALYTICS
    COMMENT = 'Analytics Plane - cross-tenant views';

CREATE SCHEMA IF NOT EXISTS DEMO_ANVA_ANALYTICS.CROSS_TENANT
    COMMENT = 'Union views across all tenants';


-- ############################################################################
-- SECTION 5: CREATE SILVER LAYER TABLES
-- ############################################################################

USE SCHEMA DEMO_ANVA_TENANT_DB.SILVER;

-- Entity Mapping Table - THE KEY TO DYNAMIC SCHEMA EVOLUTION
CREATE OR REPLACE TABLE ENTITY_MAPPING (
    MAPPING_ID NUMBER AUTOINCREMENT PRIMARY KEY,
    SOURCE_TABLE VARCHAR NOT NULL,
    SOURCE_COLUMN VARCHAR NOT NULL,
    JSON_PATH VARCHAR NOT NULL,
    TARGET_TABLE VARCHAR NOT NULL,
    TARGET_COLUMN VARCHAR NOT NULL,
    TARGET_DATA_TYPE VARCHAR NOT NULL,
    DISPLAY_NAME VARCHAR NOT NULL,
    DISPLAY_LABEL VARCHAR,
    CANONICAL_ATTRIBUTE VARCHAR NOT NULL,
    CANONICAL_DOMAIN VARCHAR NOT NULL,
    REF_STRING VARCHAR,
    RELATION_TYPE VARCHAR,
    VERSION VARCHAR NOT NULL,
    IS_CUSTOM_FIELD BOOLEAN DEFAULT FALSE,
    DESCRIPTION VARCHAR,
    SYNONYMS ARRAY,
    CREATED_AT TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP(),
    CREATED_BY VARCHAR DEFAULT CURRENT_USER(),
    IS_ACTIVE BOOLEAN DEFAULT TRUE
) COMMENT = 'Source of truth for field mappings - updated by ANVA app layer';

-- Customer Dimension Table
CREATE OR REPLACE TABLE DIM_CUSTOMER (
    CUSTOMER_ID VARCHAR NOT NULL PRIMARY KEY,
    CUSTOMER_NAME VARCHAR NOT NULL,
    CUSTOMER_SEGMENT VARCHAR NOT NULL,
    CUSTOMER_EMAIL VARCHAR,
    CUSTOMER_PHONE VARCHAR,
    CITY VARCHAR,
    COUNTRY VARCHAR,
    CREATED_AT TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP(),
    _IS_CURRENT BOOLEAN DEFAULT TRUE
) COMMENT = 'Customer dimension table';

-- Product Dimension Table
CREATE OR REPLACE TABLE DIM_PRODUCT (
    PRODUCT_CODE VARCHAR NOT NULL PRIMARY KEY,
    PRODUCT_NAME VARCHAR NOT NULL,
    PRODUCT_CATEGORY VARCHAR NOT NULL,
    DESCRIPTION VARCHAR,
    BASE_PREMIUM NUMBER(12,2),
    CREATED_AT TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP()
) COMMENT = 'Product dimension table for insurance products';

-- Contract Entity Table (SCD Type 1)
CREATE OR REPLACE TABLE CONTRACT_ENTITY_V1 (
    CONTRACT_ID VARCHAR NOT NULL PRIMARY KEY,
    CUSTOMER_ID VARCHAR NOT NULL,
    TOTAL_PREMIUM NUMBER(18,2) NOT NULL,
    STATUS VARCHAR NOT NULL,
    EFFECTIVE_DATE DATE NOT NULL,
    EXPIRY_DATE DATE NOT NULL,
    PRODUCT_CODE VARCHAR NOT NULL,
    REGION_CODE VARCHAR NOT NULL,
    BRANCH_CODE VARCHAR NOT NULL,
    QUOTE_CREATED_AT TIMESTAMP_NTZ,
    SUBMITTED_AT TIMESTAMP_NTZ,
    UNDERWRITTEN_AT TIMESTAMP_NTZ,
    SIGNED_AT TIMESTAMP_NTZ,
    CANCELLED_AT TIMESTAMP_NTZ,
    CUSTOM_FIELDS VARIANT,
    _LOADED_AT TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP(),
    _IS_CURRENT BOOLEAN DEFAULT TRUE
) COMMENT = 'Silver layer contract entity - version 1';

-- Enable change tracking for stream
ALTER TABLE ENTITY_MAPPING SET CHANGE_TRACKING = TRUE;

-- Create stream to detect mapping changes
CREATE OR REPLACE STREAM MAPPING_CHANGES_STREAM ON TABLE ENTITY_MAPPING
    COMMENT = 'Detects when ANVA app updates the mapping table';


-- ############################################################################
-- SECTION 6: INSERT ENTITY MAPPING DATA (Default: display_name = canonical)
-- ############################################################################

INSERT INTO ENTITY_MAPPING (SOURCE_TABLE, SOURCE_COLUMN, JSON_PATH, TARGET_TABLE, TARGET_COLUMN, TARGET_DATA_TYPE, DISPLAY_NAME, DISPLAY_LABEL, CANONICAL_ATTRIBUTE, CANONICAL_DOMAIN, IS_CUSTOM_FIELD, VERSION, SYNONYMS)
SELECT * FROM (
    SELECT 'ENTITIES_RAW', 'DATA', '$.contract.id', 'CONTRACT_ENTITY_V1', 'CONTRACT_ID', 'STRING', 'contract_id', 'Contract ID', 'CONTRACT_ID', 'CONTRACT', FALSE, 'v1', ARRAY_CONSTRUCT('policy number', 'contract number')
    UNION ALL SELECT 'ENTITIES_RAW', 'DATA', '$.contract.status', 'CONTRACT_ENTITY_V1', 'STATUS', 'STRING', 'contract_status', 'Contract Status', 'CONTRACT_STATUS', 'CONTRACT', FALSE, 'v1', ARRAY_CONSTRUCT('status', 'state')
    UNION ALL SELECT 'ENTITIES_RAW', 'DATA', '$.contract.branch', 'CONTRACT_ENTITY_V1', 'BRANCH_CODE', 'STRING', 'branch', 'Branch', 'BRANCH', 'CONTRACT', FALSE, 'v1', ARRAY_CONSTRUCT('office', 'local office')
    UNION ALL SELECT 'ENTITIES_RAW', 'DATA', '$.contract.total_premium', 'CONTRACT_ENTITY_V1', 'TOTAL_PREMIUM', 'NUMBER(18,2)', 'premium_amount', 'Premium Amount', 'PREMIUM_AMOUNT', 'CONTRACT', FALSE, 'v1', ARRAY_CONSTRUCT('premium', 'gross premium')
    UNION ALL SELECT 'ENTITIES_RAW', 'DATA', '$.contract.product_code', 'CONTRACT_ENTITY_V1', 'PRODUCT_CODE', 'STRING', 'product_line', 'Product Line', 'PRODUCT_LINE', 'CONTRACT', FALSE, 'v1', ARRAY_CONSTRUCT('product', 'insurance type')
    UNION ALL SELECT 'ENTITIES_RAW', 'DATA', '$.contract.region', 'CONTRACT_ENTITY_V1', 'REGION_CODE', 'STRING', 'region', 'Region', 'REGION', 'CONTRACT', FALSE, 'v1', ARRAY_CONSTRUCT('area', 'territory')
    UNION ALL SELECT 'ENTITIES_RAW', 'DATA', '$.contract.effective_date', 'CONTRACT_ENTITY_V1', 'EFFECTIVE_DATE', 'DATE', 'effective_date', 'Effective Date', 'EFFECTIVE_DATE', 'CONTRACT', FALSE, 'v1', ARRAY_CONSTRUCT('start date', 'coverage start')
    UNION ALL SELECT 'ENTITIES_RAW', 'DATA', '$.contract.expiry_date', 'CONTRACT_ENTITY_V1', 'EXPIRY_DATE', 'DATE', 'expiry_date', 'Expiry Date', 'EXPIRY_DATE', 'CONTRACT', FALSE, 'v1', ARRAY_CONSTRUCT('end date', 'coverage end')
    UNION ALL SELECT 'ENTITIES_RAW', 'DATA', '$.contract.quote_created_at', 'CONTRACT_ENTITY_V1', 'QUOTE_CREATED_AT', 'TIMESTAMP_NTZ', 'quote_created_at', 'Quote Created At', 'QUOTE_CREATED_AT', 'CONTRACT', FALSE, 'v1', ARRAY_CONSTRUCT('quote date')
    UNION ALL SELECT 'ENTITIES_RAW', 'DATA', '$.contract.submitted_at', 'CONTRACT_ENTITY_V1', 'SUBMITTED_AT', 'TIMESTAMP_NTZ', 'submitted_at', 'Submitted At', 'SUBMITTED_AT', 'CONTRACT', FALSE, 'v1', ARRAY_CONSTRUCT('submission date')
    UNION ALL SELECT 'ENTITIES_RAW', 'DATA', '$.contract.underwritten_at', 'CONTRACT_ENTITY_V1', 'UNDERWRITTEN_AT', 'TIMESTAMP_NTZ', 'underwritten_at', 'Underwritten At', 'UNDERWRITTEN_AT', 'CONTRACT', FALSE, 'v1', ARRAY_CONSTRUCT('underwriting date')
    UNION ALL SELECT 'ENTITIES_RAW', 'DATA', '$.contract.signed_at', 'CONTRACT_ENTITY_V1', 'SIGNED_AT', 'TIMESTAMP_NTZ', 'signed_at', 'Signed At', 'SIGNED_AT', 'CONTRACT', FALSE, 'v1', ARRAY_CONSTRUCT('signing date', 'bound date')
    UNION ALL SELECT 'ENTITIES_RAW', 'DATA', '$.contract.cancelled_at', 'CONTRACT_ENTITY_V1', 'CANCELLED_AT', 'TIMESTAMP_NTZ', 'cancelled_at', 'Cancelled At', 'CANCELLED_AT', 'CONTRACT', FALSE, 'v1', ARRAY_CONSTRUCT('cancellation date')
);


-- ############################################################################
-- SECTION 7: INSERT PRODUCT DIMENSION DATA
-- ############################################################################

INSERT INTO DIM_PRODUCT (PRODUCT_CODE, PRODUCT_NAME, PRODUCT_CATEGORY, DESCRIPTION, BASE_PREMIUM)
VALUES
    ('MOTOR-FLEET', 'Motor Fleet Insurance', 'Motor', 'Commercial vehicle fleet coverage', 5000),
    ('MOTOR-SINGLE', 'Single Vehicle Motor', 'Motor', 'Individual vehicle coverage', 800),
    ('PROP-COMM', 'Commercial Property', 'Property', 'Business premises and contents', 3500),
    ('PROP-IND', 'Industrial Property', 'Property', 'Factory and warehouse coverage', 8000),
    ('LIAB-GEN', 'General Liability', 'Liability', 'Third-party liability coverage', 2500),
    ('LIAB-PROF', 'Professional Liability', 'Liability', 'Professional indemnity coverage', 4000),
    ('MARINE-CARGO', 'Marine Cargo', 'Marine', 'Goods in transit coverage', 6000),
    ('MARINE-HULL', 'Marine Hull', 'Marine', 'Vessel damage coverage', 15000),
    ('CYBER-BASIC', 'Cyber Security Basic', 'Cyber', 'Basic cyber risk coverage', 2000),
    ('CYBER-ENTERPRISE', 'Cyber Security Enterprise', 'Cyber', 'Comprehensive cyber coverage', 12000),
    ('HEALTH-GROUP', 'Group Health Insurance', 'Health', 'Employee health coverage', 500),
    ('ACCIDENT-WC', 'Workers Compensation', 'Accident', 'Employee injury coverage', 1500);


-- ############################################################################
-- SECTION 8: INSERT CUSTOMER DIMENSION DATA
-- ############################################################################

INSERT INTO DIM_CUSTOMER (CUSTOMER_ID, CUSTOMER_NAME, CUSTOMER_SEGMENT, CUSTOMER_EMAIL, CUSTOMER_PHONE, CITY, COUNTRY)
VALUES
    ('CUST-001', 'Acme Industries BV', 'Enterprise', 'contact@acme-ind.nl', '+31-20-123-4567', 'Amsterdam', 'Netherlands'),
    ('CUST-002', 'TechStart GmbH', 'SMB', 'info@techstart.de', '+49-89-234-5678', 'Munich', 'Germany'),
    ('CUST-003', 'Global Logistics SA', 'Enterprise', 'ops@globallog.es', '+34-91-345-6789', 'Madrid', 'Spain'),
    ('CUST-004', 'Nordic Shipping AS', 'Enterprise', 'fleet@nordic-ship.no', '+47-22-456-7890', 'Oslo', 'Norway'),
    ('CUST-005', 'Benelux Trading NV', 'Mid-Market', 'sales@benelux-trade.be', '+32-2-567-8901', 'Brussels', 'Belgium'),
    ('CUST-006', 'Alpine Construction AG', 'Enterprise', 'projects@alpine-const.ch', '+41-44-678-9012', 'Zurich', 'Switzerland'),
    ('CUST-007', 'Mediterranean Foods SRL', 'SMB', 'orders@medfood.it', '+39-02-789-0123', 'Milan', 'Italy'),
    ('CUST-008', 'Atlantic Fisheries Ltd', 'Mid-Market', 'catch@atlantic-fish.pt', '+351-21-890-1234', 'Lisbon', 'Portugal'),
    ('CUST-009', 'Baltic Manufacturing OU', 'SMB', 'production@baltic-mfg.ee', '+372-6-901-2345', 'Tallinn', 'Estonia'),
    ('CUST-010', 'Central European Motors Sp', 'Enterprise', 'fleet@ce-motors.pl', '+48-22-012-3456', 'Warsaw', 'Poland'),
    ('CUST-011', 'Scandinavian Retail AB', 'Mid-Market', 'stores@scand-retail.se', '+46-8-123-4567', 'Stockholm', 'Sweden'),
    ('CUST-012', 'Dutch Dairy Coop', 'SMB', 'milk@dutch-dairy.nl', '+31-30-234-5678', 'Utrecht', 'Netherlands'),
    ('CUST-013', 'Frankfurt Finance GmbH', 'Enterprise', 'invest@ffin.de', '+49-69-345-6789', 'Frankfurt', 'Germany'),
    ('CUST-014', 'Paris Fashion House SARL', 'Mid-Market', 'style@parisfh.fr', '+33-1-456-7890', 'Paris', 'France'),
    ('CUST-015', 'Vienna Healthcare KG', 'Enterprise', 'care@vienna-health.at', '+43-1-567-8901', 'Vienna', 'Austria'),
    ('CUST-016', 'Dublin Tech Solutions Ltd', 'SMB', 'support@dublin-tech.ie', '+353-1-678-9012', 'Dublin', 'Ireland'),
    ('CUST-017', 'Helsinki Energy Oy', 'Enterprise', 'power@helsinki-energy.fi', '+358-9-789-0123', 'Helsinki', 'Finland'),
    ('CUST-018', 'Copenhagen Design ApS', 'SMB', 'creative@cph-design.dk', '+45-33-890-1234', 'Copenhagen', 'Denmark'),
    ('CUST-019', 'Barcelona Hospitality SL', 'Mid-Market', 'reservations@bcn-hosp.es', '+34-93-901-2345', 'Barcelona', 'Spain'),
    ('CUST-020', 'Rotterdam Port Services BV', 'Enterprise', 'cargo@rps.nl', '+31-10-012-3456', 'Rotterdam', 'Netherlands'),
    ('CUST-021', 'Prague Software sro', 'SMB', 'dev@prague-soft.cz', '+420-2-123-4567', 'Prague', 'Czechia'),
    ('CUST-022', 'Budapest Manufacturing Kft', 'Mid-Market', 'factory@bud-mfg.hu', '+36-1-234-5678', 'Budapest', 'Hungary'),
    ('CUST-023', 'Athens Shipping SA', 'Enterprise', 'vessels@athens-ship.gr', '+30-21-345-6789', 'Athens', 'Greece'),
    ('CUST-024', 'Bucharest Logistics SRL', 'SMB', 'transport@buc-log.ro', '+40-21-456-7890', 'Bucharest', 'Romania'),
    ('CUST-025', 'Ljubljana Trade doo', 'SMB', 'commerce@ljub-trade.si', '+386-1-567-8901', 'Ljubljana', 'Slovenia');


-- ############################################################################
-- SECTION 9: INSERT CONTRACT DATA (100 realistic insurance contracts)
-- ############################################################################

INSERT INTO CONTRACT_ENTITY_V1 (
    CONTRACT_ID, CUSTOMER_ID, TOTAL_PREMIUM, STATUS, EFFECTIVE_DATE, EXPIRY_DATE,
    PRODUCT_CODE, REGION_CODE, BRANCH_CODE, QUOTE_CREATED_AT, SUBMITTED_AT,
    UNDERWRITTEN_AT, SIGNED_AT, CANCELLED_AT, CUSTOM_FIELDS
)
SELECT
    'POL-' || YEAR(CURRENT_DATE()) || '-' || LPAD(seq4(), 5, '0') AS CONTRACT_ID,
    'CUST-' || LPAD((MOD(seq4(), 25) + 1)::VARCHAR, 3, '0') AS CUSTOMER_ID,
    ROUND(UNIFORM(1000, 50000, RANDOM())::NUMERIC(18,2), 2) AS TOTAL_PREMIUM,
    CASE MOD(seq4(), 10)
        WHEN 0 THEN 'EXPIRED'
        WHEN 1 THEN 'EXPIRED'
        WHEN 2 THEN 'PENDING'
        WHEN 3 THEN 'CANCELLED'
        WHEN 4 THEN 'IN_PROGRESS'
        ELSE 'ACTIVE'
    END AS STATUS,
    DATEADD('day', -UNIFORM(30, 365, RANDOM()), CURRENT_DATE()) AS EFFECTIVE_DATE,
    DATEADD('day', UNIFORM(30, 365, RANDOM()), CURRENT_DATE()) AS EXPIRY_DATE,
    CASE MOD(seq4(), 12)
        WHEN 0 THEN 'MOTOR-FLEET'
        WHEN 1 THEN 'MOTOR-SINGLE'
        WHEN 2 THEN 'PROP-COMM'
        WHEN 3 THEN 'PROP-IND'
        WHEN 4 THEN 'LIAB-GEN'
        WHEN 5 THEN 'LIAB-PROF'
        WHEN 6 THEN 'MARINE-CARGO'
        WHEN 7 THEN 'MARINE-HULL'
        WHEN 8 THEN 'CYBER-BASIC'
        WHEN 9 THEN 'CYBER-ENTERPRISE'
        WHEN 10 THEN 'HEALTH-GROUP'
        ELSE 'ACCIDENT-WC'
    END AS PRODUCT_CODE,
    CASE MOD(seq4(), 4)
        WHEN 0 THEN 'NORTH'
        WHEN 1 THEN 'SOUTH'
        WHEN 2 THEN 'EAST'
        ELSE 'CENTRAL'
    END AS REGION_CODE,
    CASE MOD(seq4(), 5)
        WHEN 0 THEN 'AMS-01'
        WHEN 1 THEN 'LON-01'
        WHEN 2 THEN 'MAD-01'
        WHEN 3 THEN 'ZUR-01'
        ELSE 'PAR-01'
    END AS BRANCH_CODE,
    DATEADD('day', -UNIFORM(60, 120, RANDOM()), CURRENT_DATE()) AS QUOTE_CREATED_AT,
    DATEADD('day', -UNIFORM(45, 59, RANDOM()), CURRENT_DATE()) AS SUBMITTED_AT,
    DATEADD('day', -UNIFORM(30, 44, RANDOM()), CURRENT_DATE()) AS UNDERWRITTEN_AT,
    DATEADD('day', -UNIFORM(15, 29, RANDOM()), CURRENT_DATE()) AS SIGNED_AT,
    NULL AS CANCELLED_AT,
    OBJECT_CONSTRUCT('broker_reference', 'BRK-' || LPAD(seq4()::VARCHAR, 4, '0')) AS CUSTOM_FIELDS
FROM TABLE(GENERATOR(ROWCOUNT => 100));


-- ############################################################################
-- SECTION 10: CREATE GOLD LAYER VIEWS
-- ############################################################################

USE SCHEMA DEMO_ANVA_TENANT_DB.GOLD;

CREATE OR REPLACE VIEW DIM_CUSTOMER AS
SELECT 
    CUSTOMER_ID,
    CUSTOMER_NAME,
    CUSTOMER_SEGMENT AS SEGMENT,
    CUSTOMER_EMAIL,
    CUSTOMER_PHONE,
    CITY,
    COUNTRY
FROM DEMO_ANVA_TENANT_DB.SILVER.DIM_CUSTOMER
WHERE _IS_CURRENT = TRUE;

CREATE OR REPLACE VIEW DIM_PRODUCT AS
SELECT 
    PRODUCT_CODE,
    PRODUCT_NAME,
    PRODUCT_CATEGORY,
    DESCRIPTION AS PRODUCT_DESCRIPTION,
    BASE_PREMIUM
FROM DEMO_ANVA_TENANT_DB.SILVER.DIM_PRODUCT;


-- ############################################################################
-- SECTION 11: CREATE STORED PROCEDURES FOR DYNAMIC REGENERATION
-- ############################################################################

USE SCHEMA DEMO_ANVA_CONTROL.PROCEDURES;

-- Procedure to regenerate Gold layer Dynamic Table based on ENTITY_MAPPING
CREATE OR REPLACE PROCEDURE REGENERATE_GOLD_VIEWS(TENANT_DB VARCHAR)
RETURNS VARCHAR
LANGUAGE JAVASCRIPT
EXECUTE AS CALLER
AS
$$
    var select_list = "";
    var custom_select_list = "";
    
    // Get STANDARD field mappings from ENTITY_MAPPING
    var stmt = snowflake.createStatement({
        sqlText: "SELECT display_name, target_column FROM IDENTIFIER('" + TENANT_DB + ".SILVER.ENTITY_MAPPING') WHERE target_table = 'CONTRACT_ENTITY_V1' AND is_active = TRUE AND canonical_attribute IN ('PREMIUM_AMOUNT', 'CONTRACT_STATUS', 'EFFECTIVE_DATE', 'EXPIRY_DATE', 'PRODUCT_LINE', 'REGION', 'BRANCH') ORDER BY mapping_id"
    });
    var rs = stmt.execute();
    
    while (rs.next()) {
        var display_name = rs.getColumnValue(1);
        var target_column = rs.getColumnValue(2);
        select_list += "c." + target_column + " AS " + display_name + ", ";
    }
    
    // Get CUSTOM field mappings (tenant-defined fields stored in CUSTOM_FIELDS variant)
    var custom_stmt = snowflake.createStatement({
        sqlText: "SELECT display_name, json_path FROM IDENTIFIER('" + TENANT_DB + ".SILVER.ENTITY_MAPPING') WHERE target_table = 'CONTRACT_ENTITY_V1' AND is_active = TRUE AND is_custom_field = TRUE ORDER BY mapping_id"
    });
    var custom_rs = custom_stmt.execute();
    
    while (custom_rs.next()) {
        var display_name = custom_rs.getColumnValue(1);
        var json_path = custom_rs.getColumnValue(2);
        if (json_path && json_path.length > 0) {
            custom_select_list += "c." + json_path + "::STRING AS " + display_name + ", ";
        }
    }
    
    // Build Dynamic Table DDL
    var ddl = "CREATE OR REPLACE DYNAMIC TABLE " + TENANT_DB + ".GOLD.CONTRACT_SNAPSHOT " +
        "COMMENT = 'Regenerated by REGENERATE_GOLD_VIEWS procedure' " +
        "TARGET_LAG = '1 day' " +
        "WAREHOUSE = DEMO_ANVA_TRANSFORM_WH " +
    "AS " +
    "SELECT " +
        "c.CONTRACT_ID, " +
        "c.CUSTOMER_ID, " +
        select_list +
        custom_select_list +
        "c.CUSTOM_FIELDS:broker_reference::STRING AS policy_notes, " +
        "CASE WHEN c.STATUS = 'ACTIVE' AND CURRENT_DATE() BETWEEN c.EFFECTIVE_DATE AND c.EXPIRY_DATE " +
             "THEN TRUE ELSE FALSE END AS is_active_now, " +
        "DATEDIFF('day', c.EFFECTIVE_DATE, c.EXPIRY_DATE) AS contract_duration_days, " +
        "c.CUSTOM_FIELDS AS custom_attributes, " +
        "c._LOADED_AT AS snapshot_as_of, " +
        "CURRENT_TIMESTAMP() AS refreshed_at " +
    "FROM " + TENANT_DB + ".SILVER.CONTRACT_ENTITY_V1 c " +
    "WHERE c._IS_CURRENT = TRUE";
    
    snowflake.execute({sqlText: ddl});
    snowflake.execute({sqlText: "ALTER DYNAMIC TABLE " + TENANT_DB + ".GOLD.CONTRACT_SNAPSHOT REFRESH"});
    
    return "Gold layer regenerated for " + TENANT_DB + " (standard + custom fields from ENTITY_MAPPING)";
$$;


-- Procedure to regenerate Semantic View based on ENTITY_MAPPING
CREATE OR REPLACE PROCEDURE REGENERATE_SEMANTIC_VIEWS(TENANT_DB VARCHAR)
RETURNS VARCHAR
LANGUAGE JAVASCRIPT
EXECUTE AS CALLER
AS
$$
    // Get the premium field current display_name AND synonyms (ARRAY column)
    var stmt = snowflake.createStatement({
        sqlText: "SELECT display_name, ARRAY_TO_STRING(COALESCE(synonyms, ARRAY_CONSTRUCT()), ',') as synonyms_csv FROM IDENTIFIER('" + TENANT_DB + ".SILVER.ENTITY_MAPPING') WHERE canonical_attribute = 'PREMIUM_AMOUNT' AND is_active = TRUE"
    });
    var rs = stmt.execute();
    rs.next();
    var premium_display_name = rs.getColumnValue(1);
    var premium_synonyms_csv = rs.getColumnValue(2);
    
    // Build synonyms list: always include display_name (with spaces) + any stored synonyms
    var synonyms_list = "'" + premium_display_name.replace(/_/g, " ") + "'";
    if (premium_synonyms_csv && premium_synonyms_csv.length > 0) {
        var syns = premium_synonyms_csv.split(",");
        for (var i = 0; i < syns.length; i++) {
            synonyms_list += ", '" + syns[i].trim() + "'";
        }
    }
    
    // Get CUSTOM fields to add as dimensions (is_custom_field = TRUE)
    var custom_dims = "";
    var custom_stmt = snowflake.createStatement({
        sqlText: "SELECT display_name, display_label FROM IDENTIFIER('" + TENANT_DB + ".SILVER.ENTITY_MAPPING') WHERE target_table = 'CONTRACT_ENTITY_V1' AND is_active = TRUE AND is_custom_field = TRUE ORDER BY mapping_id"
    });
    var custom_rs = custom_stmt.execute();
    
    while (custom_rs.next()) {
        var custom_display_name = custom_rs.getColumnValue(1);
        var custom_label = custom_rs.getColumnValue(2) || custom_display_name;
        custom_dims += ", contracts." + custom_display_name + " AS contracts." + custom_display_name + " COMMENT = '" + custom_label + "'";
    }
    
    // Build Semantic View DDL using display_name from ENTITY_MAPPING
    var ddl = "CREATE OR REPLACE SEMANTIC VIEW " + TENANT_DB + ".SEMANTIC.CONTRACT_PHOTOGRAPH_SV " +
      "TABLES ( " +
        "contracts AS " + TENANT_DB + ".GOLD.CONTRACT_SNAPSHOT PRIMARY KEY (CONTRACT_ID), " +
        "customers AS " + TENANT_DB + ".GOLD.DIM_CUSTOMER PRIMARY KEY (CUSTOMER_ID), " +
        "products AS " + TENANT_DB + ".GOLD.DIM_PRODUCT PRIMARY KEY (PRODUCT_CODE) " +
      ") " +
      "RELATIONSHIPS ( " +
        "contracts(CUSTOMER_ID) REFERENCES customers, " +
        "contracts(product_line) REFERENCES products " +
      ") " +
      "FACTS ( " +
        "contracts.premium AS contracts." + premium_display_name + " " +
          "WITH SYNONYMS = (" + synonyms_list + ") " +
          "COMMENT = 'Premium amount using tenant display name' " +
      ") " +
      "DIMENSIONS ( " +
        "contracts.contract_status AS contracts.contract_status, " +
        "contracts.region AS contracts.region, " +
        "contracts.product_line AS contracts.product_line, " +
        "contracts.is_active AS contracts.is_active_now, " +
        "customers.customer_name AS customers.CUSTOMER_NAME, " +
        "products.product_name AS products.PRODUCT_NAME" + custom_dims + " " +
      ") " +
      "METRICS ( " +
        "contracts.contract_count AS COUNT(DISTINCT contracts.CONTRACT_ID), " +
        "contracts.total_premium AS SUM(contracts." + premium_display_name + ") " +
      ") " +
      "COMMENT = 'Regenerated by REGENERATE_SEMANTIC_VIEWS procedure' " +
      "AI_SQL_GENERATION 'Premium field is called " + premium_display_name + ".'";
    
    snowflake.execute({sqlText: ddl});
    
    return "Semantic views regenerated for " + TENANT_DB + " with premium=" + premium_display_name + ", synonyms=[" + synonyms_list + "]" + (custom_dims ? ", custom fields added" : "");
$$;


-- Procedure to regenerate cross-tenant views (maps tenant names back to canonical)
CREATE OR REPLACE PROCEDURE REGENERATE_CROSS_TENANT_VIEWS()
RETURNS VARCHAR
LANGUAGE JAVASCRIPT
EXECUTE AS CALLER
AS
$$
    // Get premium display_name from demo tenant
    var stmt = snowflake.createStatement({
        sqlText: "SELECT display_name FROM DEMO_ANVA_TENANT_DB.SILVER.ENTITY_MAPPING WHERE canonical_attribute = 'PREMIUM_AMOUNT' AND is_active = TRUE"
    });
    var rs = stmt.execute();
    rs.next();
    var premium_col = rs.getColumnValue(1);
    
    // Rebuild cross-tenant view mapping tenant column to canonical name
    var ddl = "CREATE OR REPLACE SECURE VIEW DEMO_ANVA_ANALYTICS.CROSS_TENANT.ALL_CONTRACTS AS " +
    "SELECT " +
        "'TENANT_DEMO' AS TENANT_ID, " +
        "CONTRACT_ID, " +
        "CUSTOMER_ID, " +
        premium_col + " AS PREMIUM_AMOUNT, " +
        "contract_status AS CONTRACT_STATUS, " +
        "effective_date AS EFFECTIVE_DATE, " +
        "expiry_date AS EXPIRY_DATE, " +
        "product_line AS PRODUCT_LINE, " +
        "region AS REGION, " +
        "branch AS BRANCH, " +
        "is_active_now AS IS_ACTIVE_NOW, " +
        "snapshot_as_of AS SNAPSHOT_AS_OF " +
    "FROM DEMO_ANVA_TENANT_DB.GOLD.CONTRACT_SNAPSHOT";
    
    snowflake.execute({sqlText: ddl});
    
    return "Cross-tenant views regenerated - mapped " + premium_col + " to PREMIUM_AMOUNT";
$$;


-- ############################################################################
-- SECTION 12: INITIAL GOLD AND SEMANTIC LAYER GENERATION
-- ############################################################################

-- Generate initial Gold layer
CALL DEMO_ANVA_CONTROL.PROCEDURES.REGENERATE_GOLD_VIEWS('DEMO_ANVA_TENANT_DB');

-- Generate initial Semantic layer
CALL DEMO_ANVA_CONTROL.PROCEDURES.REGENERATE_SEMANTIC_VIEWS('DEMO_ANVA_TENANT_DB');

-- Generate initial Cross-tenant views
CALL DEMO_ANVA_CONTROL.PROCEDURES.REGENERATE_CROSS_TENANT_VIEWS();


-- ############################################################################
-- SECTION 13: CONSUME INITIAL STREAM (MARK AS PROCESSED)
-- ############################################################################

USE SCHEMA DEMO_ANVA_TENANT_DB.SILVER;

CREATE OR REPLACE TEMP TABLE _consumed AS 
SELECT * FROM MAPPING_CHANGES_STREAM;


-- ############################################################################
-- SETUP COMPLETE
-- ############################################################################

SELECT '=== SETUP COMPLETE ===' AS status;

SELECT 'Databases created: DEMO_ANVA_CONTROL, DEMO_ANVA_TENANT_DB, DEMO_ANVA_ANALYTICS' AS info
UNION ALL
SELECT 'Warehouses created: DEMO_ANVA_TRANSFORM_WH, DEMO_ANVA_ANALYTICS_WH'
UNION ALL
SELECT 'Tables: ENTITY_MAPPING, DIM_CUSTOMER, DIM_PRODUCT, CONTRACT_ENTITY_V1'
UNION ALL
SELECT 'Dynamic Table: CONTRACT_SNAPSHOT'
UNION ALL
SELECT 'Semantic View: CONTRACT_PHOTOGRAPH_SV'
UNION ALL
SELECT 'Procedures: REGENERATE_GOLD_VIEWS, REGENERATE_SEMANTIC_VIEWS, REGENERATE_CROSS_TENANT_VIEWS'
UNION ALL
SELECT 'Stream: MAPPING_CHANGES_STREAM';
