#!/bin/bash
set -e

PSQL="psql -v ON_ERROR_STOP=1 --username postgres --dbname benchdb"

echo "Waiting for PostgreSQL to start..."
until $PSQL -c '\l' >/dev/null 2>&1; do
  sleep 1
done

echo "Creating table..."
$PSQL <<-EOSQL
DROP TABLE IF EXISTS person CASCADE;
CREATE TABLE person (
    id          BIGSERIAL PRIMARY KEY,
    firstname   TEXT NOT NULL,
    surname     TEXT NOT NULL,
    birthday    DATE NOT NULL,
    blacklisted BOOLEAN NOT NULL DEFAULT FALSE,
    full_name TEXT GENERATED ALWAYS AS (firstname || ' ' || surname) STORED
);
EOSQL

# Create index only on id (primary key already has one)
echo "Base indexes: only PK"

generate_data() {
  local rows=$1
  echo "Generating $rows rows..."
  psql -U postgres -d benchdb -c "INSERT INTO person (firstname, surname, birthday, blacklisted)
    SELECT
        'Name' || (random()*99999)::int,
        'Surname' || (random()*199999)::int,
        date '1940-01-01' + (random() * interval '80 years'),
        random() < 0.01
    FROM generate_series(1, $rows::bigint);" > /dev/null
  echo "Generated $rows rows"
  psql -U postgres -d benchdb -c "ANALYZE person;"
}
run_benchmark() {
    local desc="$1"
    local rowcount=$(psql -U postgres -d benchdb -qtAX -c "SELECT COUNT(*) FROM person")

    echo ""
    echo "================================================================="
    echo "TEST → $desc   |   Rows: $rowcount"
    echo "-----------------------------------------------------------------"

    # Run and parse only the lines we care about
    psql -U postgres -d benchdb -f /docker-entrypoint-initdb.d/queries.sql 2>&1 | \
    awk '
    /^MARKER\|/ {
        split($0, a, "|")
        qid = a[2]
        qdesc = a[3]
        printf "  %-4s %-48s ", qid, qdesc
    }
    /Execution Time:/ {
        if (qid) printf "%8.2f ms\n", $3
    }
    '

    echo "================================================================="
}


for rows in 500000 1000000  5000000; do  # 10000000 takes a long time
  echo "=== Starting test with $rows rows ==="
  psql -U postgres -d benchdb -c "TRUNCATE person RESTART IDENTITY;"

  # <<< DROP ALL OUR TEST INDEXES BEFORE STARTING FRESH >>>
  psql -U postgres -d benchdb <<-EOSQL
    DROP INDEX IF EXISTS idx_surname;
    DROP INDEX IF EXISTS idx_birthday;
    DROP INDEX IF EXISTS idx_blacklisted;
    DROP INDEX IF EXISTS idx_blacklisted_true;
    DROP INDEX IF EXISTS idx_surname_firstname;
    DROP INDEX IF EXISTS idx_trgm;
    DROP INDEX IF EXISTS idx_trgm_names;
EOSQL

  generate_data $rows

  # 1. Only PK (no extra indexes)
  run_benchmark "1. Only PK — $rows rows"

  # 2. + surname
  psql -U postgres -d benchdb -c "CREATE INDEX CONCURRENTLY idx_surname ON person(surname);"
  run_benchmark "2. + surname index — $rows rows"

  # 3. + birthday
  psql -U postgres -d benchdb -c "CREATE INDEX CONCURRENTLY idx_birthday ON person(birthday);"
  run_benchmark "3. + surname + birthday — $rows rows"

  # 4. + blacklisted
  psql -U postgres -d benchdb -c "CREATE INDEX CONCURRENTLY idx_blacklisted ON person(blacklisted)"
  run_benchmark "4. + blacklisted — $rows rows"

  # 5. + composite
  psql -U postgres -d benchdb -c "CREATE INDEX CONCURRENTLY idx_surname_firstname ON person(surname, firstname);"
  run_benchmark "5. + composite (surname,firstname) — $rows rows"

  # === BONUS: Ultimate performance tests ===
echo "=== BONUS: Trigram index for fuzzy search ==="
psql -U postgres -d benchdb -c "CREATE EXTENSION IF NOT EXISTS pg_trgm;"
psql -U postgres -d benchdb -c "CREATE INDEX CONCURRENTLY idx_trgm_names ON person USING gin (firstname gin_trgm_ops, surname gin_trgm_ops);"
run_benchmark "6. + Trigram GIN (fuzzy becomes fast!)"

echo "=== BONUS: Partial index on blacklisted ==="
psql -U postgres -d benchdb -c "DROP INDEX IF EXISTS idx_blacklisted;"
psql -U postgres -d benchdb -c "CREATE INDEX CONCURRENTLY idx_blacklisted_true ON person(blacklisted)"
run_benchmark "7. + Partial index on blacklisted=true"

psql -U postgres -d benchdb -c "DROP INDEX IF EXISTS idx_person_name_trgm;"
psql -U postgres -d benchdb -c "CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_fullname_trgm 
ON person USING gin (full_name gin_trgm_ops);
"
run_benchmark "full_name trigram"
done
echo "Benchmark completed!"
