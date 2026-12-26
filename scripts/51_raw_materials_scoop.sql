-- Redesigned scoop model (v2): raw_materials_scoop + per-context pgNo ↔ scoop lookups.
-- Legacy scoop_config remains until data migration / app cutover.
--
-- Apply schema (idempotent):
--   docker exec -i poc_db psql -U poc -d poc -v ON_ERROR_STOP=1 -f scripts/51_raw_materials_scoop.sql
-- Then one-off populate (version 1 from latest scoop_config):
--   docker exec -i poc_db psql -U poc -d poc -v ON_ERROR_STOP=1 \
--     -f scripts/oneoff/populate_raw_materials_scoop_from_scoop_config_v1.sql

-- Legacy import helper: wire → core key (CHILLY FLAKES SACHET_sachet_in → sachet).
-- Steady-state wires: raw_material_selected_scoop + core scoop_name + lookup.suffix
-- (see RAW_MATERIALS_SCOOP_V2.md and rmScoopBillIn.js). scoop_wire_core_key: one-off import only.
CREATE OR REPLACE FUNCTION public.scoop_wire_core_key(
    p_item_name text,
    p_wire_name text
)
RETURNS text
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT NULLIF(
        TRIM(
            BOTH '_'
            FROM regexp_replace(
                regexp_replace(
                    CASE
                        WHEN TRIM(COALESCE(p_wire_name, '')) = '' THEN NULL
                        WHEN TRIM(p_wire_name) ILIKE TRIM(COALESCE(p_item_name, '')) || '\_%' ESCAPE '\'
                            THEN substring(TRIM(p_wire_name) FROM length(TRIM(p_item_name)) + 2)
                        ELSE TRIM(p_wire_name)
                    END,
                    '_(reciepe|inventory)(_.*)?$',
                    '',
                    'i'
                ),
                '_(in|out)(_.*)?$',
                '',
                'i'
            )
        ),
        ''
    );
$$;

-- ---------------------------------------------------------------------------
-- Master scoop rows (per pgNo + core scoop key + version)
-- scoop_item_name: canonical name (aligns with raw_material_selected_scoop.selected_scoop_name)
-- scoop_item_id: pgNo — FK to raw_materials_destination_unit (destination_unit lives there)
-- scoop_name: core key only (bag, sachet, kg, …) — not the full scoop_config wire name
-- Does not modify scoop_config or other legacy tables.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.raw_materials_scoop
(
    scoop_id bigint NOT NULL GENERATED ALWAYS AS IDENTITY,
    scoop_item_id text NOT NULL,
    scoop_item_name text NOT NULL,
    scoop_name text,
    factor numeric,
    version integer NOT NULL DEFAULT 1,
    status text NOT NULL DEFAULT 'active',
    qty_in_grams numeric,
    qty_in_ml numeric,
    qty_in_piece numeric,
    comments text,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    last_updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT raw_materials_scoop_pkey PRIMARY KEY (scoop_id),
    CONSTRAINT raw_materials_scoop_destination_unit_fkey
        FOREIGN KEY (scoop_item_id) REFERENCES public.raw_materials_destination_unit (pg_no)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT raw_materials_scoop_pgno_name_version_key
        UNIQUE (scoop_item_id, scoop_name, version)
) TABLESPACE pg_default;

ALTER TABLE IF EXISTS public.raw_materials_scoop OWNER TO poc;
GRANT ALL ON TABLE public.raw_materials_scoop TO poc;

CREATE INDEX IF NOT EXISTS raw_materials_scoop_item_id_idx
    ON public.raw_materials_scoop (TRIM(scoop_item_id));

CREATE INDEX IF NOT EXISTS raw_materials_scoop_item_name_id_version_idx
    ON public.raw_materials_scoop (
        LOWER(TRIM(scoop_item_name)),
        TRIM(scoop_item_id),
        version
    );

CREATE INDEX IF NOT EXISTS raw_materials_scoop_scoop_name_idx
    ON public.raw_materials_scoop (LOWER(TRIM(scoop_name)));

DROP TRIGGER IF EXISTS raw_materials_scoop_touch_last_updated_at ON public.raw_materials_scoop;
CREATE TRIGGER raw_materials_scoop_touch_last_updated_at
    BEFORE UPDATE ON public.raw_materials_scoop
    FOR EACH ROW EXECUTE FUNCTION public.touch_last_updated_at();

-- ---------------------------------------------------------------------------
-- Lookup: which scoop_id(s) apply per pg_no for each UI / movement context.
-- suffix is context only (_in, _out, _reciepe, _inventory); wire = item || '_' || scoop_name || suffix.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.raw_materials_in
(
    pg_no text NOT NULL,
    scoop_id bigint NOT NULL,
    suffix text,
    CONSTRAINT raw_materials_in_pkey PRIMARY KEY (pg_no, scoop_id),
    CONSTRAINT raw_materials_in_scoop_id_fkey
        FOREIGN KEY (scoop_id) REFERENCES public.raw_materials_scoop (scoop_id)
        ON DELETE CASCADE
) TABLESPACE pg_default;

ALTER TABLE IF EXISTS public.raw_materials_in OWNER TO poc;
GRANT ALL ON TABLE public.raw_materials_in TO poc;

CREATE INDEX IF NOT EXISTS raw_materials_in_scoop_id_idx
    ON public.raw_materials_in (scoop_id);

CREATE TABLE IF NOT EXISTS public.raw_materials_out
(
    pg_no text NOT NULL,
    scoop_id bigint NOT NULL,
    suffix text,
    CONSTRAINT raw_materials_out_pkey PRIMARY KEY (pg_no, scoop_id),
    CONSTRAINT raw_materials_out_scoop_id_fkey
        FOREIGN KEY (scoop_id) REFERENCES public.raw_materials_scoop (scoop_id)
        ON DELETE CASCADE
) TABLESPACE pg_default;

ALTER TABLE IF EXISTS public.raw_materials_out OWNER TO poc;
GRANT ALL ON TABLE public.raw_materials_out TO poc;

CREATE INDEX IF NOT EXISTS raw_materials_out_scoop_id_idx
    ON public.raw_materials_out (scoop_id);

CREATE TABLE IF NOT EXISTS public.raw_materials_reciepe
(
    pg_no text NOT NULL,
    scoop_id bigint NOT NULL,
    suffix text,
    CONSTRAINT raw_materials_reciepe_pkey PRIMARY KEY (pg_no, scoop_id),
    CONSTRAINT raw_materials_reciepe_scoop_id_fkey
        FOREIGN KEY (scoop_id) REFERENCES public.raw_materials_scoop (scoop_id)
        ON DELETE CASCADE
) TABLESPACE pg_default;

ALTER TABLE IF EXISTS public.raw_materials_reciepe OWNER TO poc;
GRANT ALL ON TABLE public.raw_materials_reciepe TO poc;

CREATE INDEX IF NOT EXISTS raw_materials_reciepe_scoop_id_idx
    ON public.raw_materials_reciepe (scoop_id);

CREATE TABLE IF NOT EXISTS public.raw_materials_inventory
(
    pg_no text NOT NULL,
    scoop_id bigint NOT NULL,
    suffix text,
    CONSTRAINT raw_materials_inventory_pkey PRIMARY KEY (pg_no, scoop_id),
    CONSTRAINT raw_materials_inventory_scoop_id_fkey
        FOREIGN KEY (scoop_id) REFERENCES public.raw_materials_scoop (scoop_id)
        ON DELETE CASCADE
) TABLESPACE pg_default;

ALTER TABLE IF EXISTS public.raw_materials_inventory OWNER TO poc;
GRANT ALL ON TABLE public.raw_materials_inventory TO poc;

CREATE INDEX IF NOT EXISTS raw_materials_inventory_scoop_id_idx
    ON public.raw_materials_inventory (scoop_id);

-- Example: Inventory In + destination unit from RDU (via scoop_item_id FK)
-- SELECT i.pg_no, s.scoop_name, rdu.destination_unit, s.factor, rdu.purchase_unit
-- FROM public.raw_materials_in i
-- INNER JOIN public.raw_materials_scoop s ON s.scoop_id = i.scoop_id
-- INNER JOIN public.raw_materials_destination_unit rdu ON rdu.pg_no = s.scoop_item_id;

-- ---------------------------------------------------------------------------
-- Upgrade path (older v2 tables already created — no separate migration files)
-- ---------------------------------------------------------------------------
ALTER TABLE public.raw_materials_scoop
    DROP CONSTRAINT IF EXISTS raw_materials_scoop_status_check;

ALTER TABLE public.raw_materials_scoop
    ADD COLUMN IF NOT EXISTS scoop_name text;

CREATE INDEX IF NOT EXISTS raw_materials_scoop_scoop_name_idx
    ON public.raw_materials_scoop (LOWER(TRIM(scoop_name)));

ALTER TABLE public.raw_materials_in
    ADD COLUMN IF NOT EXISTS suffix text;
ALTER TABLE public.raw_materials_out
    ADD COLUMN IF NOT EXISTS suffix text;
ALTER TABLE public.raw_materials_reciepe
    ADD COLUMN IF NOT EXISTS suffix text;
ALTER TABLE public.raw_materials_inventory
    ADD COLUMN IF NOT EXISTS suffix text;

DROP TRIGGER IF EXISTS raw_materials_scoop_enforce_destination_unit ON public.raw_materials_scoop;
DROP FUNCTION IF EXISTS public.enforce_raw_materials_scoop_destination_unit();

ALTER TABLE public.raw_materials_scoop
    DROP CONSTRAINT IF EXISTS raw_materials_scoop_dest_check;

ALTER TABLE public.raw_materials_scoop
    DROP COLUMN IF EXISTS destination_unit;

DROP VIEW IF EXISTS public.v_raw_materials_scoop_with_destination;

-- Align scoop_item_id to RDU canonical pg_no (FK is exact match, not TRIM)
UPDATE public.raw_materials_scoop s
SET scoop_item_id = rdu.pg_no
FROM public.raw_materials_destination_unit rdu
WHERE TRIM(rdu.pg_no) = TRIM(s.scoop_item_id)
  AND s.scoop_item_id IS DISTINCT FROM rdu.pg_no;

DELETE FROM public.raw_materials_in i
USING public.raw_materials_scoop s
WHERE i.scoop_id = s.scoop_id
  AND NOT EXISTS (
      SELECT 1
      FROM public.raw_materials_destination_unit rdu
      WHERE rdu.pg_no = s.scoop_item_id
  );
DELETE FROM public.raw_materials_out o
USING public.raw_materials_scoop s
WHERE o.scoop_id = s.scoop_id
  AND NOT EXISTS (
      SELECT 1
      FROM public.raw_materials_destination_unit rdu
      WHERE rdu.pg_no = s.scoop_item_id
  );
DELETE FROM public.raw_materials_reciepe r
USING public.raw_materials_scoop s
WHERE r.scoop_id = s.scoop_id
  AND NOT EXISTS (
      SELECT 1
      FROM public.raw_materials_destination_unit rdu
      WHERE rdu.pg_no = s.scoop_item_id
  );
DELETE FROM public.raw_materials_inventory iv
USING public.raw_materials_scoop s
WHERE iv.scoop_id = s.scoop_id
  AND NOT EXISTS (
      SELECT 1
      FROM public.raw_materials_destination_unit rdu
      WHERE rdu.pg_no = s.scoop_item_id
  );

DELETE FROM public.raw_materials_scoop s
WHERE NOT EXISTS (
    SELECT 1
    FROM public.raw_materials_destination_unit rdu
    WHERE rdu.pg_no = s.scoop_item_id
);

ALTER TABLE public.raw_materials_scoop
    DROP CONSTRAINT IF EXISTS raw_materials_scoop_destination_unit_fkey;

ALTER TABLE public.raw_materials_scoop
    ADD CONSTRAINT raw_materials_scoop_destination_unit_fkey
    FOREIGN KEY (scoop_item_id) REFERENCES public.raw_materials_destination_unit (pg_no)
    ON UPDATE CASCADE
    ON DELETE RESTRICT;

-- scoop_name → core key (one row per pgNo + scoop_name + version)
UPDATE public.raw_materials_scoop s
SET scoop_name = public.scoop_wire_core_key(s.scoop_item_name, s.scoop_name)
WHERE s.scoop_name IS NOT NULL
  AND TRIM(s.scoop_name) <> ''
  AND public.scoop_wire_core_key(s.scoop_item_name, s.scoop_name) IS NOT NULL
  AND s.scoop_name IS DISTINCT FROM public.scoop_wire_core_key(s.scoop_item_name, s.scoop_name);

DELETE FROM public.raw_materials_in i
USING public.raw_materials_scoop loser
WHERE i.scoop_id = loser.scoop_id
  AND EXISTS (
      SELECT 1
      FROM public.raw_materials_scoop keeper
      WHERE keeper.scoop_item_id = loser.scoop_item_id
        AND keeper.scoop_name = loser.scoop_name
        AND keeper.version = loser.version
        AND keeper.scoop_id < loser.scoop_id
  );
DELETE FROM public.raw_materials_out o
USING public.raw_materials_scoop loser
WHERE o.scoop_id = loser.scoop_id
  AND EXISTS (
      SELECT 1
      FROM public.raw_materials_scoop keeper
      WHERE keeper.scoop_item_id = loser.scoop_item_id
        AND keeper.scoop_name = loser.scoop_name
        AND keeper.version = loser.version
        AND keeper.scoop_id < loser.scoop_id
  );
DELETE FROM public.raw_materials_reciepe r
USING public.raw_materials_scoop loser
WHERE r.scoop_id = loser.scoop_id
  AND EXISTS (
      SELECT 1
      FROM public.raw_materials_scoop keeper
      WHERE keeper.scoop_item_id = loser.scoop_item_id
        AND keeper.scoop_name = loser.scoop_name
        AND keeper.version = loser.version
        AND keeper.scoop_id < loser.scoop_id
  );
DELETE FROM public.raw_materials_inventory iv
USING public.raw_materials_scoop loser
WHERE iv.scoop_id = loser.scoop_id
  AND EXISTS (
      SELECT 1
      FROM public.raw_materials_scoop keeper
      WHERE keeper.scoop_item_id = loser.scoop_item_id
        AND keeper.scoop_name = loser.scoop_name
        AND keeper.version = loser.version
        AND keeper.scoop_id < loser.scoop_id
  );

DELETE FROM public.raw_materials_scoop loser
WHERE EXISTS (
    SELECT 1
    FROM public.raw_materials_scoop keeper
    WHERE keeper.scoop_item_id = loser.scoop_item_id
      AND keeper.scoop_name IS NOT DISTINCT FROM loser.scoop_name
      AND keeper.version = loser.version
      AND keeper.scoop_id < loser.scoop_id
);

ALTER TABLE public.raw_materials_scoop
    DROP CONSTRAINT IF EXISTS raw_materials_scoop_pgno_name_version_key;

ALTER TABLE public.raw_materials_scoop
    ADD CONSTRAINT raw_materials_scoop_pgno_name_version_key
    UNIQUE (scoop_item_id, scoop_name, version);

-- One-time data load from scoop_config → scripts/oneoff/populate_raw_materials_scoop_from_scoop_config_v1.sql