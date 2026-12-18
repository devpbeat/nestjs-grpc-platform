-- Contract: no running version reads or writes primary_site. Its values were copied to body_site.
-- atlas:nolint DS103
ALTER TABLE referrals DROP COLUMN primary_site;
