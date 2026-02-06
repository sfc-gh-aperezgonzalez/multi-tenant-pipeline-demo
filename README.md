# Multi-Tenant Pipeline Demo

A demonstration of dynamic schema evolution for multi-tenant SaaS applications using Snowflake.

## The Problem

In multi-tenant SaaS applications, each tenant may want to:
- Rename standard fields to match their terminology
- Add custom fields specific to their business needs

Traditional approaches require manual SQL changes for each tenant customization, which doesn't scale.

## The Solution

**Two-name strategy** for every field:
- `display_name` - What the tenant sees, can rename anytime
- `canonical_attribute` - Stable internal ID, never changes

When a tenant renames a field:
1. App updates `display_name` in `ENTITY_MAPPING` table
2. Nightly task detects change via Snowflake stream
3. Stored procedures regenerate Gold/Semantic layers with new names
4. Zero manual work, zero AI inference

## Prerequisites

- Snowflake account with `ACCOUNTADMIN` role (or equivalent privileges to create databases/warehouses)
- Snowflake worksheet or SQL client

## Quick Start

### 1. Run Setup

Execute `setup.sql` in your Snowflake account:

```sql
-- In Snowsight, open a new worksheet and paste the contents of setup.sql
-- Or use SnowSQL:
snowsql -f setup.sql
```

This creates:
- **Warehouses**: `DEMO_ANVA_TRANSFORM_WH`, `DEMO_ANVA_ANALYTICS_WH`
- **Databases**: `DEMO_ANVA_CONTROL`, `DEMO_ANVA_TENANT_DB`, `DEMO_ANVA_ANALYTICS`
- **Tables**: `ENTITY_MAPPING`, `DIM_CUSTOMER`, `DIM_PRODUCT`, `CONTRACT_ENTITY_V1`
- **Dynamic Table**: `CONTRACT_SNAPSHOT`
- **Semantic View**: `CONTRACT_PHOTOGRAPH_SV`
- **Procedures**: `REGENERATE_GOLD_VIEWS`, `REGENERATE_SEMANTIC_VIEWS`, `REGENERATE_CROSS_TENANT_VIEWS`

### 2. Run the Demo

Execute `demo.sql` section by section to walk through:

1. **Section 0**: Reset to clean state
2. **Section 1**: Explore the mapping table (two names per field)
3. **Section 2**: See current tenant view
4. **Section 3**: Tenant renames a field
5. **Section 4**: Stored procedures regenerate all layers
6. **Section 5**: Tenant sees new names everywhere
7. **Section 6**: Tenant adds a custom field
8. **Section 7**: Cross-tenant analytics still work

### 3. Test with Cortex Analyst

After running the demo, test natural language queries:

1. Go to **Snowsight** > **AI & ML** > **Cortex Analyst**
2. Select the semantic view: `DEMO_ANVA_TENANT_DB.SEMANTIC.CONTRACT_PHOTOGRAPH_SV`
3. Ask questions like:
   - "What is the total annual premium by region?"
   - "Show me active contracts by product line"
   - "Which customers have the highest premiums?"

### 4. Create a Cortex Agent (Optional)

To demo conversational AI with the semantic view:

#### Step 1: Navigate to Cortex Agent
1. In Snowsight, click **AI & ML** in the left sidebar
2. Click **Cortex Agents**
3. Click **+ Create Agent**

#### Step 2: Configure the Agent
1. **Name**: `DEMO_CONTRACT_ASSISTANT`
2. **Database**: `DEMO_ANVA_TENANT_DB`
3. **Schema**: `SEMANTIC`
4. **Warehouse**: `DEMO_ANVA_ANALYTICS_WH`

#### Step 3: Add Tools
1. Click **Add Tool**
2. Select **Cortex Analyst** as the tool type
3. Configure the tool:
   - **Tool Name**: `contract_analyst`
   - **Semantic View**: `DEMO_ANVA_TENANT_DB.SEMANTIC.CONTRACT_PHOTOGRAPH_SV`
   - **Description**: "Answers questions about insurance contracts, premiums, and customers"
4. Click **Save**

#### Step 4: Set System Prompt
Add a system prompt like:
```
You are a helpful insurance analytics assistant. You help users analyze contract data, 
understand premium distributions, and answer questions about customers and products.
When asked about premiums, use the annual_premium field.
Be concise and provide relevant insights.
```

#### Step 5: Test the Agent
1. Click **Create Agent**
2. In the chat interface, ask:
   - "What's our total premium by region?"
   - "Show me the top 5 customers by contract value"
   - "How many active contracts do we have?"

### 5. Cleanup

When done, run `destroy.sql` to remove all demo objects:

```sql
-- In Snowsight, paste the contents of destroy.sql
-- Or use SnowSQL:
snowsql -f destroy.sql
```

## Architecture

```
DEMO_ANVA_CONTROL (Control Plane)
└── PROCEDURES
    ├── REGENERATE_GOLD_VIEWS()
    ├── REGENERATE_SEMANTIC_VIEWS()
    └── REGENERATE_CROSS_TENANT_VIEWS()

DEMO_ANVA_TENANT_DB (Tenant Data Plane)
├── SILVER
│   ├── ENTITY_MAPPING (field name mappings)
│   ├── CONTRACT_ENTITY_V1 (contracts with CUSTOM_FIELDS variant)
│   ├── DIM_CUSTOMER
│   └── DIM_PRODUCT
├── GOLD
│   ├── CONTRACT_SNAPSHOT (Dynamic Table - regenerated with display_names)
│   ├── DIM_CUSTOMER (view)
│   └── DIM_PRODUCT (view)
└── SEMANTIC
    └── CONTRACT_PHOTOGRAPH_SV (Semantic View for Cortex Analyst)

DEMO_ANVA_ANALYTICS (Cross-Tenant Analytics)
└── CROSS_TENANT
    └── ALL_CONTRACTS (maps display_name -> canonical_attribute)
```

## Key Files

| File | Description |
|------|-------------|
| `setup.sql` | Creates all demo objects and sample data |
| `demo.sql` | Interactive demo script with talking points |
| `destroy.sql` | Removes all demo objects |

## How It Works

### Entity Mapping Table

The `ENTITY_MAPPING` table is the source of truth for field names:

| display_name | canonical_attribute | Description |
|--------------|---------------------|-------------|
| `premium_amount` | `PREMIUM_AMOUNT` | Default (same names) |
| `annual_premium` | `PREMIUM_AMOUNT` | After tenant rename |

### Stored Procedures

1. **REGENERATE_GOLD_VIEWS**: Reads `display_name` from `ENTITY_MAPPING`, rebuilds Dynamic Table with tenant's column names
2. **REGENERATE_SEMANTIC_VIEWS**: Rebuilds Semantic View with tenant's terminology + synonyms
3. **REGENERATE_CROSS_TENANT_VIEWS**: Maps `display_name` back to `canonical_attribute` for internal analytics

### Custom Fields

Tenants can add custom fields that:
1. Are stored in the `CUSTOM_FIELDS` variant column
2. Are registered in `ENTITY_MAPPING` with `is_custom_field = TRUE`
3. Automatically appear in Gold and Semantic layers after regeneration

## Support

For questions or issues, contact your Snowflake account team.
