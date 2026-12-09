

-- ============================================================================
-- MTN MoMo SMS Transaction Processing System - MySQL Database Setup
-- File: database_setup.sql
-- ============================================================================

CREATE DATABASE IF NOT EXISTS momo_sms_processor
  CHARACTER SET utf8mb4
  COLLATE utf8mb4_unicode_ci;

USE momo_sms_processor;

-- ----------------------------------------------------------------------------
-- 1. USERS
-- Stores customers, merchants, utilities, agents, and system/account parties.
-- Note: `phone` is intentionally not UNIQUE because masked numbers (e.g.,
-- `*********612`) can collide across distinct individuals.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS users (
  user_id CHAR(36) NOT NULL COMMENT 'Unique UUID identifier for a user or counterparty',
  phone VARCHAR(30) NOT NULL COMMENT 'Phone number, masked number (e.g. *********612), or service/account code',
  display_name VARCHAR(150) NULL COMMENT 'Readable name of the person, merchant, utility, or system actor',
  user_type VARCHAR(20) NOT NULL COMMENT 'Role classification: CUSTOMER, MERCHANT, UTILITY, AGENT, or SYSTEM',

  CONSTRAINT pk_users PRIMARY KEY (user_id),
  CONSTRAINT chk_users_user_type CHECK (
    user_type IN ('CUSTOMER', 'MERCHANT', 'UTILITY', 'AGENT', 'SYSTEM')
  ),
  CONSTRAINT chk_users_phone_not_empty CHECK (CHAR_LENGTH(TRIM(phone)) > 0)
) ENGINE=InnoDB
  DEFAULT CHARSET=utf8mb4
  COLLATE=utf8mb4_unicode_ci
  COMMENT='Transacting parties parsed or inferred from MoMo SMS messages';

CREATE INDEX idx_users_phone ON users (phone);
CREATE INDEX idx_users_user_type ON users (user_type);

-- ----------------------------------------------------------------------------
-- 2. TRANSACTION_CATEGORIES
-- Classifies MoMo SMS records by transaction type and observed USSD/text cues.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS transaction_categories (
  category_id CHAR(36) NOT NULL COMMENT 'Unique UUID identifier for the transaction category',
  category_name VARCHAR(80) NOT NULL COMMENT 'Human-readable category name (e.g. P2P Transfer, Merchant Payment)',
  code_pattern VARCHAR(30) NULL COMMENT 'USSD prefix, code, or keyword signature (e.g. *165*S*, *164*S*, *113*R*, *162*)',

  CONSTRAINT pk_transaction_categories PRIMARY KEY (category_id),
  CONSTRAINT uq_transaction_categories_name UNIQUE (category_name),
  CONSTRAINT chk_categories_name_not_empty CHECK (CHAR_LENGTH(TRIM(category_name)) > 0)
) ENGINE=InnoDB
  DEFAULT CHARSET=utf8mb4
  COLLATE=utf8mb4_unicode_ci
  COMMENT='Normalized transaction categories and SMS pattern signatures';

CREATE INDEX idx_categories_code_pattern ON transaction_categories (code_pattern);

-- ----------------------------------------------------------------------------
-- 3. TRANSACTIONS
-- Core financial and SMS event table derived from XML `<sms>` records.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS transactions (
  transaction_id CHAR(36) NOT NULL COMMENT 'Unique UUID identifier for each transaction record',
  sender_user_id CHAR(36) NULL COMMENT 'Foreign key to users.user_id for the sender when identified',
  recipient_user_id CHAR(36) NULL COMMENT 'Foreign key to users.user_id for the recipient when identified',
  category_id CHAR(36) NOT NULL COMMENT 'Foreign key to transaction_categories.category_id',
  reference VARCHAR(64) NULL COMMENT 'Transaction reference identifier such as TxId or Financial Transaction Id',
  amount DECIMAL(15,2) NOT NULL COMMENT 'Monetary amount of the transaction',
  fee DECIMAL(15,2) NULL COMMENT 'Fee charged on the transaction when stated in the message',
  currency CHAR(3) NOT NULL DEFAULT 'RWF' COMMENT 'ISO-style currency code (default RWF)',
  transaction_timestamp DATETIME NOT NULL COMMENT 'Date and time when the transaction or SMS occurred',
  status VARCHAR(20) NOT NULL COMMENT 'Record state or outcome: COMPLETED, FAILED, PENDING, or ALERT',
  balance_after DECIMAL(15,2) NULL COMMENT 'Account balance reported after the transaction when present',
  raw_body TEXT NOT NULL COMMENT 'Original SMS message body preserved for auditing and re-parsing',

  CONSTRAINT pk_transactions PRIMARY KEY (transaction_id),
  CONSTRAINT fk_transactions_sender
    FOREIGN KEY (sender_user_id) REFERENCES users (user_id)
    ON UPDATE CASCADE ON DELETE SET NULL,
  CONSTRAINT fk_transactions_recipient
    FOREIGN KEY (recipient_user_id) REFERENCES users (user_id)
    ON UPDATE CASCADE ON DELETE SET NULL,
  CONSTRAINT fk_transactions_category
    FOREIGN KEY (category_id) REFERENCES transaction_categories (category_id)
    ON UPDATE CASCADE ON DELETE RESTRICT,
  CONSTRAINT chk_transactions_amount CHECK (amount >= 0),
  CONSTRAINT chk_transactions_fee CHECK (fee IS NULL OR fee >= 0),
  CONSTRAINT chk_transactions_balance_after CHECK (balance_after IS NULL OR balance_after >= 0),
  CONSTRAINT chk_transactions_status CHECK (
    status IN ('COMPLETED', 'FAILED', 'PENDING', 'ALERT')
  ),
  CONSTRAINT chk_transactions_currency CHECK (CHAR_LENGTH(TRIM(currency)) = 3)
) ENGINE=InnoDB
  DEFAULT CHARSET=utf8mb4
  COLLATE=utf8mb4_unicode_ci
  COMMENT='Parsed MoMo financial transactions linked to counterparties and categories';

CREATE INDEX idx_transactions_sender ON transactions (sender_user_id);
CREATE INDEX idx_transactions_recipient ON transactions (recipient_user_id);
CREATE INDEX idx_transactions_category ON transactions (category_id);
CREATE INDEX idx_transactions_reference ON transactions (reference);
CREATE INDEX idx_transactions_timestamp ON transactions (transaction_timestamp);
CREATE INDEX idx_transactions_status ON transactions (status);

-- ----------------------------------------------------------------------------
-- 4. SYSTEM_LOGS
-- Tracks ETL/parsing progress, warnings, and malformed/skipped XML records.
-- Uses sequential 1..N `log_id` for chronological operational log ordering.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS system_logs (
  log_id BIGINT NOT NULL AUTO_INCREMENT COMMENT 'Sequential 1..N log identifier for ordering processing events',
  transaction_id CHAR(36) NULL COMMENT 'Optional foreign key to transactions.transaction_id when tied to a record',
  logged_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT 'Timestamp when the log entry was recorded',
  log_level VARCHAR(10) NOT NULL COMMENT 'Log severity level: INFO, WARN, or ERROR',
  message TEXT NOT NULL COMMENT 'Detailed description of parsing outcome, warning, or error',

  CONSTRAINT pk_system_logs PRIMARY KEY (log_id),
  CONSTRAINT fk_system_logs_transaction
    FOREIGN KEY (transaction_id) REFERENCES transactions (transaction_id)
    ON UPDATE CASCADE ON DELETE SET NULL,
  CONSTRAINT chk_system_logs_level CHECK (log_level IN ('INFO', 'WARN', 'ERROR')),
  CONSTRAINT chk_system_logs_message_not_empty CHECK (CHAR_LENGTH(TRIM(message)) > 0)
) ENGINE=InnoDB
  DEFAULT CHARSET=utf8mb4
  COLLATE=utf8mb4_unicode_ci
  COMMENT='Pipeline execution and XML parsing audit log';

CREATE INDEX idx_system_logs_transaction ON system_logs (transaction_id);
CREATE INDEX idx_system_logs_level_time ON system_logs (log_level, logged_at);

-- ----------------------------------------------------------------------------
-- 5. TAG
-- Flexible labels that can be applied across multiple transactions.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS tag (
  tag_id CHAR(36) NOT NULL COMMENT 'Unique UUID identifier for a tag',
  tag_name VARCHAR(60) NOT NULL COMMENT 'Unique human-readable label (e.g. Utility Bill, Needs Review)',

  CONSTRAINT pk_tag PRIMARY KEY (tag_id),
  CONSTRAINT uq_tag_name UNIQUE (tag_name),
  CONSTRAINT chk_tag_name_not_empty CHECK (CHAR_LENGTH(TRIM(tag_name)) > 0)
) ENGINE=InnoDB
  DEFAULT CHARSET=utf8mb4
  COLLATE=utf8mb4_unicode_ci
  COMMENT='Reusable labels for grouping or auditing transactions';

-- ----------------------------------------------------------------------------
-- 6. TRANSACTION_TAGS
-- Junction table resolving the Many-to-Many (M:N) relationship between
-- `transactions` and `tag`.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS transaction_tags (
  transaction_id CHAR(36) NOT NULL COMMENT 'Foreign key to transactions.transaction_id',
  tag_id CHAR(36) NOT NULL COMMENT 'Foreign key to tag.tag_id',
  tagged_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT 'Timestamp when the tag was attached to the transaction',

  CONSTRAINT pk_transaction_tags PRIMARY KEY (transaction_id, tag_id),
  CONSTRAINT fk_transaction_tags_transaction
    FOREIGN KEY (transaction_id) REFERENCES transactions (transaction_id)
    ON UPDATE CASCADE ON DELETE CASCADE,
  CONSTRAINT fk_transaction_tags_tag
    FOREIGN KEY (tag_id) REFERENCES tag (tag_id)
    ON UPDATE CASCADE ON DELETE CASCADE
) ENGINE=InnoDB
  DEFAULT CHARSET=utf8mb4
  COLLATE=utf8mb4_unicode_ci
  COMMENT='Junction table linking transactions to tags in a many-to-many relationship';

CREATE INDEX idx_transaction_tags_tag ON transaction_tags (tag_id);

-- ============================================================================
-- SAMPLE DATA (DML) - At least 5 records per main table
-- ============================================================================

-- Users (6 records)
INSERT INTO users (user_id, phone, display_name, user_type) VALUES
  ('11111111-1111-4111-8111-111111111101', '36521838', 'Account Holder', 'CUSTOMER'),
  ('11111111-1111-4111-8111-111111111102', '*********612', 'Alex Doe', 'CUSTOMER'),
  ('11111111-1111-4111-8111-111111111103', '250788999999', 'Robert Brown', 'CUSTOMER'),
  ('11111111-1111-4111-8111-111111111104', 'MERCHANT_DP', 'DIRECT PAYMENT LTD', 'MERCHANT'),
  ('11111111-1111-4111-8111-111111111105', 'EUCL_CASHPWR', 'EUCL Cash Power', 'UTILITY'),
  ('11111111-1111-4111-8111-111111111106', 'MTN_MOMO_SYS', 'MTN Mobile Money System', 'SYSTEM');

-- Transaction Categories (5 records)
INSERT INTO transaction_categories (category_id, category_name, code_pattern) VALUES
  ('22222222-2222-4222-8222-222222222201', 'Incoming Transfer / Deposit', 'You have received'),
  ('22222222-2222-4222-8222-222222222202', 'P2P Transfer', '*165*S*'),
  ('22222222-2222-4222-8222-222222222203', 'Merchant Payment', '*164*S*'),
  ('22222222-2222-4222-8222-222222222204', 'Airtime & Data Bundle', '*162*'),
  ('22222222-2222-4222-8222-222222222205', 'Utility / Cash Power', 'Cash Power');

-- Transactions (5 records)
INSERT INTO transactions (
  transaction_id, sender_user_id, recipient_user_id, category_id,
  reference, amount, fee, currency, transaction_timestamp,
  status, balance_after, raw_body
) VALUES
  (
    '33333333-3333-4333-8333-333333333301',
    '11111111-1111-4111-8111-111111111102',
    '11111111-1111-4111-8111-111111111101',
    '22222222-2222-4222-8222-222222222201',
    '41002852845',
    12000.00,
    0.00,
    'RWF',
    '2024-06-07 16:08:33',
    'COMPLETED',
    17310.00,
    'You have received 12000 RWF from Alex Doe (*********612) on your mobile money account at 2024-06-07 16:08:33. Message from sender: . Your new balance:17310 RWF. Financial Transaction Id: 41002852845.'
  ),
  (
    '33333333-3333-4333-8333-333333333302',
    '11111111-1111-4111-8111-111111111101',
    '11111111-1111-4111-8111-111111111103',
    '22222222-2222-4222-8222-222222222202',
    NULL,
    400.00,
    20.00,
    'RWF',
    '2024-06-07 16:51:27',
    'COMPLETED',
    16890.00,
    '*165*S*400 RWF transferred to Robert Brown (250788999999) from 36521838 at 2024-06-07 16:51:27 . Fee was: 20 RWF. New balance: 16890 RWF.'
  ),
  (
    '33333333-3333-4333-8333-333333333303',
    '11111111-1111-4111-8111-111111111101',
    '11111111-1111-4111-8111-111111111104',
    '22222222-2222-4222-8222-222222222203',
    '483920194',
    5500.00,
    0.00,
    'RWF',
    '2024-06-08 10:15:00',
    'COMPLETED',
    11390.00,
    '*164*S*TxId:483920194*5500 RWF payment to DIRECT PAYMENT LTD at 2024-06-08 10:15:00. New balance: 11390 RWF.'
  ),
  (
    '33333333-3333-4333-8333-333333333304',
    '11111111-1111-4111-8111-111111111101',
    '11111111-1111-4111-8111-111111111106',
    '22222222-2222-4222-8222-222222222204',
    '483920550',
    1000.00,
    0.00,
    'RWF',
    '2024-06-08 14:22:10',
    'COMPLETED',
    10390.00,
    '*162*TxId:483920550*1000 RWF airtime purchase at 2024-06-08 14:22:10. New balance: 10390 RWF.'
  ),
  (
    '33333333-3333-4333-8333-333333333305',
    '11111111-1111-4111-8111-111111111101',
    '11111111-1111-4111-8111-111111111105',
    '22222222-2222-4222-8222-222222222205',
    '483920999',
    5000.00,
    0.00,
    'RWF',
    '2024-06-09 08:05:45',
    'COMPLETED',
    5390.00,
    'TxId: 483920999. Your payment of 5000 RWF to EUCL Cash Power succeeded at 2024-06-09 08:05:45. New balance: 5390 RWF.'
  );

-- Tags (5 records)
INSERT INTO tag (tag_id, tag_name) VALUES
  ('44444444-4444-4444-8444-444444444401', 'Peer Transfer'),
  ('44444444-4444-4444-8444-444444444402', 'Merchant Spend'),
  ('44444444-4444-4444-8444-444444444403', 'Utility Bill'),
  ('44444444-4444-4444-8444-444444444404', 'Daily Essential'),
  ('44444444-4444-4444-8444-444444444405', 'Needs Review');

-- Transaction Tags Junction Rows (6 records)
INSERT INTO transaction_tags (transaction_id, tag_id, tagged_at) VALUES
  ('33333333-3333-4333-8333-333333333301', '44444444-4444-4444-8444-444444444401', '2024-06-07 16:10:40'),
  ('33333333-3333-4333-8333-333333333302', '44444444-4444-4444-8444-444444444401', '2024-06-07 16:51:36'),
  ('33333333-3333-4333-8333-333333333302', '44444444-4444-4444-8444-444444444405', '2024-06-07 16:52:00'),
  ('33333333-3333-4333-8333-333333333303', '44444444-4444-4444-8444-444444444402', '2024-06-08 10:15:10'),
  ('33333333-3333-4333-8333-333333333304', '44444444-4444-4444-8444-444444444404', '2024-06-08 14:22:20'),
  ('33333333-3333-4333-8333-333333333305', '44444444-4444-4444-8444-444444444403', '2024-06-09 08:05:55');

-- System Logs (6 records, using sequential 1..N log_id)
INSERT INTO system_logs (transaction_id, logged_at, log_level, message) VALUES
  (NULL, '2024-06-07 07:53:06', 'ERROR', 'Skipped malformed <sms> record (date=1717739585708): missing body attribute'),
  ('33333333-3333-4333-8333-333333333301', '2024-06-07 16:10:37', 'INFO', 'Parsed incoming transfer with reference 41002852845'),
  ('33333333-3333-4333-8333-333333333302', '2024-06-07 16:51:35', 'WARN', 'Parsed *165*S* transfer without explicit TxId reference'),
  ('33333333-3333-4333-8333-333333333303', '2024-06-08 10:15:05', 'INFO', 'Parsed merchant payment with reference 483920194'),
  ('33333333-3333-4333-8333-333333333304', '2024-06-08 14:22:15', 'INFO', 'Parsed airtime transaction with reference 483920550'),
  ('33333333-3333-4333-8333-333333333305', '2024-06-09 08:05:50', 'INFO', 'Parsed utility payment with reference 483920999');



