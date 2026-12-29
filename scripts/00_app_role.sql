-- Role grants for local Docker (`poc`) vs Neon (no `poc` role).
-- Safe to run on any database: missing roles are skipped.
-- Apply: SELECT public.apply_app_roles();

CREATE OR REPLACE FUNCTION public.apply_app_table_role(p_table text)
RETURNS void
LANGUAGE plpgsql
AS $$
DECLARE
    seq text;
    rel regclass;
BEGIN
    rel := to_regclass(format('public.%I', p_table));
    IF rel IS NULL THEN
        RETURN;
    END IF;

    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'poc') THEN
        EXECUTE format('ALTER TABLE %s OWNER TO poc', rel);
        EXECUTE format('GRANT ALL ON TABLE %s TO poc', rel);
        FOR seq IN
            SELECT pg_get_serial_sequence(rel::text, a.attname)
            FROM pg_attribute a
            WHERE a.attrelid = rel
              AND NOT a.attisdropped
              AND a.attnum > 0
              AND pg_get_serial_sequence(rel::text, a.attname) IS NOT NULL
        LOOP
            EXECUTE format('ALTER SEQUENCE %s OWNER TO poc', seq);
            EXECUTE format('GRANT ALL ON SEQUENCE %s TO poc', seq);
        END LOOP;
    END IF;

    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'mcp_reader') THEN
        EXECUTE format('GRANT SELECT ON TABLE %s TO mcp_reader', rel);
    END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.apply_app_roles()
RETURNS void
LANGUAGE plpgsql
AS $$
DECLARE
    r record;
BEGIN
    FOR r IN
        SELECT c.relname
        FROM pg_class c
        JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'public'
          AND c.relkind IN ('r', 'p', 'v', 'm')
    LOOP
        PERFORM public.apply_app_table_role(r.relname);
    END LOOP;

    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'poc') THEN
        FOR r IN
            SELECT sequencename
            FROM pg_sequences
            WHERE schemaname = 'public'
        LOOP
            EXECUTE format('ALTER SEQUENCE public.%I OWNER TO poc', r.sequencename);
            EXECUTE format('GRANT ALL ON SEQUENCE public.%I TO poc', r.sequencename);
        END LOOP;
    END IF;

    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'mcp_reader') THEN
        FOR r IN
            SELECT sequencename
            FROM pg_sequences
            WHERE schemaname = 'public'
        LOOP
            EXECUTE format('GRANT SELECT ON SEQUENCE public.%I TO mcp_reader', r.sequencename);
        END LOOP;
    END IF;
END;
$$;
