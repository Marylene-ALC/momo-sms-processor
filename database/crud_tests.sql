-- ============================================================================
-- MTN MoMo SMS Transaction Processing System
-- File: database/crud_tests.sql
-- Purpose: Verify CREATE, READ, UPDATE, DELETE, foreign key behaviors,
--          cascade/set-null actions, and CHECK constraints on momo_sms_processor.
-- ============================================================================

USE momo_sms_processor;

-- Clean up any prior leftover test rows from earlier runs
DELETE FROM system_logs WHERE message IN (
  'CRUD test transaction inserted',
  'CRUD test transaction status updated to PENDING'
);
DELETE FROM transactions WHERE reference = 'CRUD-TEST-001';

-- ----------------------------------------------------------------------------
-- 1. CREATE (INSERT): Insert a test transaction, attach a tag, and log it
-- ----------------------------------------------------------------------------
SET @test_tx_id = UUID();
SET @test_cat_id = (SELECT category_id FROM transaction_categories LIMIT 1);
SET @test_sender_id = (SELECT user_id FROM users WHERE user_type = 'CUSTOMER' LIMIT 1);
SET @test_recipient_id = (SELECT user_id FROM users WHERE user_type = 'MERCHANT' LIMIT 1);
SET @test_tag_id = (SELECT tag_id FROM tag LIMIT 1);

INSERT INTO transactions (
  transaction_id,
  sender_user_id,
  recipient_user_id,
  category_id,
  amount,
  fee,
  currency,
  transaction_timestamp,
  status,
  balance_after,
  reference,
  raw_body
) VALUES (
  @test_tx_id,
  @test_sender_id,
  @test_recipient_id,
  @test_cat_id,
  4500.00,
  50.00,
  'RWF',
  NOW(),
  'COMPLETED',
  25500.00,
  'CRUD-TEST-001',
  'TxId: CRUD-TEST-001. You have paid 4500 RWF to Test Merchant. Fee was: 50 RWF. New balance: 25500 RWF.'
);

INSERT IGNORE INTO transaction_tags (transaction_id, tag_id, tagged_at)
VALUES (@test_tx_id, @test_tag_id, NOW());

INSERT INTO system_logs (transaction_id, logged_at, log_level, message)
VALUES (@test_tx_id, NOW(), 'INFO', 'CRUD test transaction inserted');

-- Confirm CREATE succeeded across transactions, transaction_tags, and system_logs
SELECT COUNT(*) AS inserted_tx_count
FROM transactions
WHERE transaction_id = @test_tx_id;

SELECT COUNT(*) AS inserted_tx_tag_count
FROM transaction_tags
WHERE transaction_id = @test_tx_id;

SELECT log_id, transaction_id, log_level, message
FROM system_logs
WHERE transaction_id = @test_tx_id;

-- ----------------------------------------------------------------------------
-- 2. READ (SELECT): Query joined data across transactions, categories, users, tags
-- ----------------------------------------------------------------------------
SELECT
  t.transaction_id,
  t.reference,
  tc.category_name,
  u_from.display_name AS sender_name,
  u_from.phone AS sender_phone,
  u_to.display_name AS recipient_name,
  u_to.phone AS recipient_phone,
  t.amount,
  t.fee,
  t.currency,
  t.balance_after,
  t.status,
  GROUP_CONCAT(tg.tag_name ORDER BY tg.tag_name SEPARATOR ', ') AS tags
FROM transactions t
JOIN transaction_categories tc ON t.category_id = tc.category_id
LEFT JOIN users u_from ON t.sender_user_id = u_from.user_id
LEFT JOIN users u_to ON t.recipient_user_id = u_to.user_id
LEFT JOIN transaction_tags tt ON t.transaction_id = tt.transaction_id
LEFT JOIN tag tg ON tt.tag_id = tg.tag_id
WHERE t.transaction_id = @test_tx_id
GROUP BY
  t.transaction_id,
  t.reference,
  tc.category_name,
  u_from.display_name,
  u_from.phone,
  u_to.display_name,
  u_to.phone,
  t.amount,
  t.fee,
  t.currency,
  t.balance_after,
  t.status;

-- ----------------------------------------------------------------------------
-- 3. UPDATE (UPDATE): Modify status and balance_after, then verify
-- ----------------------------------------------------------------------------
UPDATE transactions
SET
  status = 'PENDING',
  balance_after = 25450.00
WHERE transaction_id = @test_tx_id;

INSERT INTO system_logs (transaction_id, logged_at, log_level, message)
VALUES (@test_tx_id, NOW(), 'INFO', 'CRUD test transaction status updated to PENDING');

SELECT
  transaction_id,
  reference,
  status,
  balance_after
FROM transactions
WHERE transaction_id = @test_tx_id;

-- ----------------------------------------------------------------------------
-- 4. DELETE (DELETE): Delete test transaction and verify referential actions
--    - transaction_tags rows linked to @test_tx_id should be deleted (CASCADE)
--    - system_logs rows linked to @test_tx_id should remain with transaction_id = NULL (SET NULL)
-- ----------------------------------------------------------------------------
DELETE FROM transactions
WHERE transaction_id = @test_tx_id;

SELECT COUNT(*) AS remaining_transactions
FROM transactions
WHERE transaction_id = @test_tx_id;

SELECT COUNT(*) AS remaining_transaction_tags
FROM transaction_tags
WHERE transaction_id = @test_tx_id;

SELECT
  log_id,
  transaction_id,
  log_level,
  message
FROM system_logs
WHERE message IN (
  'CRUD test transaction inserted',
  'CRUD test transaction status updated to PENDING'
)
ORDER BY log_id;

-- Clean up the test audit rows so the database stays clean after testing
DELETE FROM system_logs
WHERE message IN (
  'CRUD test transaction inserted',
  'CRUD test transaction status updated to PENDING'
);

-- ----------------------------------------------------------------------------
-- 5. NEGATIVE / CONSTRAINT CHECKS (Optional: run individually to capture errors)
--    Uncomment only when running a standalone error-screenshot test, because
--    a constraint error stops standard script execution at the failing line.
-- ----------------------------------------------------------------------------
-- Negative CHECK test (expects ERROR 3819 if amount constraint is violated):
-- INSERT INTO transactions (
--   transaction_id, category_id, amount, currency, transaction_timestamp, status, raw_body
-- ) VALUES (
--   UUID(),
--   (SELECT category_id FROM transaction_categories LIMIT 1),
--   -100.00,
--   'RWF',
--   NOW(),
--   'COMPLETED',
--   'Invalid negative amount test'
-- );

-- Negative FOREIGN KEY test (expects ERROR 1452 for non-existent category_id):
-- INSERT INTO transactions (
--   transaction_id, category_id, amount, currency, transaction_timestamp, status, raw_body
-- ) VALUES (
--   UUID(),
--   '00000000-0000-0000-0000-000000000000',
--   1000.00,
--   'RWF',
--   NOW(),
--   'COMPLETED',
--   'Invalid foreign key test'
-- );