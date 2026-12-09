# SQL-to-JSON Mapping

The schemas in `schemas/` describe rows from the SQL tables. `complete_transaction_example.json`
is a read/API representation: it retains the SQL foreign-key columns and additionally expands
related rows into nested JSON objects and arrays.

## Column mapping

| SQL column | MySQL type / constraints | JSON key or path | JSON type | Mapping notes |
|---|---|---|---|---|
| `users.user_id` | `CHAR(36)` PK | `user_id` | string (UUID) | User or counterparty identifier. |
| `users.phone` | `VARCHAR(30) NOT NULL`, nonblank check | `phone` | string | Phone, masked number, or service/account code. Not unique. |
| `users.display_name` | `VARCHAR(150) NULL` | `display_name` | string or null | Null when unavailable. |
| `users.user_type` | `VARCHAR(20) NOT NULL`, enum check | `user_type` | string | `CUSTOMER`, `MERCHANT`, `UTILITY`, `AGENT`, or `SYSTEM`. |
| `transaction_categories.category_id` | `CHAR(36)` PK | `category_id`; `transaction_category.category_id` | string (UUID) | Category identifier. |
| `transaction_categories.category_name` | `VARCHAR(80) NOT NULL`, unique, nonblank check | `category_name`; `transaction_category.category_name` | string | Human-readable category. |
| `transaction_categories.code_pattern` | `VARCHAR(30) NULL` | `code_pattern`; `transaction_category.code_pattern` | string or null | USSD prefix or observed message cue. |
| `transactions.transaction_id` | `CHAR(36)` PK | `transaction_id` | string (UUID) | Transaction identifier. |
| `transactions.sender_user_id` | `CHAR(36) NULL`, FK to `users.user_id` | `sender_user_id`; expanded `sender_user` | string or null; object or null | Foreign key plus optional expanded user. |
| `transactions.recipient_user_id` | `CHAR(36) NULL`, FK to `users.user_id` | `recipient_user_id`; expanded `recipient_user` | string or null; object or null | Foreign key plus optional expanded user. |
| `transactions.category_id` | `CHAR(36) NOT NULL`, FK to `transaction_categories.category_id` | `category_id`; expanded `transaction_category` | string; object | Foreign key plus category details. |
| `transactions.reference` | `VARCHAR(64) NULL` | `reference` | string or null | Keep as a string to preserve transaction IDs. |
| `transactions.amount` | `DECIMAL(15,2) NOT NULL`, check `>= 0` | `amount` | number | Nonnegative amount with at most two fractional digits. |
| `transactions.fee` | `DECIMAL(15,2) NULL`, check `>= 0` when present | `fee` | number or null | Nonnegative fee, or null when not stated. |
| `transactions.currency` | `CHAR(3) NOT NULL`, default `RWF`, length check | `currency` | string | Three-character currency code. |
| `transactions.transaction_timestamp` | `DATETIME NOT NULL` | `transaction_timestamp` | string (date-time) | SQL has no timezone; API serialization must apply the system's timezone policy. |
| `transactions.status` | `VARCHAR(20) NOT NULL`, enum check | `status` | string | `COMPLETED`, `FAILED`, `PENDING`, or `ALERT`. |
| `transactions.balance_after` | `DECIMAL(15,2) NULL`, check `>= 0` when present | `balance_after` | number or null | Reported balance when available. |
| `transactions.raw_body` | `TEXT NOT NULL` | `raw_body` | string | Original SMS body retained for auditing. |
| `tag.tag_id` | `CHAR(36)` PK | `tag_id`; `transaction_tags[].tag.tag_id` | string (UUID) | Reusable tag identifier. |
| `tag.tag_name` | `VARCHAR(60) NOT NULL`, unique, nonblank check | `tag_name`; `transaction_tags[].tag.tag_name` | string | Human-readable label. |
| `transaction_tags.transaction_id` | `CHAR(36)` PK/FK to `transactions.transaction_id` | `transaction_tags[].transaction_id` | string (UUID) | Junction-table transaction key. |
| `transaction_tags.tag_id` | `CHAR(36)` PK/FK to `tag.tag_id` | `transaction_tags[].tag_id` | string (UUID) | Junction-table tag key. |
| `transaction_tags.tagged_at` | `DATETIME NOT NULL`, default current timestamp | `transaction_tags[].tagged_at` | string (date-time) | Time the tag was attached. |
| `system_logs.log_id` | `BIGINT` PK, auto-increment | `log_id`; `system_logs[].log_id` | integer | Sequential log identifier. |
| `system_logs.transaction_id` | `CHAR(36) NULL`, FK to `transactions.transaction_id` | `transaction_id`; `system_logs[].transaction_id` | string (UUID) or null | Null for a log not associated with a transaction. |
| `system_logs.logged_at` | `DATETIME NOT NULL`, default current timestamp | `logged_at`; `system_logs[].logged_at` | string (date-time) | SQL has no timezone; serialize under the same timezone policy as transaction timestamps. |
| `system_logs.log_level` | `VARCHAR(10) NOT NULL`, enum check | `log_level`; `system_logs[].log_level` | string | `INFO`, `WARN`, or `ERROR`. |
| `system_logs.message` | `TEXT NOT NULL`, nonblank check | `message`; `system_logs[].message` | string | Parsing, warning, or error detail. |

## Relationships and representation

- Each transaction has one required category. `category_id` stores the foreign key; `transaction_category` is an optional expanded representation.
- Sender and recipient are nullable foreign keys to `users`. Their expanded objects are nullable because a party may be unknown or omitted.
- Transactions and tags have a many-to-many relationship implemented by `transaction_tags`. The composite primary key is `(transaction_id, tag_id)`; each JSON array entry preserves both keys and `tagged_at`, and may expand the related tag.
- System logs may reference a transaction, but `transaction_id` is nullable so pipeline events can be recorded without a matching transaction.
- Nested objects and arrays are read-model/API fields, not columns in the `transactions` table. They can be omitted from a plain SQL-row JSON representation.
- The database stores `DATETIME` values without timezone metadata. Example values use an ISO-8601 offset for presentation; that offset is not stored by the SQL column and must be chosen consistently by the application.

## Nullability and defaults

SQL `NULL` values map to JSON `null`; they are distinct from omitted expanded relationship fields. SQL defaults (`RWF`, current timestamps, and auto-increment `log_id`) apply when inserting rows, while serialized row examples include the values after the database has applied those defaults.