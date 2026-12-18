# Used by scripts/check-migrations.sh. The dev database is an empty Postgres where Atlas replays the
# migrations to understand them. It never holds real data.
env "ci" {
  dev = getenv("ATLAS_DEV_URL")
  migration {
    dir = "file://migrations"
  }
}

# Used inside the cluster. The URL comes from the Secret that the Postgres operator creates.
env "cluster" {
  url = getenv("DATABASE_URL")
  migration {
    dir = "file://migrations"
  }
}

lint {
  # Losing data or breaking the running version must be a deliberate decision.
  destructive {
    error = true
  }
  data_depend {
    error = true
  }
  incompatible {
    error = true
  }
}
