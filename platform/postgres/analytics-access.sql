-- Run as superuser in the pipeline database by scripts/deploy-analytics.sh. Safe to run again.
-- The operator lets nobody but the owner open a database, so this opens one and no other.
GRANT CONNECT ON DATABASE pipeline TO analytics_reader;
GRANT SELECT ON analytics_by_body_site TO analytics_reader;

ALTER ROLE analytics_reader SET statement_timeout = '5s';
-- Unlike the timeout, only a superuser can change this one within a session.
ALTER ROLE analytics_reader SET temp_file_limit = '64MB';

-- By default every role may create temporary tables and large objects, which take disk space.
REVOKE TEMPORARY ON DATABASE pipeline FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION
  lo_create(oid), lo_creat(integer), lo_from_bytea(oid, bytea) FROM PUBLIC;
