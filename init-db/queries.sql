-- init-db/queries.sql
\timing on

-- We output a marker + the actual query that returns exactly one row
-- This way EXPLAIN ANALYZE works perfectly and we can parse the timing

SELECT 'MARKER|Q1|Exact surname (Surname12345)'::text;
EXPLAIN ANALYZE SELECT 1 FROM person WHERE surname = 'Surname12345';

SELECT 'MARKER|Q2|Fuzzy search (slow without trigram)'::text;
EXPLAIN ANALYZE SELECT 1 FROM person WHERE firstname ILIKE '%Name12%' OR surname ILIKE '%Sur45%';
EXPLAIN ANALYZE SELECT 1 FROM person 
WHERE firstname ILIKE '%Name12%' 
   OR surname ILIKE '%Sur45%'
   OR firstname || ' ' || surname ILIKE '%Name12%';  -- even faster with combined column

SELECT 'MARKER|Q2|Fuzzy full_name search (best)'::text;
EXPLAIN ANALYZE SELECT 1 FROM person WHERE full_name ILIKE '%Name12%';

SELECT 'MARKER|Q3|Birthday range 1970-2000'::text;
EXPLAIN ANALYZE SELECT COUNT(*) FROM person WHERE birthday BETWEEN '1970-01-01' AND '2000-12-31';

SELECT 'MARKER|Q4|Only blacklisted'::text;
EXPLAIN ANALYZE SELECT COUNT(*) FROM person WHERE blacklisted = true;

SELECT 'MARKER|Q5|Surname + birthday > 1970'::text;
EXPLAIN ANALYZE SELECT 1 FROM person WHERE surname = 'Surname54321' AND birthday > '1970-01-01';

SELECT 'MARKER|Q6|Composite surname + firstname prefix'::text;
EXPLAIN ANALYZE SELECT 1 FROM person WHERE surname = 'Surname7777' AND firstname LIKE 'Name88%';

\timing off