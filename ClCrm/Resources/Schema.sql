CREATE TABLE customers (
          id TEXT PRIMARY KEY, customer_no TEXT NOT NULL UNIQUE,
          name TEXT NOT NULL CHECK(length(trim(name)) > 0), name_key TEXT NOT NULL,
          province TEXT NOT NULL, city TEXT NOT NULL, district TEXT NOT NULL DEFAULT '',
          address TEXT NOT NULL DEFAULT '', short_name TEXT NOT NULL DEFAULT '',
          source TEXT NOT NULL DEFAULT '', note TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT, record_version INTEGER NOT NULL DEFAULT 1);

CREATE TABLE customer_aliases (
          id TEXT PRIMARY KEY, customer_id TEXT NOT NULL REFERENCES customers(id),
          name TEXT NOT NULL, recorded_at TEXT NOT NULL);

CREATE TABLE categories (
          id TEXT PRIMARY KEY, name TEXT NOT NULL, kind TEXT NOT NULL DEFAULT 'general',
          enabled INTEGER NOT NULL DEFAULT 1, sort_order INTEGER NOT NULL DEFAULT 0,
          created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT, record_version INTEGER NOT NULL DEFAULT 1);

CREATE TABLE customer_categories (
          customer_id TEXT NOT NULL REFERENCES customers(id),
          category_id TEXT NOT NULL REFERENCES categories(id),
          PRIMARY KEY(customer_id, category_id));

CREATE TABLE contacts (
          id TEXT PRIMARY KEY, customer_id TEXT NOT NULL REFERENCES customers(id),
          name TEXT NOT NULL DEFAULT '', phone TEXT NOT NULL DEFAULT '',
          phone_key TEXT NOT NULL DEFAULT '', position TEXT NOT NULL DEFAULT '',
          wechat TEXT NOT NULL DEFAULT '', is_primary INTEGER NOT NULL DEFAULT 0,
          created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT, record_version INTEGER NOT NULL DEFAULT 1, CHECK(length(trim(name)) > 0 OR length(trim(phone)) > 0));

CREATE UNIQUE INDEX one_primary_contact
          ON contacts(customer_id) WHERE is_primary = 1 AND deleted_at IS NULL;

CREATE TABLE purchases (
          id TEXT PRIMARY KEY, customer_id TEXT NOT NULL REFERENCES customers(id),
          contact_id TEXT REFERENCES contacts(id), category_id TEXT NOT NULL REFERENCES categories(id),
          purchased_on TEXT NOT NULL, item_name TEXT NOT NULL, content TEXT NOT NULL,
          status TEXT NOT NULL CHECK(status IN ('pending','confirmed')),
          specification TEXT NOT NULL DEFAULT '', quantity_text TEXT NOT NULL DEFAULT '',
          unit TEXT NOT NULL DEFAULT '', amount_text TEXT NOT NULL DEFAULT '',
          contract_no TEXT NOT NULL DEFAULT '', delivery_status TEXT NOT NULL DEFAULT '',
          note TEXT NOT NULL DEFAULT '', details_json TEXT NOT NULL DEFAULT '{}', created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT, record_version INTEGER NOT NULL DEFAULT 1);

CREATE TABLE interactions (
          id TEXT PRIMARY KEY, customer_id TEXT NOT NULL REFERENCES customers(id),
          contact_id TEXT REFERENCES contacts(id), occurred_at TEXT NOT NULL,
          method TEXT NOT NULL, content TEXT NOT NULL,
          source_task_id TEXT UNIQUE, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT, record_version INTEGER NOT NULL DEFAULT 1);

CREATE TABLE tasks (
          id TEXT PRIMARY KEY, customer_id TEXT NOT NULL REFERENCES customers(id),
          contact_id TEXT REFERENCES contacts(id), title TEXT NOT NULL, planned_at TEXT NOT NULL,
          status TEXT NOT NULL CHECK(status IN ('pending','completed','canceled')),
          completed_at TEXT, canceled_at TEXT, source_interaction_id TEXT REFERENCES interactions(id),
          result_interaction_id TEXT REFERENCES interactions(id), created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT, record_version INTEGER NOT NULL DEFAULT 1);

CREATE TABLE task_changes (
          id TEXT PRIMARY KEY, task_id TEXT NOT NULL REFERENCES tasks(id),
          old_planned_at TEXT NOT NULL, new_planned_at TEXT NOT NULL,
          changed_at TEXT NOT NULL, reason TEXT NOT NULL DEFAULT '');

CREATE TABLE app_settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);

CREATE TABLE operation_events (
          id TEXT PRIMARY KEY, type TEXT NOT NULL, object_id TEXT,
          occurred_at TEXT NOT NULL, summary TEXT NOT NULL);

CREATE INDEX contacts_customer ON contacts(customer_id);

CREATE INDEX contacts_phone ON contacts(phone_key);

CREATE INDEX customers_region ON customers(province,city,district);

CREATE INDEX aliases_customer ON customer_aliases(customer_id);

CREATE INDEX interactions_customer_time ON interactions(customer_id,occurred_at);

CREATE INDEX interactions_time ON interactions(occurred_at);

CREATE INDEX tasks_due ON tasks(status,planned_at);

CREATE INDEX tasks_customer ON tasks(customer_id,status,planned_at);

CREATE INDEX purchases_customer ON purchases(customer_id,purchased_on);

ALTER TABLE customers ADD COLUMN party_type TEXT NOT NULL DEFAULT 'unspecified';

ALTER TABLE customers ADD COLUMN country_code TEXT NOT NULL DEFAULT '';

ALTER TABLE customers ADD COLUMN postal_code TEXT NOT NULL DEFAULT '';

ALTER TABLE contacts ADD COLUMN email TEXT NOT NULL DEFAULT '';

ALTER TABLE contacts ADD COLUMN note TEXT NOT NULL DEFAULT '';

ALTER TABLE contacts ADD COLUMN phone_region TEXT NOT NULL DEFAULT '';

ALTER TABLE contacts ADD COLUMN extension TEXT NOT NULL DEFAULT '';

CREATE TABLE product_categories (
    id TEXT PRIMARY KEY, parent_id TEXT REFERENCES product_categories(id),
    name TEXT NOT NULL, name_key TEXT NOT NULL, sort_order INTEGER NOT NULL DEFAULT 0,
    enabled INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT, record_version INTEGER NOT NULL DEFAULT 1);

CREATE UNIQUE INDEX product_category_sibling ON product_categories(
    COALESCE(parent_id,''),name_key) WHERE deleted_at IS NULL;

CREATE TABLE products (
    id TEXT PRIMARY KEY, code TEXT NOT NULL DEFAULT '', code_key TEXT NOT NULL DEFAULT '',
    name TEXT NOT NULL, product_type TEXT NOT NULL DEFAULT 'physical',
    product_category_id TEXT REFERENCES product_categories(id),
    business_category_id TEXT REFERENCES categories(id), specification TEXT NOT NULL DEFAULT '',
    unit TEXT NOT NULL DEFAULT '', price_text TEXT NOT NULL DEFAULT '',
    currency_code TEXT NOT NULL DEFAULT '', note TEXT NOT NULL DEFAULT '',
    enabled INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT, record_version INTEGER NOT NULL DEFAULT 1);

CREATE UNIQUE INDEX product_code ON products(code_key) WHERE code_key<>'' AND deleted_at IS NULL;

CREATE INDEX product_category ON products(product_category_id,enabled);

CREATE TABLE regions (
    id TEXT PRIMARY KEY, country_code TEXT NOT NULL, parent_id TEXT REFERENCES regions(id),
    name TEXT NOT NULL, latin_name TEXT NOT NULL DEFAULT '', source_key TEXT NOT NULL,
    depth INTEGER NOT NULL, dataset_version TEXT NOT NULL);

CREATE INDEX region_parent ON regions(country_code,parent_id);

ALTER TABLE customers ADD COLUMN region_id TEXT REFERENCES regions(id);

CREATE INDEX customer_country_region ON customers(country_code,region_id);

ALTER TABLE purchases ADD COLUMN product_id TEXT REFERENCES products(id);

ALTER TABLE purchases ADD COLUMN product_code TEXT NOT NULL DEFAULT '';

ALTER TABLE purchases ADD COLUMN currency_code TEXT NOT NULL DEFAULT '';

CREATE INDEX purchase_product ON purchases(product_id);

CREATE TABLE customer_address_history (
    id TEXT PRIMARY KEY, customer_id TEXT NOT NULL REFERENCES customers(id),
    changed_at TEXT NOT NULL, snapshot_json TEXT NOT NULL);

CREATE INDEX address_history_customer ON customer_address_history(customer_id,changed_at);

ALTER TABLE customers ADD COLUMN lifecycle TEXT NOT NULL DEFAULT 'unclassified';

ALTER TABLE customers ADD COLUMN followup_days INTEGER NOT NULL DEFAULT 30;

CREATE TABLE opportunities (
    id TEXT PRIMARY KEY, customer_id TEXT NOT NULL REFERENCES customers(id),
    title TEXT NOT NULL, stage TEXT NOT NULL, amount_minor INTEGER NOT NULL,
    currency_code TEXT NOT NULL, probability INTEGER NOT NULL,
    expected_on TEXT NOT NULL, loss_reason TEXT NOT NULL DEFAULT '', note TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT,
    record_version INTEGER NOT NULL DEFAULT 1);

CREATE TABLE customer_tags (
    customer_id TEXT NOT NULL REFERENCES customers(id), tag TEXT NOT NULL,
    PRIMARY KEY(customer_id,tag));

CREATE TABLE customer_segments (
    id TEXT PRIMARY KEY, name TEXT NOT NULL UNIQUE, rule_json TEXT NOT NULL,
    created_at TEXT NOT NULL);

CREATE INDEX opportunities_customer ON opportunities(customer_id,stage,expected_on);

CREATE INDEX customer_tags_tag ON customer_tags(tag,customer_id);

CREATE TABLE custom_field_definitions (
    id TEXT PRIMARY KEY,
    entity_type TEXT NOT NULL CHECK(entity_type IN ('customer','contact','product')),
    value_type TEXT NOT NULL CHECK(value_type IN ('text','decimal','date','boolean')),
    default_locale TEXT NOT NULL CHECK(default_locale IN ('zh-Hans','zh-Hant','en','ja','ko')),
    labels_json TEXT NOT NULL,
    enabled INTEGER NOT NULL DEFAULT 1 CHECK(enabled IN (0,1)),
    sort_order INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
    record_version INTEGER NOT NULL DEFAULT 1 CHECK(record_version > 0));

CREATE INDEX custom_fields_entity ON custom_field_definitions(entity_type,sort_order,id);

ALTER TABLE customers ADD COLUMN custom_values_json TEXT NOT NULL DEFAULT '{}';

ALTER TABLE contacts ADD COLUMN custom_values_json TEXT NOT NULL DEFAULT '{}';

ALTER TABLE products ADD COLUMN custom_values_json TEXT NOT NULL DEFAULT '{}';

CREATE TABLE purchase_expiry_plans (
    id TEXT PRIMARY KEY, purchase_id TEXT NOT NULL REFERENCES purchases(id),
    task_id TEXT NOT NULL UNIQUE REFERENCES tasks(id),
    kind TEXT NOT NULL CHECK(kind IN ('license','maintenance')),
    expires_on TEXT NOT NULL, created_at TEXT NOT NULL,
    UNIQUE(purchase_id,kind,expires_on));

CREATE TABLE purchase_renewals (
    id TEXT PRIMARY KEY, purchase_id TEXT NOT NULL REFERENCES purchases(id),
    kind TEXT NOT NULL CHECK(kind IN ('license','maintenance')),
    previous_expires_on TEXT NOT NULL, new_expires_on TEXT NOT NULL,
    effective_on TEXT NOT NULL, note TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL,
    purchase_version_before INTEGER NOT NULL CHECK(purchase_version_before>=1),
    UNIQUE(purchase_id,purchase_version_before));

CREATE INDEX purchase_renewals_history ON purchase_renewals(purchase_id,created_at,id);

CREATE INDEX purchase_expiry_plans_history ON purchase_expiry_plans(purchase_id,created_at,id);
