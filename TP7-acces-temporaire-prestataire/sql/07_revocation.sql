DO $$
BEGIN
    EXECUTE format(
        'ALTER ROLE presta_lea_martin VALID UNTIL %L',
        clock_timestamp() + interval '2 minutes'
    );
END
$$;

ALTER ROLE presta_lea_martin
    NOLOGIN
    PASSWORD NULL;

SELECT
    pid,
    pg_terminate_backend(pid, 5000) AS session_terminee
FROM pg_stat_activity
WHERE usename = 'presta_lea_martin'
  AND pid <> pg_backend_pid();

REVOKE nova_diagnostic_temp FROM presta_lea_martin;

SELECT
    rolname,
    rolcanlogin,
    pg_has_role(rolname, 'nova_diagnostic_temp', 'MEMBER') AS membre_diagnostic
FROM pg_roles
WHERE rolname = 'presta_lea_martin';

SELECT has_table_privilege(
    'presta_lea_martin',
    'diagnostic_prestataire.etat_tables',
    'SELECT'
) AS lecture_vue_autorisee;

SELECT count(*) AS sessions_restantes
FROM pg_stat_activity
WHERE usename = 'presta_lea_martin';
