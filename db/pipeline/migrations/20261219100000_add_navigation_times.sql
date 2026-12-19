-- Expand: the two moments behind "time to navigation". Both are optional. The running version does not
-- write them, and nobody recorded them for older rows, so those stay empty.
ALTER TABLE referrals ADD COLUMN received_at timestamptz;
ALTER TABLE referrals ADD COLUMN notified_at timestamptz;
