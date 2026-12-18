-- Applied by scripts/deploy-worker.sh. Issue 19 replaces this file with versioned migrations.
CREATE TABLE IF NOT EXISTS referrals (
  -- The primary key is what makes a repeated commit safe.
  report_id    text PRIMARY KEY,
  record_id    uuid NOT NULL DEFAULT gen_random_uuid(),
  patient_id   text NOT NULL,
  primary_site text NOT NULL,
  document_key text NOT NULL,
  created_at   timestamptz NOT NULL DEFAULT now()
);
