-- Expand: the new name for primary_site. Optional, because the running version does not write it yet.
ALTER TABLE referrals ADD COLUMN body_site text;
