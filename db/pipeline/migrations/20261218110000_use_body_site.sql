-- Migrate: fill the rows written before body_site existed. Every running version fills it since then.
UPDATE referrals SET body_site = primary_site WHERE body_site IS NULL;

-- Safe here: the statement above has just filled every empty value.
-- atlas:nolint MF104
ALTER TABLE referrals ALTER COLUMN body_site SET NOT NULL;

-- The new version no longer writes primary_site. The previous one still does.
ALTER TABLE referrals ALTER COLUMN primary_site DROP NOT NULL;
