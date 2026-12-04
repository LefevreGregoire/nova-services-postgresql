SELECT
    'objets possedes' AS controle,
    count(*) AS nombre
FROM pg_shdepend AS d
JOIN pg_roles AS r ON r.oid = d.refobjid
WHERE r.rolname = 'presta_lea_martin'
  AND d.deptype = 'o'
UNION ALL
SELECT
    'droits accordes',
    count(*)
FROM pg_shdepend AS d
JOIN pg_roles AS r ON r.oid = d.refobjid
WHERE r.rolname = 'presta_lea_martin'
  AND d.deptype = 'a'
UNION ALL
SELECT
    'appartenances',
    count(*)
FROM pg_auth_members AS m
JOIN pg_roles AS r ON r.oid = m.member
WHERE r.rolname = 'presta_lea_martin'
UNION ALL
SELECT
    'sessions ouvertes',
    count(*)
FROM pg_stat_activity
WHERE usename = 'presta_lea_martin';

DROP ROLE presta_lea_martin;
