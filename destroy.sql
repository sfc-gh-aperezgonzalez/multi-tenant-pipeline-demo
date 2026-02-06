-- ============================================================================
-- MULTI-TENANT PIPELINE DEMO - CLEANUP SCRIPT
-- ============================================================================
-- This script removes ALL objects created by setup.sql.
-- Run this when you're done with the demo to clean up your account.
-- ============================================================================

USE ROLE ACCOUNTADMIN;

-- ############################################################################
-- SECTION 1: DROP DATABASES
-- ############################################################################

DROP DATABASE IF EXISTS DEMO_ANVA_CONTROL;
DROP DATABASE IF EXISTS DEMO_ANVA_TENANT_DB;
DROP DATABASE IF EXISTS DEMO_ANVA_ANALYTICS;


-- ############################################################################
-- SECTION 2: DROP WAREHOUSES
-- ############################################################################

DROP WAREHOUSE IF EXISTS DEMO_ANVA_TRANSFORM_WH;
DROP WAREHOUSE IF EXISTS DEMO_ANVA_ANALYTICS_WH;


-- ############################################################################
-- CLEANUP COMPLETE
-- ############################################################################

SELECT 'CLEANUP COMPLETE - All demo objects removed' AS status;

SELECT 'Databases dropped: DEMO_ANVA_CONTROL, DEMO_ANVA_TENANT_DB, DEMO_ANVA_ANALYTICS' AS info
UNION ALL
SELECT 'Warehouses dropped: DEMO_ANVA_TRANSFORM_WH, DEMO_ANVA_ANALYTICS_WH';
