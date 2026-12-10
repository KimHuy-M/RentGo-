BEGIN;
SET LOCAL search_path=rentgo,public;
-- P06: the primary phone may or may not use Telegram; an alternate Telegram number is optional.
ALTER TABLE account ADD COLUMN uses_telegram boolean NOT NULL DEFAULT false;
ALTER TABLE account ADD CONSTRAINT telegram_phone_format CHECK(telegram_phone IS NULL OR telegram_phone ~ '^\+[1-9][0-9]{7,14}$');
-- P02/AT-04: keep the reason when an Admin rejects a fee revision or listing.
ALTER TABLE fee_policy ADD COLUMN reason text;
ALTER TABLE fee_policy ADD COLUMN created_at timestamptz NOT NULL DEFAULT now();
CREATE UNIQUE INDEX pending_fee_policy ON fee_policy(vehicle_id) WHERE state='pending';
-- P19: unread notification count.
CREATE INDEX unread ON notification(recipient) WHERE read_at IS NULL;
-- Search by period and category.
CREATE INDEX catalog ON vehicle(category) WHERE listing='published' AND operational='available';
COMMIT;
