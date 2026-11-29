-- The first start of the chart's PostgreSQL server runs this file once, as the bootstrap superuser, before the server
-- accepts connections over TCP. It creates the six logins of the deployment, each with the password of its mounted file
-- and none of them a superuser, and the database, which the migration login owns. As the owner, that login creates the
-- schemas and the trusted extensions pg_trgm and btree_gist and grants the other logins their rights (migrate). With the
-- chart's Keycloak it also creates Keycloak's login and the database that login owns; the two variables are empty
-- without it. The deployment's database is the last object created: the server's readiness probe takes it as the sign
-- that this file ran to its end.
\getenv database INIT_DATABASE
\getenv passwords INIT_LOGIN_PASSWORDS
\getenv migrator INIT_LOGIN_MIGRATOR
\getenv runtime INIT_LOGIN_RUNTIME
\getenv authentication INIT_LOGIN_AUTHENTICATION
\getenv issuer INIT_LOGIN_ISSUER
\getenv validation INIT_LOGIN_VALIDATION
\getenv webhooks INIT_LOGIN_WEBHOOKS
\getenv keycloak INIT_LOGIN_KEYCLOAK
\getenv keycloak_database INIT_KEYCLOAK_DATABASE

-- The server log leaves out the text of a statement that fails, which for CREATE ROLE holds the password.
SET log_min_error_statement = panic;

-- The password a file holds. One trailing line break is not part of it, as the platform reads the same file, and an empty
-- password is refused here as it is there.
CREATE FUNCTION pg_temp.password(file text) RETURNS text LANGUAGE plpgsql AS $function$
DECLARE
    password text := regexp_replace(pg_read_file(file), '\r?\n$', '');
BEGIN
    IF password = '' THEN
        RAISE EXCEPTION 'The password file % is empty.', file;
    END IF;
    RETURN password;
END
$function$;

-- Every file is read before the first login is created.
SELECT format('CREATE ROLE %I LOGIN PASSWORD %L', username, pg_temp.password(:'passwords' || '/' || login))
FROM (VALUES
    ('migrator', :'migrator'),
    ('runtime', :'runtime'),
    ('authentication', :'authentication'),
    ('issuer', :'issuer'),
    ('validation', :'validation'),
    ('webhooks', :'webhooks'),
    ('keycloak', :'keycloak')) AS logins(login, username)
WHERE username <> ''
\gexec

SELECT format('CREATE DATABASE %I OWNER %I', :'keycloak_database', :'keycloak')
WHERE :'keycloak' <> ''
\gexec

SELECT format('CREATE DATABASE %I OWNER %I', :'database', :'migrator')
\gexec
