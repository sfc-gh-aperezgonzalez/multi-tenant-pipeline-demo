-- ============================================================================
-- MULTI-TENANT PIPELINE DEMO - INTERACTIVE DEMO SCRIPT
-- ============================================================================
-- 
-- THE PROBLEM WE'RE SOLVING:
-- --------------------------
-- Multi-tenant SaaS = each tenant can rename fields, add custom fields.
-- How do you keep reporting stable without manual intervention?
--
-- THE SOLUTION:
-- -------------
-- Two-name strategy:
--   - "display_name" -> What the tenant sees, can rename anytime
--   - "canonical_attribute" -> Stable internal ID, never changes
--
-- When tenant renames a field:
--   1. App updates display_name in ENTITY_MAPPING table
--   2. Nightly task detects change via stream
--   3. Stored procedures regenerate Gold/Semantic with new names
--   4. Zero manual work, zero AI inference
--
-- Duration: ~10 minutes
-- ============================================================================


-- ############################################################################
-- SECTION 0: RESET TO CLEAN STATE (run this before each demo!)
-- ############################################################################

USE DATABASE DEMO_ANVA_TENANT_DB;
USE SCHEMA DEMO_ANVA_TENANT_DB.SILVER;
USE WAREHOUSE DEMO_ANVA_TRANSFORM_WH;

-- Reset premium field to match canonical (no prior renames)
UPDATE DEMO_ANVA_TENANT_DB.SILVER.ENTITY_MAPPING
SET display_name = 'premium_amount', display_label = 'Premium Amount'
WHERE canonical_attribute = 'PREMIUM_AMOUNT' AND is_active = TRUE;

-- Remove any custom fields from previous demos
DELETE FROM DEMO_ANVA_TENANT_DB.SILVER.ENTITY_MAPPING 
WHERE is_custom_field = TRUE;

-- Regenerate all layers using stored procedures (order matters!)
CALL DEMO_ANVA_CONTROL.PROCEDURES.REGENERATE_GOLD_VIEWS('DEMO_ANVA_TENANT_DB');
CALL DEMO_ANVA_CONTROL.PROCEDURES.REGENERATE_SEMANTIC_VIEWS('DEMO_ANVA_TENANT_DB');
CALL DEMO_ANVA_CONTROL.PROCEDURES.REGENERATE_CROSS_TENANT_VIEWS();

-- Consume any stream changes from reset
CREATE OR REPLACE TEMP TABLE DEMO_ANVA_TENANT_DB.SILVER._consumed AS 
SELECT * FROM DEMO_ANVA_TENANT_DB.SILVER.MAPPING_CHANGES_STREAM;

SELECT 'DEMO RESET COMPLETE - All names aligned' AS status;


-- ############################################################################
-- SECTION 1: THE MAPPING TABLE - TWO NAMES FOR EVERY FIELD
-- ############################################################################
--
-- STORY: "Every field has TWO names. Right now, they're the same - 
--         because this tenant hasn't customized anything yet."
-- ############################################################################

-- [EXECUTE] Show the mapping table - notice display_name = canonical_attribute
-- TALKING POINT: "See? Both columns have the same values. This is a fresh tenant."

SELECT 
    display_name        AS "display_name (tenant sees this)",
    canonical_attribute AS "canonical_attribute (internal, never changes)"
FROM DEMO_ANVA_TENANT_DB.SILVER.ENTITY_MAPPING
WHERE target_table = 'CONTRACT_ENTITY_V1' 
  AND is_active = TRUE
  AND canonical_attribute IN ('PREMIUM_AMOUNT', 'CONTRACT_STATUS', 'EFFECTIVE_DATE', 'PRODUCT_LINE', 'REGION')
ORDER BY mapping_id;

-- [PAUSE AND EXPLAIN]
-- "Right now, display_name = canonical_attribute for everything.
--  This is the default state - no customizations yet.
--  
--  But what happens when the tenant wants to rename 'premium_amount' 
--  to something more specific like 'annual_premium'?
--  
--  In the old world: manual SQL changes everywhere.
--  In this architecture: just update display_name, stored procedures do the rest."


-- ############################################################################
-- SECTION 2: WHAT THE TENANT SEES TODAY
-- ############################################################################
--
-- STORY: "Let's see the tenant's Gold layer. Column names come from display_name."
-- ############################################################################

-- [EXECUTE] Show current Gold layer
-- TALKING POINT: "Column is called PREMIUM_AMOUNT - matches the default display_name"

SELECT 
    CONTRACT_ID,
    PREMIUM_AMOUNT,  -- <-- Comes from display_name in ENTITY_MAPPING
    CONTRACT_STATUS,
    PRODUCT_LINE,
    REGION
FROM DEMO_ANVA_TENANT_DB.GOLD.CONTRACT_SNAPSHOT
WHERE IS_ACTIVE_NOW = TRUE
LIMIT 5;

-- [EXECUTE] Show sample analytics
-- TALKING POINT: "All reports use this default terminology"

SELECT 
    PRODUCT_LINE,
    COUNT(*) AS contracts,
    SUM(PREMIUM_AMOUNT) AS total_premium
FROM DEMO_ANVA_TENANT_DB.GOLD.CONTRACT_SNAPSHOT
WHERE IS_ACTIVE_NOW = TRUE
GROUP BY PRODUCT_LINE
ORDER BY total_premium DESC;


-- ############################################################################
-- SECTION 3: TENANT RENAMES A FIELD
-- ############################################################################
--
-- STORY: "Now the tenant decides they want to call it 'annual_premium' instead.
--         They go to the app UI and click rename.
--         Behind the scenes, we just update display_name..."
-- ############################################################################

-- [EXECUTE] Show BEFORE state
-- TALKING POINT: "Here's the current state - both names are 'premium_amount'"

SELECT 
    '>>> BEFORE RENAME <<<' AS status,
    display_name AS "display_name",
    canonical_attribute AS "canonical_attribute"
FROM DEMO_ANVA_TENANT_DB.SILVER.ENTITY_MAPPING
WHERE canonical_attribute = 'PREMIUM_AMOUNT'
  AND is_active = TRUE;

-- [EXECUTE] Tenant renames the field via app UI
-- TALKING POINT: "This is the ONLY change. One UPDATE to display_name."

UPDATE DEMO_ANVA_TENANT_DB.SILVER.ENTITY_MAPPING
SET 
    display_name = 'annual_premium',
    display_label = 'Annual Premium'
WHERE canonical_attribute = 'PREMIUM_AMOUNT' 
  AND is_active = TRUE;

-- [EXECUTE] Show AFTER state
-- TALKING POINT: "Now they're DIFFERENT. display_name changed, canonical_attribute didn't."

SELECT 
    '>>> AFTER RENAME <<<' AS status,
    display_name AS "display_name (CHANGED!)",
    canonical_attribute AS "canonical_attribute (SAME)"
FROM DEMO_ANVA_TENANT_DB.SILVER.ENTITY_MAPPING
WHERE canonical_attribute = 'PREMIUM_AMOUNT'
  AND is_active = TRUE;

-- [EXECUTE] Stream detected the changes
-- TALKING POINT: "Snowflake streams track changes to the mapping table automatically"

SELECT 
    CASE WHEN SYSTEM$STREAM_HAS_DATA('DEMO_ANVA_TENANT_DB.SILVER.MAPPING_CHANGES_STREAM') 
         THEN 'Changes detected - nightly task will call stored procedures'
         ELSE 'No changes'
    END AS stream_status;


-- ############################################################################
-- SECTION 4: AUTOMATIC REGENERATION (STORED PROCEDURES)
-- ############################################################################
--
-- STORY: "At 2 AM, the nightly task runs. It calls our stored procedures
--         which read from ENTITY_MAPPING and regenerate everything."
-- ############################################################################

-- [EXECUTE] Call REGENERATE_GOLD_VIEWS - rebuilds Dynamic Table with new column names
-- TALKING POINT: "This procedure reads display_name from ENTITY_MAPPING and rebuilds Gold"

CALL DEMO_ANVA_CONTROL.PROCEDURES.REGENERATE_GOLD_VIEWS('DEMO_ANVA_TENANT_DB');

-- [EXECUTE] Call REGENERATE_SEMANTIC_VIEWS - rebuilds Semantic View
-- TALKING POINT: "This procedure rebuilds the Semantic View for Cortex Analyst"

CALL DEMO_ANVA_CONTROL.PROCEDURES.REGENERATE_SEMANTIC_VIEWS('DEMO_ANVA_TENANT_DB');

-- [EXECUTE] Call REGENERATE_CROSS_TENANT_VIEWS - maps tenant names back to canonical
-- TALKING POINT: "This procedure updates cross-tenant views, mapping display_name -> canonical_attribute"

CALL DEMO_ANVA_CONTROL.PROCEDURES.REGENERATE_CROSS_TENANT_VIEWS();

-- Consume stream (marks changes as processed)
CREATE OR REPLACE TEMP TABLE DEMO_ANVA_TENANT_DB.SILVER._consumed AS
SELECT * FROM DEMO_ANVA_TENANT_DB.SILVER.MAPPING_CHANGES_STREAM;


-- ############################################################################
-- SECTION 5: TENANT'S NEW VIEW
-- ############################################################################
--
-- STORY: "Next morning, the tenant logs in. Everything uses their NEW names."
-- ############################################################################

-- [EXECUTE] Query Gold - see the NEW column name
-- TALKING POINT: "Look! The column is now ANNUAL_PREMIUM, not premium_amount"

SELECT 
    CONTRACT_ID,
    ANNUAL_PREMIUM,         -- <-- display_name changed from premium_amount!
    CONTRACT_STATUS,
    PRODUCT_LINE
FROM DEMO_ANVA_TENANT_DB.GOLD.CONTRACT_SNAPSHOT
LIMIT 5;

-- [EXECUTE] Analytics work with new names
-- TALKING POINT: "All reports now use 'annual_premium' automatically"

SELECT 
    PRODUCT_LINE,
    COUNT(*) AS contracts,
    SUM(ANNUAL_PREMIUM) AS total_annual_premium
FROM DEMO_ANVA_TENANT_DB.GOLD.CONTRACT_SNAPSHOT
WHERE IS_ACTIVE_NOW = TRUE
GROUP BY PRODUCT_LINE
ORDER BY total_annual_premium DESC;

-- [EXPLAIN]
-- "Now you can test Cortex Analyst via Snowsight!
--  Go to AI & ML > Cortex Analyst and select the CONTRACT_PHOTOGRAPH_SV semantic view.
--  Ask: 'What is the total annual premium by region?'
--  It will generate SQL using the new column name: annual_premium"


-- ############################################################################
-- SECTION 6: TENANT ADDS A CUSTOM FIELD
-- ############################################################################
--
-- STORY: "Now the tenant wants to track a new field that doesn't exist in the
--         standard schema - a 'risk_score' from their underwriting system.
--         They add it via the app UI, and the system surfaces it automatically."
-- ############################################################################

-- [EXECUTE] Tenant adds a custom field via app UI (inserts into ENTITY_MAPPING)
-- TALKING POINT: "This creates a mapping for a field stored in CUSTOM_FIELDS variant"

INSERT INTO DEMO_ANVA_TENANT_DB.SILVER.ENTITY_MAPPING (
    source_table, source_column, json_path,
    target_table, target_column, target_data_type,
    display_name, display_label,
    canonical_attribute, canonical_domain,
    is_custom_field, is_active, version
) VALUES (
    'UNDERWRITING_SYSTEM', 'RISK_SCORE', 'CUSTOM_FIELDS:risk_score',
    'CONTRACT_ENTITY_V1', 'CUSTOM_FIELDS', 'NUMBER',
    'underwriting_risk_score', 'Underwriting Risk Score',
    'CUSTOM_RISK_SCORE', 'CONTRACT',
    TRUE, TRUE, 'v1'
);

-- [EXECUTE] Add risk_score data to CUSTOM_FIELDS in Silver table
-- TALKING POINT: "The underwriting system syncs risk scores into CUSTOM_FIELDS"

UPDATE DEMO_ANVA_TENANT_DB.SILVER.CONTRACT_ENTITY_V1
SET CUSTOM_FIELDS = OBJECT_INSERT(COALESCE(CUSTOM_FIELDS, OBJECT_CONSTRUCT()), 'risk_score', 
    CASE 
        WHEN PRODUCT_CODE = 'PROP-COMM' THEN UNIFORM(70, 95, RANDOM())
        WHEN PRODUCT_CODE LIKE 'LIAB%' THEN UNIFORM(60, 85, RANDOM())
        WHEN PRODUCT_CODE LIKE 'MOTOR%' THEN UNIFORM(50, 90, RANDOM())
        ELSE UNIFORM(65, 88, RANDOM())
    END,
    TRUE)
WHERE _IS_CURRENT = TRUE;

-- [EXECUTE] Show the new custom field in ENTITY_MAPPING
-- TALKING POINT: "See the new row? It maps CUSTOM_FIELDS:risk_score to 'underwriting_risk_score'"

SELECT 
    display_name AS "display_name",
    canonical_attribute AS "canonical_attribute",
    json_path AS "json_path (where data lives)"
FROM DEMO_ANVA_TENANT_DB.SILVER.ENTITY_MAPPING
WHERE is_custom_field = TRUE AND is_active = TRUE;

-- [EXECUTE] Regenerate Gold - now includes custom field
-- TALKING POINT: "Same procedure, but now it reads the custom field too"

CALL DEMO_ANVA_CONTROL.PROCEDURES.REGENERATE_GOLD_VIEWS('DEMO_ANVA_TENANT_DB');

-- [EXECUTE] Regenerate Semantic View - custom field becomes a dimension
-- TALKING POINT: "Cortex Analyst can now query by risk score!"

CALL DEMO_ANVA_CONTROL.PROCEDURES.REGENERATE_SEMANTIC_VIEWS('DEMO_ANVA_TENANT_DB');

-- [EXECUTE] Query Gold - see the new custom column
-- TALKING POINT: "The custom field now appears as a first-class column"

SELECT 
    CONTRACT_ID,
    ANNUAL_PREMIUM,
    PRODUCT_LINE,
    UNDERWRITING_RISK_SCORE  -- <-- Custom field from CUSTOM_FIELDS variant!
FROM DEMO_ANVA_TENANT_DB.GOLD.CONTRACT_SNAPSHOT
LIMIT 5;

-- [PAUSE AND EXPLAIN]
-- "The tenant just added a completely new field without any DDL changes!
--  The stored procedure reads ENTITY_MAPPING, sees the custom field,
--  and extracts it from CUSTOM_FIELDS variant into a proper column."


-- ############################################################################
-- SECTION 7: CROSS-TENANT - WHY CANONICAL_ATTRIBUTE MATTERS
-- ############################################################################
--
-- STORY: "Meanwhile, internal analytics still work.
--         Cross-tenant views map display_name back to canonical_attribute."
-- ############################################################################

-- [EXECUTE] Cross-tenant view uses canonical_attribute (PREMIUM_AMOUNT)
-- TALKING POINT: "Internal analytics sees PREMIUM_AMOUNT - tenant renames don't break this"

SELECT 
    TENANT_ID,
    COUNT(*) AS contract_count,
    SUM(PREMIUM_AMOUNT) AS total_premium  -- canonical_attribute (always stable)
FROM DEMO_ANVA_ANALYTICS.CROSS_TENANT.ALL_CONTRACTS
GROUP BY TENANT_ID;

-- [PAUSE AND EXPLAIN]
-- "The cross-tenant view maps:
--    tenant's display_name (annual_premium) -> canonical_attribute (PREMIUM_AMOUNT)
--
--  So internal reports use PREMIUM_AMOUNT regardless of what each tenant calls it.
--  Tenant A could call it 'annual_premium', Tenant B could call it 'gwp' - 
--  cross-tenant analytics still work because they all map to PREMIUM_AMOUNT."


-- ############################################################################
-- KEY TAKEAWAYS
-- ############################################################################
--
-- Two names for every field:
--   - display_name -> Tenant's terminology (can rename anytime)
--   - canonical_attribute -> Stable internal ID (never changes)
--
-- Custom fields:
--   - Tenant adds new field -> INSERT into ENTITY_MAPPING with is_custom_field=TRUE
--   - Stored procedures extract from CUSTOM_FIELDS variant -> first-class column
--   - Zero DDL changes, automatically appears in Gold + Semantic layers
--
-- Flow:
--   1. Tenant renames/adds field in app UI
--   2. App updates ENTITY_MAPPING (UPDATE for rename, INSERT for new field)
--   3. Stream detects change
--   4. Nightly task calls stored procedures:
--      - REGENERATE_GOLD_VIEWS -> rebuilds Dynamic Table with new names + custom fields
--      - REGENERATE_SEMANTIC_VIEWS -> rebuilds Semantic View with synonyms + custom dims
--      - REGENERATE_CROSS_TENANT_VIEWS -> maps display_name -> canonical_attribute
--   5. Tenant sees their terminology everywhere
--   6. Cross-tenant analytics use canonical_attribute (unaffected)
--
-- Result: Hundreds of tenants, custom terminology + custom fields each, zero manual SQL work.
-- ############################################################################
