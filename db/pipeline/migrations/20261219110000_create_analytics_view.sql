-- The only thing the analytics dashboard can read. It is calculated from referrals on every query, so
-- loading a report again cannot count it twice.
CREATE VIEW analytics_by_body_site AS
-- A group of one or two would show single reports. The sender also chooses this text freely.
WITH named AS (
  SELECT body_site FROM referrals GROUP BY body_site HAVING count(*) >= 5
), referral AS (
  SELECT
    coalesce(named.body_site, 'other') AS body_site,
    received_at,
    notified_at,
    extract(epoch FROM notified_at - received_at)::float8 AS seconds
  FROM referrals LEFT JOIN named ON named.body_site = referrals.body_site
)
SELECT
  -- Empty in the row that holds the total. A median cannot be calculated from other medians.
  body_site,
  count(*) AS referrals,
  count(seconds) AS notified,
  count(*) FILTER (WHERE received_at IS NOT NULL AND notified_at IS NULL) AS waiting,
  count(*) FILTER (WHERE received_at IS NULL) AS time_unknown,
  percentile_cont(0.5) WITHIN GROUP (ORDER BY seconds) AS median_seconds,
  percentile_cont(0.9) WITHIN GROUP (ORDER BY seconds) AS p90_seconds
FROM referral
GROUP BY GROUPING SETS ((body_site), ());
