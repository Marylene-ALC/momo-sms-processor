# MTN MoMo SMS Transaction Processing System

This project stores and organizes MTN Mobile Money (MoMo) SMS transaction data in a **MySQL** database and defines how that data is formatted as **JSON** for applications and APIs.

If you are new to databases or this project, here is how everything fits together:

* **Where the raw data starts:** An XML export containing `<sms>` tags. Each `<sms>` tag has attributes and a `body` message (such as transfers, payments, fees, balances, or alerts).
* **What this project does:** Turns those messages into structured tables in MySQL so you can search, filter, audit, and report on transactions reliably.
* **Where the database lives:** MySQL runs as a background service on your computer and stores the database in MySQL's own data folder (`/var/lib/mysql/momo_sms_processor/`), not as a separate database file inside this project folder. Your repository holds the **SQL scripts** (`database_setup.sql` and `crud_tests.sql`) that create and test the database.

---

## Repository Structure

```text
momo-sms-processor/
├── README.md                                 # Beginner-friendly guide, schema overview, and test commands
├── docs/
│   ├── erd_diagram.png                       # Visual diagram of tables and relationships (from Lucidchart)
│   └── design_justification.md               # Why the tables, keys, and rules were designed this way
├── database/
│   ├── database_setup.sql                    # Creates the database, 6 tables, rules, indexes, and sample rows
│   └── crud_tests.sql                        # Tests creating, reading, updating, deleting, and invalid data rules
└── examples/
    ├── json_schemas.json                     # JSON schemas and nested transaction examples
    └── sql_to_json_mapping.md                # How each SQL column maps to JSON fields
```

---

## Understanding the 6 Tables

The database is named `momo_sms_processor` and uses `InnoDB` (which supports foreign keys and safe transactions) and `utf8mb4_unicode_ci` (which supports special characters and text).

1. **`users`**: Stores people, merchants, utilities, agents, or system accounts involved in a transaction (`user_id`, `phone`, `display_name`, `user_type`).
   * *Why `phone` is not marked `UNIQUE`:* Some MoMo SMS messages hide part of a phone number (for example, `*********612`). Two different users can share the same last digits, so `phone` uses a regular index (`idx_users_phone`) instead of a unique lock.
2. **`transaction_categories`**: Stores transaction types (such as P2P transfer, merchant payment, airtime, or utility bill) and text/USSD patterns (`code_pattern`, such as `*165*S*`, `*164*S*`, `*113*R*`, or `*162*`).
3. **`transactions`**: The main table holding each parsed payment or transfer (`transaction_id`, `sender_user_id`, `recipient_user_id`, `category_id`, `amount`, `fee`, `currency`, `transaction_timestamp`, `status`, `balance_after`, `reference`, `raw_body`).
   * *Why `raw_body` is saved:* Keeping the original SMS text lets you audit results or re-parse data later if rules improve.
4. **`system_logs`**: Records what happened while processing XML data (such as `INFO`, `WARN`, or `ERROR` messages). It uses a normal counting ID (`1, 2, 3...` via `BIGINT AUTO_INCREMENT` on `log_id`) so logs stay in chronological order.
5. **`tag`**: Stores reusable labels (such as `Needs Review` or `Utility Bill`) with a unique `tag_name`.
6. **`transaction_tags`**: A junction (bridge) table connecting `transactions` and `tag` using `(transaction_id, tag_id)` and `tagged_at`, because one transaction can have many tags and one tag can be used on many transactions.

### How the Tables Connect (Relationships)

* **`users` -> `transactions` (One-to-Many, twice):** One user can be a `sender_user_id` on many transactions and a `recipient_user_id` on many transactions. Both columns can be `NULL` when an SMS only names one side.
* **`transaction_categories` -> `transactions` (One-to-Many):** One category (`category_id`) can group many transactions (`ON DELETE RESTRICT` prevents deleting a category that is still in use).
* **`transactions` -> `system_logs` (One-to-Many):** One transaction can have many log entries (`transaction_id` is nullable and uses `ON DELETE SET NULL` so logs are not lost if a transaction is deleted).
* **`transactions` <-> `tag` (Many-to-Many via `transaction_tags`):** Links transactions and tags together (`ON DELETE CASCADE` removes tag links when a transaction or tag is deleted).

### Why IDs Are Chosen This Way

* **`CHAR(36)` UUIDs on `users`, `transaction_categories`, `transactions`, `tag`, and `transaction_tags`:** Random-looking UUID strings avoid predictable sequential numbers (`1, 2, 3...`) that could expose record counts or cause ID clashes when combining data batches.
* **`BIGINT AUTO_INCREMENT` on `system_logs.log_id`:** Sequential numbers make it easy to read processing logs in the order they occurred.
* **`DECIMAL(15,2)` for money:** Avoids floating-point rounding errors on currency amounts and fees, paired with `CHECK` rules so amounts and fees cannot be negative.

---

## Step-by-Step Setup & Test Commands

Run these commands from the root `momo-sms-processor` folder in your terminal. The `-t` flag formats query output into neat text tables.

### 1. Start MySQL and Create the Database

```bash
sudo systemctl start mysql
sudo mysql < database/database_setup.sql
```

### 2. View All Tables and Row Counts

```bash
sudo mysql -t momo_sms_processor -e "
SHOW TABLES;

SELECT 'users' AS table_name, COUNT(*) AS rows_count FROM users
UNION ALL SELECT 'transaction_categories', COUNT(*) FROM transaction_categories
UNION ALL SELECT 'transactions', COUNT(*) FROM transactions
UNION ALL SELECT 'tag', COUNT(*) FROM tag
UNION ALL SELECT 'transaction_tags', COUNT(*) FROM transaction_tags
UNION ALL SELECT 'system_logs', COUNT(*) FROM system_logs;
"
```

### 3. View Table Relationships (Foreign Keys) and Table Rules

```bash
sudo mysql -t momo_sms_processor -e "
SELECT
  TABLE_NAME,
  COLUMN_NAME,
  CONSTRAINT_NAME,
  REFERENCED_TABLE_NAME,
  REFERENCED_COLUMN_NAME
FROM information_schema.KEY_COLUMN_USAGE
WHERE TABLE_SCHEMA = 'momo_sms_processor'
  AND REFERENCED_TABLE_NAME IS NOT NULL
ORDER BY TABLE_NAME, COLUMN_NAME;
"

sudo mysql momo_sms_processor -e "SHOW CREATE TABLE transactions\G"
```

### 4. View Data Inside Tables and Joined Rows

```bash
sudo mysql -t momo_sms_processor -e "
SELECT * FROM users;
SELECT * FROM transaction_categories;
SELECT * FROM transactions;
"

sudo mysql -t momo_sms_processor -e "
SELECT
  t.transaction_id,
  tc.category_name,
  u_from.phone AS sender_phone,
  u_to.phone AS recipient_phone,
  t.amount,
  t.currency,
  t.status,
  GROUP_CONCAT(tg.tag_name ORDER BY tg.tag_name SEPARATOR ', ') AS tags
FROM transactions t
JOIN transaction_categories tc ON t.category_id = tc.category_id
LEFT JOIN users u_from ON t.sender_user_id = u_from.user_id
LEFT JOIN users u_to ON t.recipient_user_id = u_to.user_id
LEFT JOIN transaction_tags tt ON t.transaction_id = tt.transaction_id
LEFT JOIN tag tg ON tt.tag_id = tg.tag_id
GROUP BY
  t.transaction_id,
  tc.category_name,
  u_from.phone,
  u_to.phone,
  t.amount,
  t.currency,
  t.status;
"
```

### 5. Run CRUD Tests and Check Constraint Errors

Run your test script with `-vvv` and `-t` to see each test statement and its result:

```bash
sudo mysql -t -vvv momo_sms_processor < database/crud_tests.sql
```

Test that invalid data (such as a negative `amount`) is rejected by MySQL:

```bash
sudo mysql -t momo_sms_processor -e "
INSERT INTO transactions (transaction_id, category_id, amount, currency, transaction_timestamp, status, raw_body)
VALUES (UUID(), '22222222-2222-4222-8222-222222222202', -100.00, 'RWF', NOW(), 'COMPLETED', 'Negative amount test');
"
```

Expected result: MySQL rejects the insert with `ERROR 3819 (HY000): Check constraint 'chk_transactions_amount' is violated.`

---

## JSON Data Modeling (`/examples`)

The files in `examples/` show how rows from these SQL tables are structured as JSON for APIs and applications while keeping the same table and column names (`users`, `transaction_categories`, `transactions`, `system_logs`, `tag`, `transaction_tags`), including a full nested transaction object with related users, category, tags, and logs.